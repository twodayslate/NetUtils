import SwiftUI

/// Address controls share the source panel's glass, including in its compact state.
struct SourceUrlBarView: View {
    @Binding var text: String
    var isLoading: Bool
    var reload: () -> Void
    var stop: () -> Void
    var go: () -> Void
    var focus: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 4) {
            Button {
                focus.wrappedValue = false
                if isLoading { stop() } else { reload() }
            } label: {
                ZStack {
                    Image(systemName: isLoading ? "xmark" : "arrow.clockwise")
                        .font(.body.weight(.medium))
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(1.35)
                    }
                }
                .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isLoading ? "Stop loading" : "Reload page")

            TextField("https://example.com", text: $text)
                .textFieldStyle(.plain)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .submitLabel(.go)
                .focused(focus)
                .onSubmit(submit)
                .accessibilityLabel("URL")
                .accessibilityIdentifier("source-url")

            if focus.wrappedValue, !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear URL")
            }

            GlassBarButton(title: "Go", systemImage: "arrow.right", action: submit)
                .accessibilityIdentifier("source-go")
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private func submit() {
        focus.wrappedValue = false
        go()
    }
}
