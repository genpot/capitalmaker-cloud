"""CapitalMoon Pro Day Trader 24/7 Cloud Watchdog.

Runs on GitHub Actions every 30 minutes (free, no AI credits). Reads the Day Trader wallet's REAL on-chain
history, computes every closed trade's profit/loss, builds 24h / 7d profit reports, raises warnings and
publishes the report to Cloudflare so the CapitalMoon app can display it and notify the user.
"""
import json, os, sys, time, urllib.request, datetime
from concurrent.futures import ThreadPoolExecutor

WALLET = os.environ.get("DT_WALLET", "WQkpn9qoopQgeZMNDRzJpAjmPQvhTRQPrpD2NNrEJAr").strip()
HUB = os.environ.get("HUB_URL", "https://capitalalpha.pages.dev").rstrip("/")
OWNER_KEY = os.environ.get("ALPHA_OWNER_KEY", "").strip()
RPCS = [u for u in os.environ.get("SOLANA_RPCS", "https://api.mainnet-beta.solana.com").split(",") if u]
STATE = os.environ.get("STATE_DIR", "state")
WSOL = "So11111111111111111111111111111111111111112"
STABLES = {"EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v", "Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB"}
UA = {"User-Agent": "AlphaAudit/1.0", "Content-Type": "application/json"}
KEEP_SEC = 8 * 86400


def http_json(url, body=None, headers=None, timeout=25):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, headers={**UA, **(headers or {})}, method="POST" if data else "GET")
    return json.load(urllib.request.urlopen(req, timeout=timeout))


def rpc(method, params, tries=6):
    for k in range(tries):
        url = RPCS[k % len(RPCS)]
        try:
            r = http_json(url, {"jsonrpc": "2.0", "id": 1, "method": method, "params": params})
            if "result" in r:
                return r["result"]
        except Exception:
            pass
        time.sleep(1.5 * (k + 1))
    return None


def load_cache():
    try:
        return json.load(open(os.path.join(STATE, "dt_rows.json")))
    except Exception:
        return {}


def save_cache(cache):
    os.makedirs(STATE, exist_ok=True)
    json.dump(cache, open(os.path.join(STATE, "dt_rows.json"), "w"))


def parse_tx(sig, block_time):
    tx = rpc("getTransaction", [sig, {"encoding": "jsonParsed", "maxSupportedTransactionVersion": 0}])
    if not tx:
        return None
    keys = [k["pubkey"] for k in tx["transaction"]["message"]["accountKeys"]]
    meta = tx["meta"]
    i = keys.index(WALLET) if WALLET in keys else None
    dsol = (meta["postBalances"][i] - meta["preBalances"][i]) / 1e9 if i is not None else 0.0
    tok = {}
    for b in meta.get("preTokenBalances", []) or []:
        if b.get("owner") == WALLET:
            tok[b["mint"]] = tok.get(b["mint"], 0) - float(b["uiTokenAmount"]["uiAmount"] or 0)
    for b in meta.get("postTokenBalances", []) or []:
        if b.get("owner") == WALLET:
            tok[b["mint"]] = tok.get(b["mint"], 0) + float(b["uiTokenAmount"]["uiAmount"] or 0)
    tok = {k: v for k, v in tok.items() if abs(v) > 1e-9 and k != WSOL}
    return {"t": block_time, "dsol": dsol, "fee": meta["fee"] / 1e9, "tok": tok, "err": bool(meta.get("err"))}


def sync_history(cache):
    cutoff = time.time() - KEEP_SEC
    sigs, before = [], None
    while True:
        p = {"limit": 200}
        if before:
            p["before"] = before
        r = rpc("getSignaturesForAddress", [WALLET, p]) or []
        fresh = [s for s in r if s.get("blockTime") and s["blockTime"] >= cutoff]
        sigs += fresh
        if len(r) < 200 or len(fresh) < len(r) or len(sigs) >= 1500:
            break
        before = r[-1]["signature"]
    # newest first; cap per run so a cold start never exceeds the job timeout (older history back-fills next runs)
    todo = [s for s in sigs if s["signature"] not in cache][:250]
    print(f"signatures in window={len(sigs)} new={len(todo)}", flush=True)
    with ThreadPoolExecutor(3) as ex:
        for s, row in zip(todo, ex.map(lambda s: parse_tx(s["signature"], s["blockTime"]), todo)):
            if row:
                cache[s["signature"]] = row
    for k in [k for k, v in cache.items() if v["t"] < cutoff]:
        del cache[k]
    return cache


