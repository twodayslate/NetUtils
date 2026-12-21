import SwiftUI

struct HostLookupBarView: View {
    @Binding var text: String
    var defaultText: String
    var isQuerying: Bool
    var lookup: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        GlassCapsuleBar(isInteractive: true) {
            HStack(spacing: 8) {
                TextField(defaultText, text: $text)
                    .textFieldStyle(.plain)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                    .submitLabel(.go)
                    .focused($isFocused)
                    .onSubmit(submit)
                    .accessibilityLabel("URL")
                    .padding(.leading, 14)

                if !text.isEmpty {
                    Button {
                        text = ""
                        isFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear URL")
                }

                GlassBarButton(
                    title: "Lookup",
                    systemImage: "paperplane.fill",
                    isLoading: isQuerying,
                    action: submit
                )
            }
        }
    }

    private func submit() {
        guard !isQuerying else { return }
        isFocused = false
        lookup()
    }
}

#if DEBUG
    struct HostLookupBarView_Previews: PreviewProvider {
        static var previews: some View {
            HostLookupBarView(
                text: .constant("example.com"),
                defaultText: "google.com",
                isQuerying: false,
                lookup: {}
            )
            .background(Color(uiColor: .systemGroupedBackground))
        }
    }
#endif
