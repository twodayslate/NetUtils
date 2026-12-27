import Combine
import Foundation
import SwiftUI

extension EnvironmentValues {
    @Entry var hostUsesFreeCache = false
    @Entry var hostToolCreditCost: Int?
}

struct HostResultDetails<Content: View>: View {
    @ObservedObject var sectionModel: HostSectionModel
    @Binding var isExpanded: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        if sectionModel.hasNoRecords {
            title.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            FSDisclosureGroup(isExpanded: $isExpanded, content: content) {
                HStack {
                    title
                    Spacer()
                }
            }
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 6) {
            HostServiceTitle(serviceName: sectionModel.title,
                             sourceName: sectionModel.sourceLabel)
                .font(.headline)
                .foregroundStyle(Color(uiColor: .label))
            if sectionModel.hasNoRecords {
                Text("No records found")
                    .font(.subheadline)
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
            } else if let message = sectionModel.failureMessage {
                Label {
                    Text("Lookup failed").foregroundStyle(Color(uiColor: .label))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.subheadline.weight(.semibold))
                if isExpanded {
                    Text(verbatim: message)
                        .font(.subheadline)
                        .foregroundStyle(Color(uiColor: .secondaryLabel))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .padding()
    }
}

struct HostViewSection: View, Equatable, Identifiable, Hashable {
    static func == (lhs: HostViewSection, rhs: HostViewSection) -> Bool {
        lhs.sectionModel.service.name == rhs.sectionModel.service.name
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(sectionModel.service.name)
    }

    @AppStorage private var storedExpansion: Bool
    var isExpanded: Bool {
        get { isReplay ? !model.collapsedReplayTools.contains(id) : storedExpansion }
        nonmutating set {
            if !isReplay { storedExpansion = newValue }
            else if newValue { model.collapsedReplayTools.remove(id) }
            else { model.collapsedReplayTools.insert(id) }
        }
    }

    @State var shouldShare: Bool = false
    @State var focused: Bool = false
    @State private var showDisableConfirmation = false
    @ObservedObject var model: HostViewModel

    @ObservedObject var sectionModel: HostSectionModel
    @ObservedObject private var store = StoreKitModel.shared
    @Environment(\.hostUsesFreeCache) private var usesFreeCache
    private var rendersContent = true
    private var willPresent: (() -> Void)?
    let isReplay: Bool
    let isAdditional: Bool

    /// A tool keeps its position across lookups, but its actions belong to one result.
    struct ResultID: Hashable {
        let model: ObjectIdentifier
        let isReplay: Bool
    }

    var resultID: ResultID {
        ResultID(model: ObjectIdentifier(sectionModel), isReplay: isReplay)
    }

    static func expansionKey(_ model: HostSectionModel) -> String {
        "\(Self.self).isExpanded." + model.service.name
    }

    func listHeader(willPresent: @escaping () -> Void) -> Self {
        var header = self
        header.rendersContent = false
        header.willPresent = willPresent
        return header
    }

    @MainActor
    var canQuery: Bool {
        usesFreeCache || sectionModel.canQuery
    }

    init(model: HostViewModel, sectionModel: HostSectionModel,
         isReplay: Bool = false, isAdditional: Bool = false) {
        self.isReplay = isReplay
        self.isAdditional = isAdditional
        self.model = model
        self.sectionModel = sectionModel
        _storedExpansion = AppStorage(wrappedValue: true, Self.expansionKey(sectionModel))
    }

    var shouldDisable: Bool {
        sectionModel.latestData == nil && sectionModel.content.isEmpty && sectionModel.lookupFailure == nil
            && canQuery
    }

    var body: some View {
        HostResultDetails(sectionModel: sectionModel,
                          isExpanded: Binding(get: { isExpanded }, set: { isExpanded = $0 }),
                          content: {
                              VStack(spacing: 0) {
                                  if sectionModel.lookupFailure == nil {
                                      Divider().padding(.horizontal)
                                  }
                                  if rendersContent, sectionModel.lookupFailure == nil {
                                      HostViewSectionContent(sectionModel: sectionModel, canQuery: canQuery)
                                  }
                              }
                          })
                          .disabled(shouldDisable)
                          .environment(\.informationBackground, Color(uiColor: .secondarySystemGroupedBackground))
                          .background(Color(uiColor: .secondarySystemGroupedBackground))
                          .clipShape(RoundedRectangle(cornerRadius: rendersContent ? 20 : 0))
                          .contentShape([.contextMenuPreview, .dragPreview], RoundedRectangle(cornerRadius: 20))
                          .accessibilityElement(children: .contain)
                          .accessibilityIdentifier("host-tool-\(sectionModel.service.name)")
                          .contextMenu(menuItems: {
                              if !sectionModel.hasNoRecords {
                                  Button(action: {
                                      withAnimation {
                                          isExpanded.toggle()
                                      }
                                  }, label: {
                                      Label(isExpanded ? "Collapse" : "Expand", systemImage: isExpanded ? "rectangle.compress.vertical" : "rectangle.expand.vertical")
                                  })
                              }

                              let visible = model.movableSections(inReplay: isReplay)
                              if !isAdditional, let index = visible.firstIndex(of: self) {
                                  if index > 0 {
                                      Button(action: {
                                          withAnimation {
                                              model.moveVisibleTool(sectionModel.service.name, by: -1, inReplay: isReplay)
                                          }
                                      }, label: {
                                          Label("Move Up", systemImage: "arrow.up.to.line")
                                      })
                                  }
                                  if index < visible.count - 1 {
                                      Button(action: {
                                          withAnimation {
                                              model.moveVisibleTool(sectionModel.service.name, by: 1, inReplay: isReplay)
                                          }
                                      }, label: {
                                          Label("Move Down", systemImage: "arrow.down.to.line")
                                      })
                                  }
                              }
                              if !isAdditional {
                                  Button(action: {
                                      withAnimation {
                                          model.setToolVisibility(sectionModel.service.name, isVisible: false, inReplay: isReplay)
                                      }
                                  }, label: {
                                      Label("Hide Tool", systemImage: "eye.slash")
                                  })
                              }
                              if !isReplay, !isAdditional {
                                  Button(role: .destructive, action: {
                                      willPresent?()
                                      showDisableConfirmation = true
                                  }, label: {
                                      Label("Disable Tool", systemImage: "power")
                                  })
                              }
                              if !sectionModel.content.isEmpty, canQuery || isAdditional {
                                  Button(action: {
                                      willPresent?()
                                      withAnimation {
                                          focused.toggle()
                                      }
                                  }, label: {
                                      Label("Focus", systemImage: "rectangle.and.text.magnifyingglass")
                                  })
                              }
                              Divider()
                              Button(action: {
                                  UIPasteboard.general.string = sectionModel.dataToCopy
                              }, label: {
                                  Label("Copy", systemImage: "doc.on.doc")
                              }).disabled(sectionModel.dataToCopy == nil)
                              Button(action: {
                                  willPresent?()
                                  shouldShare = true
                              }, label: {
                                  Label("Share", systemImage: "square.and.arrow.up")
                              }).disabled(sectionModel.dataToCopy == nil)
                          })
                          .confirmationDialog("Disable \(sectionModel.title)?", isPresented: $showDisableConfirmation, titleVisibility: .visible) {
                              Button("Disable Tool", role: .destructive) {
                                  withAnimation {
                                      model.setToolEnabled(sectionModel.service.name, isEnabled: false)
                                  }
                              }
                              Button("Cancel", role: .cancel) {}
                          } message: {
                              Text("This tool will stop running during lookups. Re-enable it in Tools → Manage Tools.")
                          }
                          .sheet(isPresented: $shouldShare, content: {
                              ShareSheetView(activityItems: [sectionModel.dataToCopy ?? "Error"])
                          })
                          .sheet(isPresented: $focused, content: {
                              if let latestQueriedUrl = sectionModel.latestQueriedUrl, let latestDate = sectionModel.latestQueryDate {
                                  HostViewSectionFocusView(model: sectionModel, url: latestQueriedUrl, date: latestDate)
                              } else {
                                  EZPanel(content: {
                                      ScrollView {
                                          HostViewSectionContent(sectionModel: sectionModel, canQuery: canQuery)
                                      }
                                      .navigationTitle(sectionModel.title)
                                      .navigationBarTitleDisplayMode(.inline)
                                      .toolbar {
                                          ToolbarItem(placement: .principal) {
                                              HostServiceTitle(serviceName: sectionModel.title,
                                                               sourceName: sectionModel.sourceLabel)
                                                  .font(.headline)
                                          }
                                      }
                                  })
                              }
                          })
    }

    var id: String {
        let ans = sectionModel.dataFeed.name + sectionModel.service.name
        return ans.filter { !$0.isWhitespace }
    }
}
