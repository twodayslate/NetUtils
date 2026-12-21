import SwiftUI

struct HostBarView: View {
    let hostURL: URL
    let date: Date
    let showsTimeMachine: Bool
    @State private var showCopyActions = false

    init(url hostURL: URL, date: Date, showsTimeMachine: Bool = false) {
        self.hostURL = hostURL
        self.date = date
        self.showsTimeMachine = showsTimeMachine
    }

    var body: some View {
        VStack(spacing: 0) {
            GlassCapsuleBar(isInteractive: true) {
                HStack(spacing: 8) {
                    Button {
                        showCopyActions = true
                    } label: {
                        Text(hostURL.absoluteString)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.leading, 14)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Saved URL")
                    .accessibilityValue(hostURL.absoluteString)
                    .accessibilityHint("Show copy actions")
                    .accessibilityIdentifier("saved-host-url")

                    if showsTimeMachine {
                        NavigationLink {
                            HostQueryTimeTravelView(url: hostURL)
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.body.weight(.semibold))
                                .frame(width: 28, height: 32)
                        }
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.circle)
                        .tint(.accentColor)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("Time Machine")
                        .accessibilityIdentifier("queryTimeMachine")
                        .accessibilityHint("Browse the saved lookups for this URL")
                    } else {
                        GlassBarButton(title: "Information", systemImage: "info.circle") {
                            showCopyActions = true
                        }
                    }
                }
            }
            .contextMenu {
                Button("Copy URL", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = hostURL.absoluteString
                }
                Button("Copy Date", systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = date.ISO8601Format()
                }
            }

            Text(date.ISO8601Format())
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.bottom, 8)
                .contextMenu {
                    Button(action: {
                        UIPasteboard.general.string = date.ISO8601Format()
                    }, label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    })
                }
        }
        .confirmationDialog("Copy", isPresented: $showCopyActions) {
            Button(action: {
                UIPasteboard.general.string = hostURL.absoluteString
            }, label: {
                Label("Copy URL", systemImage: "doc.on.doc")
            })
            Button(action: {
                UIPasteboard.general.string = date.ISO8601Format()
            }, label: {
                Label("Copy Date", systemImage: "doc.on.doc")
            })
        }
    }
}

#if DEBUG
    struct HostBarView_preview: PreviewProvider {
        static var previews: some View {
            Group {
                HostBarView(url: URL(staticString: "https://google.com"), date: Date.now)
            }
        }
    }
#endif
