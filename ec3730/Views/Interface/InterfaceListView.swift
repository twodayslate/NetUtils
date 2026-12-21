import NetUtils
import SwiftUI

struct InterfaceListView: View {
    @Bindable var state: InterfacePageState
    @ObservedObject var model: ReachabilityModel
    @Environment(\.openURL) private var openURL
    @State private var permissionSheet: WiFiPermissionExplanation?
    @State private var pendingPermissionAction: WiFiPermissionExplanation?
    @State private var isVisible = false
    @State private var hasExplainedPermissionForVisit = false

    init(state: InterfacePageState) {
        self.state = state
        model = state.model
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    let enabled = model.interfaces.filter(\.isUp)
                    FSDisclosureGroup(isExpanded: $state.upEnabled, content: {
                        VStack(spacing: 0) {
                            ForEach(enabled) { interface in
                                row(for: interface)
                                    .listRowInsets(.none)
                            }
                        }
                        .cornerRadius(6)
                    }, label: {
                        HStack(alignment: .center) {
                            Text("Enabled (Up)").font(.headline).padding()
                            Spacer()
                        }
                    })

                    let disabled = model.interfaces.filter { !$0.isUp }
                    FSDisclosureGroup(isExpanded: $state.downEnabled, content: {
                        VStack(spacing: 0) {
                            ForEach(disabled) { interface in
                                row(for: interface)
                                    .listRowInsets(.none)
                            }
                        }
                        .cornerRadius(6)
                    }, label: {
                        HStack(alignment: .center) {
                            Text("Disabled (Down)").font(.headline).padding()
                            Spacer()
                        }
                    })
                }
            }
            .padding(.top, 0.15)
            .layoutPriority(1.0)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            InterfaceConnectionBarView(model: model)
        }
        .background(Color(UIColor.systemGroupedBackground))
        .onAppear {
            isVisible = true
            updatePermissionPresentation()
        }
        .onDisappear {
            isVisible = false
            hasExplainedPermissionForVisit = false
            permissionSheet = nil
        }
        .onChange(of: model.connection) { _, _ in
            updatePermissionPresentation()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            model.reload()
            if model.permissionExplanation == nil { permissionSheet = nil }
        }
        .sheet(item: $permissionSheet, onDismiss: performPendingPermissionAction) { explanation in
            WiFiPermissionSheet(explanation: explanation) {
                pendingPermissionAction = explanation
                permissionSheet = nil
            }
        }
        .listStyle(.plain)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("Interfaces")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(action: {
                    model.reload()
                }, label: {
                    Label("Reload", systemImage: "arrow.clockwise")
                })
            }
        }
    }

    private func updatePermissionPresentation() {
        guard isVisible else { return }
        model.reload()
        guard !hasExplainedPermissionForVisit,
              model.connection == .wifi,
              let explanation = model.permissionExplanation
        else { return }

        hasExplainedPermissionForVisit = true
        permissionSheet = explanation
    }

    private func performPendingPermissionAction() {
        let action = pendingPermissionAction
        pendingPermissionAction = nil
        guard isVisible, let action else { return }

        if action == .request {
            model.requestWiFiInformationAccess()
        } else if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
            openURL(settingsURL)
        }
    }

    func row(for interface: Interface) -> some View {
        NavigationLink(value: PageRoute.interface(name: interface.name, address: interface.address, family: interface.family.rawValue), label: {
            CopyCellType.row(title: interface.name, content: interface.address ?? "-", style: .chevron)
        })
    }
}

@Observable
@MainActor
final class InterfacePageState {
    let model = ReachabilityModel()
    var upEnabled = true
    var downEnabled = true
}
