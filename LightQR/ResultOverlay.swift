import SwiftUI

struct ResultOverlay: View {
    let result: ScanResult
    let onDismiss: () -> Void

    @State private var opacity: Double = 0
    @State private var dismissTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 8) {
            Spacer()

            VStack(spacing: 6) {
                switch result {
                case .wifi(let ssid, _):
                    Label("WiFi: \(ssid)", systemImage: "wifi")
                        .font(.headline)
                    Text("Password copied")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                case .text(let value):
                    Text(value)
                        .font(.headline)
                        .lineLimit(3)
                    Text("Copied")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                case .url:
                    EmptyView()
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
        .onDisappear {
            dismissTask?.cancel()
        }
    }
}
