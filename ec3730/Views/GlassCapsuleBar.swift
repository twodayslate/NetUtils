import SwiftUI

/// Shared floating surface for address controls and connectivity status.
struct GlassCapsuleBar<Content: View>: View {
    var isInteractive = false
    var shape = AnyShape(Capsule())
    @ViewBuilder var content: Content

    var body: some View {
        Group {
            if #available(iOS 26, *) {
                GlassEffectContainer(spacing: 8) {
                    content
                        .padding(6)
                        .glassEffect(.regular.interactive(isInteractive), in: shape)
                }
            } else {
                content
                    .padding(6)
                    .background(.regularMaterial, in: shape)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

struct GlassBarButton: View {
    var title: LocalizedStringKey
    var systemImage: String
    var isLoading = false
    var action: () -> Void

    var body: some View {
        Group {
            if #available(iOS 26, *) {
                button
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.circle)
            } else {
                button
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
            }
        }
        .tint(.accentColor)
        .disabled(isLoading)
        .accessibilityLabel(title)
    }

    private var button: some View {
        Button(action: action) {
            ZStack {
                Image(systemName: systemImage)
                    .opacity(isLoading ? 0 : 1)
                if isLoading {
                    ProgressView()
                        .tint(.white)
                }
            }
            .font(.body.weight(.semibold))
            .frame(width: 28, height: 32)
        }
        .frame(minWidth: 44, minHeight: 44)
    }
}
