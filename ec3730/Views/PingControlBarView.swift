import SwiftUI

struct PingControlBarView: View {
    @Binding var text: String
    var defaultText: String
    var isPinging: Bool
    var focus: FocusState<Bool>.Binding
    var start: () -> Void
    var stop: () -> Void

    var body: some View {
        GlassCapsuleBar(isInteractive: true) {
            HStack(spacing: 8) {
                TextField(defaultText, text: $text)
                    .textFieldStyle(.plain)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .submitLabel(.go)
                    .focused(focus)
                    .disabled(isPinging)
                    .onSubmit {
                        if !isPinging { start() }
                    }
                    .accessibilityLabel("Host or IP address")
                    .accessibilityIdentifier("ping-host")
                    .padding(.leading, 14)

                if isPinging {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Pinging")
                } else if !text.isEmpty {
                    Button {
                        text = ""
                        focus.wrappedValue = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear host")
                }

                GlassBarButton(
                    title: isPinging ? "Stop Ping" : "Ping",
                    systemImage: isPinging ? "stop.fill" : "play.fill",
                    action: isPinging ? stop : start
                )
                .accessibilityIdentifier(isPinging ? "stop-ping" : "ping")
            }
        }
    }
}
