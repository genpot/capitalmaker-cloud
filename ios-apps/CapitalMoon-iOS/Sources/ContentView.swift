import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var lockManager: BiometricLockManager
    @State private var isLoading = true
    @State private var loadError: String? = nil
    @State private var reloadTrigger = 0
    @State private var showSettings = false

    private let terminalUrl = URL(string: "https://capitalalpha.pages.dev/capitalmoon-ios/?native_ios=1")!
    private let bgColor = Color(red: 0.024, green: 0.035, blue: 0.059)
    private let mintColor = Color(red: 0.0, green: 0.878, blue: 0.588)

    var body: some View {
        ZStack {
            bgColor.ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(mintColor)
                        .frame(width: 8, height: 8)
                    Text("CAPITALMOON iOS")
                        .font(.system(size: 13, weight: .heavy, design: .monospaced))
                        .foregroundColor(.white)
                    Text("v2.24")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(mintColor)
                    Spacer()
                    Button {
                        NativeHaptics.impact(.light)
                        reloadTrigger += 1
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white.opacity(0.85))
                    }
                    Button {
                        NativeHaptics.impact(.light)
                        showSettings = true
                    } label: {
                        Image(systemName: "faceid")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(lockManager.isLockEnabled ? mintColor : .white.opacity(0.85))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color(red: 0.051, green: 0.071, blue: 0.114))

                ZStack {
                    WebTerminalView(
                        url: terminalUrl,
                        isLoading: $isLoading,
                        loadError: $loadError,
                        reloadTrigger: $reloadTrigger
                    )

                    if isLoading {
                        VStack(spacing: 12) {
                            ProgressView()
                                .tint(mintColor)
                                .scaleEffect(1.2)
                            Text("Syncing Solana Terminal...")
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundColor(.white.opacity(0.75))
                        }
                        .padding(20)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    }

                    if let err = loadError {
                        VStack(spacing: 12) {
                            Text("Connection Interrupted")
                                .font(.headline)
                                .foregroundColor(.white)
                            Text(err)
                                .font(.caption)
                                .foregroundColor(.gray)
                                .multilineTextAlignment(.center)
                            Button("Retry Terminal") {
                                reloadTrigger += 1
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(mintColor)
                        }
                        .padding(24)
                        .background(Color(red: 0.07, green: 0.10, blue: 0.16), in: RoundedRectangle(cornerRadius: 16))
                        .padding()
                    }
                }
            }

            if lockManager.isLockEnabled && !lockManager.isUnlocked {
                ZStack {
                    bgColor.opacity(0.96).ignoresSafeArea()
                    VStack(spacing: 16) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 48))
                            .foregroundColor(mintColor)
                        Text("CapitalMoon Locked")
                            .font(.title2.bold())
                            .foregroundColor(.white)
                        Text("Authenticate with Face ID to access your non-custodial Solana Bot Wallets.")
                            .font(.subheadline)
                            .foregroundColor(.gray)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                        if let err = lockManager.authError {
                            Text(err)
                                .font(.caption)
                                .foregroundColor(.red)
                        }
                        Button("Unlock with Face ID") {
                            lockManager.authenticateIfEnabled()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(mintColor)
                    }
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                Form {
                    Section("Security") {
                        Toggle("Require Face ID on Launch", isOn: $lockManager.isLockEnabled)
                    }
                    Section("Terminal") {
                        Button("Reload Terminal") {
                            reloadTrigger += 1
                            showSettings = false
                        }
                        Link("Open in Safari", destination: terminalUrl)
                    }
                }
                .navigationTitle("CapitalMoon iOS")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showSettings = false }
                    }
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}
