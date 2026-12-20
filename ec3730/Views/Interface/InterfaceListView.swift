import NetUtils
import SwiftUI

struct InterfaceListView: View {
    @Bindable var state: InterfacePageState
    @ObservedObject var model: ReachabilityModel

    init(state: InterfacePageState = InterfacePageState()) {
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
            InterfaceConnectionBarView(model: model)
        }
        .background(Color(UIColor.systemGroupedBackground))
        .onAppear {
            model.reload()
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

    func row(for interface: Interface) -> some View {
        NavigationLink(value: PageRoute.interface(name: interface.name, address: interface.address, family: interface.family.rawValue), label: {
            CopyCellType.row(title: interface.name, content: interface.address ?? "-", style: .chevron)
        })
    }
}

@Observable
final class InterfacePageState {
    let model = ReachabilityModel()
    var upEnabled = true
    var downEnabled = true
}