def compute_trades(cache):
    rows = sorted([dict(v, sig=k) for k, v in cache.items() if not v.get("err")], key=lambda r: r["t"])
    pos, trades = {}, []
    for r in rows:
        for mint, q in r["tok"].items():
            if mint in STABLES:
                continue
            p = pos.setdefault(mint, {"cost": 0.0, "qty": 0.0, "t0": None})
            if q > 0 and r["dsol"] < 0:
                p["t0"] = p["t0"] or r["t"]
                p["cost"] += -r["dsol"]
                p["qty"] += q
            elif q < 0 and p["qty"] > 0 and p["cost"] > 0:
                frac = min(1.0, -q / p["qty"])
                cost = p["cost"] * frac
                pnl = r["dsol"] - cost
                trades.append({"t": r["t"], "mint": mint, "costSol": cost, "retSol": r["dsol"], "pnlSol": pnl,
                               "pct": pnl / cost * 100.0, "holdMin": (r["t"] - (p["t0"] or r["t"])) / 60.0,
                               "partial": frac < 0.98, "sig": r["sig"]})
                p["cost"] -= cost
                p["qty"] += q
                if p["qty"] <= 1e-9 or frac >= 0.98:
                    pos[mint] = {"cost": 0.0, "qty": 0.0, "t0": None}
    open_pos = {m: p for m, p in pos.items() if p["qty"] > 1e-9 and p["cost"] > 0}
    return trades, open_pos


def sol_usd():
    for fn in (
        lambda: float(http_json(f"https://lite-api.jup.ag/price/v3?ids={WSOL}")[WSOL]["usdPrice"]),
        lambda: float(http_json("https://api.coingecko.com/api/v3/simple/price?ids=solana&vs_currencies=usd")["solana"]["usd"]),
    ):
        try:
            v = fn()
            if v > 1:
                return v
        except Exception:
            pass
    return 0.0


def token_info(mints):
    info = {}
    mints = list(mints)
    for i in range(0, len(mints), 30):
        try:
            pairs = http_json("https://api.dexscreener.com/latest/dex/tokens/" + ",".join(mints[i:i + 30])).get("pairs") or []
            for pr in sorted(pairs, key=lambda x: -(x.get("liquidity") or {}).get("usd", 0)):
                m = pr["baseToken"]["address"]
                if m not in info:
                    info[m] = {"symbol": pr["baseToken"].get("symbol", m[:5]), "priceUsd": float(pr.get("priceUsd") or 0)}
        except Exception:
            pass
    return info


def usd(v):
    return ("+" if v >= 0 else "-") + f"${abs(v):.2f}"


def summarize(trades, solp, since):
    t = [x for x in trades if x["t"] >= since]
    # A "trade" result = per-coin round trip (partial sells of the same entry merged)
    wins = [x for x in t if x["pnlSol"] > 0]
    losses = [x for x in t if x["pnlSol"] <= 0]
    net = sum(x["pnlSol"] for x in t)
    s = {"sells": len(t), "wins": len(wins), "losses": len(losses),
         "winRatePct": round(len(wins) / len(t) * 100, 1) if t else 0.0,
         "netSol": round(net, 5), "netUsd": round(net * solp, 2),
         "avgWinPct": round(sum(x["pct"] for x in wins) / len(wins), 2) if wins else 0.0,
         "avgLossPct": round(sum(x["pct"] for x in losses) / len(losses), 2) if losses else 0.0,
         "avgLossHoldMin": round(sum(x["holdMin"] for x in losses) / len(losses), 1) if losses else 0.0}
    if t:
        b, w = max(t, key=lambda x: x["pnlSol"]), min(t, key=lambda x: x["pnlSol"])
        s["best"] = {"mint": b["mint"], "pct": round(b["pct"], 1), "usd": round(b["pnlSol"] * solp, 2)}
        s["worst"] = {"mint": w["mint"], "pct": round(w["pct"], 1), "usd": round(w["pnlSol"] * solp, 2)}
    return s


