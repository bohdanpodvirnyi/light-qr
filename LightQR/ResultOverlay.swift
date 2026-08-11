import SwiftUI

struct ResultOverlay: View {
    let result: ScanResult
    let message: String?
    let actionTitle: String?
    let isPerformingAction: Bool
    let autoDismiss: Bool
    let onAction: () -> Void
    let onDismiss: () -> Void

    @State private var opacity: Double = 0
    @State private var dismissTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 8) {
            Spacer()

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    resultSummary

                    Spacer(minLength: 8)

                    Button(action: onDismiss) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Dismiss")
                }

                if let message {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if isPerformingAction {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Working…")
                    }
                    .frame(maxWidth: .infinity)
                } else if let actionTitle {
                    Button(actionTitle, action: onAction)
                        .buttonStyle(.borderedProminent)
                        .tint(.white)
                        .foregroundStyle(.black)
                        .controlSize(.large)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
            .padding(.horizontal, 20)
            .padding(.bottom, 60)
        }
        .opacity(opacity)
        .onAppear {
            withAnimation(.easeIn(duration: 0.2)) {
                opacity = 1
            }
            scheduleDismissIfNeeded()
        }
        .onChange(of: autoDismiss) { _, _ in
            scheduleDismissIfNeeded()
        }
        .onDisappear {
            dismissTask?.cancel()
        }
    }

    @ViewBuilder
    private var resultSummary: some View {
        switch result {
        case .wifi(let network):
            VStack(alignment: .leading, spacing: 4) {
                Label("Wi-Fi: \(network.ssid)", systemImage: "wifi")
                    .font(.headline)
                    .lineLimit(2)
                Text(network.security.label + (network.isHidden ? " · Hidden" : ""))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

        case .verificationCode(let setup):
            VStack(alignment: .leading, spacing: 4) {
                Label("Verification Code", systemImage: "key.fill")
                    .font(.headline)
                Text(setup.issuer)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

        case .passkey:
            VStack(alignment: .leading, spacing: 4) {
                Label("Passkey Sign-In Code", systemImage: "person.badge.key.fill")
                    .font(.headline)
                Text("Use Apple Camera or Code Scanner to complete this sign-in.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

        case .unsupported(let title, let message):
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

        case .text(let value):
            Text(value)
                .font(.headline)
                .lineLimit(3)

        case .url(let url):
            Label(url.absoluteString, systemImage: "link")
                .font(.headline)
                .lineLimit(3)
        }
    }

    private func scheduleDismissIfNeeded() {
        dismissTask?.cancel()
        guard autoDismiss else { return }

        dismissTask = Task {
            try? await Task.sleep(for: .seconds(2.0))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) {
                opacity = 0
            }
            try? await Task.sleep(for: .seconds(0.3))
            guard !Task.isCancelled else { return }
            onDismiss()
        }
    }
}