def main():
    cache = sync_history(load_cache())
    save_cache(cache)
    trades, open_pos = compute_trades(cache)
    solp = sol_usd()
    bal = (rpc("getBalance", [WALLET]) or {}).get("value", 0) / 1e9
    now = time.time()
    names = token_info({x["mint"] for x in trades[-40:]} | set(open_pos))
    sym = lambda m: names.get(m, {}).get("symbol") or m[:5]

    d24, d7 = summarize(trades, solp, now - 86400), summarize(trades, solp, now - 7 * 86400)
    for s in (d24, d7):
        for k in ("best", "worst"):
            if k in s:
                s[k]["symbol"] = sym(s[k]["mint"])

    open_list = []
    for m, p in open_pos.items():
        held_min = (now - (p["t0"] or now)) / 60.0
        value_usd = p["qty"] * names.get(m, {}).get("priceUsd", 0.0)
        cost_usd = p["cost"] * solp
        open_list.append({"mint": m, "symbol": sym(m), "heldMin": round(held_min, 1), "costUsd": round(cost_usd, 2),
                          "valueUsd": round(value_usd, 2),
                          "pnlPct": round((value_usd - cost_usd) / cost_usd * 100, 1) if cost_usd > 0 and value_usd > 0 else None})

    alerts = []
    def alert(level, key, msg):
        alerts.append({"level": level, "id": key, "msg": msg})
    recent = trades[-12:]
    for x in recent:
        if x["t"] >= now - 3 * 3600 and x["pct"] <= -10:
            alert("DANGER", f"bigloss:{x['sig'][:16]}", f"Big loss: {sym(x['mint'])} {x['pct']:.1f}% ({usd(x['pnlSol']*solp)}) — stop-loss was gapped.")
    streak = 0
    for x in reversed(trades):
        if x["pnlSol"] > 0:
            break
        streak += 1
    if streak >= 3:
        alert("WARN", f"streak:{trades[-1]['sig'][:16]}", f"{streak} losing sells in a row — consider pausing the Auto-Bot until the market turns green.")
    if bal > 0 and d24["netSol"] < 0 and -d24["netSol"] >= 0.10 * (bal - d24["netSol"]):
        alert("DANGER", f"dd24:{int(now // 21600)}", f"Down {d24['netSol']:.4f} SOL ({usd(d24['netUsd'])}) in 24h — over 10% of the wallet. Pause and review.")
    for o in open_list:
        if o["heldMin"] > 25:
            alert("WARN", f"stuck:{o['mint'][:12]}:{int(now // 7200)}", f"{o['symbol']} has been open {o['heldMin']:.0f} min — the 10-minute time stop should have closed it. Open the app to make sure the bot is running.")
    last_trade_at = trades[-1]["t"] if trades else None
    if last_trade_at and now - last_trade_at > 8 * 3600 and not open_list:
        alert("INFO", f"idle:{int(now // 28800)}", f"No trades for {(now - last_trade_at) / 3600:.0f}h. Normal in red markets (v2.64 protection filters). Check the app is running if the market is green.")

    tips = []
    if d24["sells"] >= 4:
        if d24["avgLossPct"] and d24["avgWinPct"] and abs(d24["avgLossPct"]) > 1.5 * d24["avgWinPct"]:
            tips.append(f"Average loss ({d24['avgLossPct']:.1f}%) is much bigger than average win (+{d24['avgWinPct']:.1f}%). Losses need to be cut faster or entries need deeper liquidity.")
        if d24["winRatePct"] < 35:
            tips.append(f"Win rate is only {d24['winRatePct']:.0f}% in 24h — keep ticket size small until it improves.")
        if d24["avgLossHoldMin"] > 15:
            tips.append(f"Losing trades are held {d24['avgLossHoldMin']:.0f} min on average — the time stop is not cutting them.")
    if d24["sells"] >= 4 and d24["netSol"] > 0:
        tips.append(f"Profitable 24h ({usd(d24['netUsd'])}). If this holds for 2-3 days, it is reasonable to raise the ticket size gradually.")
    if not tips:
        tips.append("Not enough trades in the last 24h to suggest changes yet.")

    if d24["sells"] == 0:
        headline = "No closed trades in the last 24h."
    else:
        headline = (f"24h: {usd(d24['netUsd'])} ({d24['netSol']:+.4f} SOL) • "
                    f"{d24['wins']}W/{d24['losses']}L ({d24['winRatePct']:.0f}% win)")

    report = {
        "wallet": WALLET, "generatedAtMs": int(now * 1000), "solUsd": round(solp, 2),
        "balanceSol": round(bal, 5), "balanceUsd": round(bal * solp, 2),
        "headline": headline, "last24h": d24, "last7d": d7,
        "lastTradeAtMs": int(last_trade_at * 1000) if last_trade_at else None,
        "openPositions": open_list, "alerts": alerts, "tips": tips,
        "recentTrades": [{"tMs": int(x["t"] * 1000), "symbol": sym(x["mint"]), "mint": x["mint"],
                          "pct": round(x["pct"], 2), "pnlUsd": round(x["pnlSol"] * solp, 2),
                          "pnlSol": round(x["pnlSol"], 5), "holdMin": round(x["holdMin"], 1),
                          "partial": x["partial"], "sig": x["sig"]} for x in reversed(trades[-15:])],
    }
    print(json.dumps({k: report[k] for k in ("headline", "balanceSol", "alerts", "tips")}, indent=1))
    if OWNER_KEY:
        r = http_json(f"{HUB}/api/dt-watchdog", report, {"X-Alpha-Owner-Key": OWNER_KEY})
        print("published:", r)
    else:
        print("ALPHA_OWNER_KEY not set — report not published")


if __name__ == "__main__":
    main()
