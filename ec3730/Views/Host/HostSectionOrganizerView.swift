import SwiftUI

struct HostSectionOrganizerView: View {
    @EnvironmentObject var model: HostViewModel
    @AppStorage(HostToolPreferences.defaultsKey) private var defaults = HostToolPreferences()
    var queryOverrides: Binding<HostToolPreferences>?

    private var preferences: Binding<HostToolPreferences> { queryOverrides ?? $defaults }
    private var inherited: HostToolPreferences { queryOverrides == nil ? .init() : defaults }
    private var isQuery: Bool { queryOverrides != nil }

    var body: some View {
        List {
            Section {
                ForEach(model.sections) { section in
                    let name = section.sectionModel.service.name
                    HostToolSettingsRow(name: name, isEnabled: inclusion(for: name), preferences: preferences, inherited: inherited, isQuery: isQuery)
                        .swipeActions {
                            if !isQuery {
                                Button("Disable", systemImage: "power") {
                                    withAnimation { model.setToolEnabled(name, isEnabled: false) }
                                }
                                .tint(.red)
                            }
                        }
                }
                .onMove { indexSet, offset in
                    withAnimation {
                        model.sections.move(fromOffsets: indexSet, toOffset: offset)
                    }
                }
                .moveDisabled(isQuery)
            } header: {
                Text(isQuery ? "Next Lookup" : "Enabled Tools")
            } footer: {
                if isQuery {
                    Text("Choose which tools run and tap a tool to change its options. Changes apply only to your next lookup. Saved defaults are in Settings → Host → Tools.")
                } else {
                    Text("Tap a tool to change its saved defaults. Switches enable or disable tools. Enabled tools run even when hidden. Use Edit to change the order.")
                }
            }

            if !isQuery, !model.disabledTools.isEmpty {
                Section {
                    ForEach(model.disabledTools, id: \.self) { name in
                        HostToolSettingsRow(name: name, isEnabled: inclusion(for: name), preferences: preferences, inherited: inherited, isQuery: isQuery)
                            .swipeActions {
                                Button("Enable", systemImage: "power") {
                                    withAnimation { model.setToolEnabled(name, isEnabled: true) }
                                }
                                .tint(.green)
                            }
                    }
                } header: {
                    Text("Disabled Tools")
                } footer: {
                    Text("Disabled tools do not run during lookups.")
                }
            }
            Section {
                if isQuery {
                    Button("Use Defaults for All Tools") { preferences.wrappedValue = .init() }
                        .accessibilityIdentifier("reset-query-tool-settings")
                } else {
                    Button("Restore All Tool Defaults") { preferences.wrappedValue = .init() }
                }
            } footer: {
                Text("Paid requests use shared NetUtils credits, with a minimum of 10 credits per tool. Cached results and personal API keys do not spend NetUtils credits.")
            }
        }.toolbar {
            if !isQuery { EditButton() }
        }.navigationTitle(isQuery ? "Query Tools" : "Tools")
    }

    private func inclusion(for name: String) -> Binding<Bool> {
        if isQuery, let tool = HostTool.allCases.first(where: { $0.serviceName == name }),
           let option = tool.options.first(where: { $0.id == "enabled" }) {
            return Binding {
                preferences.wrappedValue.configuration(for: tool, inheriting: inherited).isEnabled
            } set: { enabled in
                preferences.wrappedValue.set(enabled ? "1" : "0", for: tool, option: option)
            }
        }
        return Binding {
            !model.disabledTools.contains(name)
        } set: { enabled in
            withAnimation { model.setToolEnabled(name, isEnabled: enabled) }
        }
    }
}

private struct HostToolSettingsRow: View {
    let name: String
    @Binding var isEnabled: Bool
    @Binding var preferences: HostToolPreferences
    let inherited: HostToolPreferences
    let isQuery: Bool

    private var tool: HostTool? { HostTool.allCases.first { $0.serviceName == name } }
    private var sectionModel: HostSectionModel? { HostSectionModel.availableModels().first { $0.service.name == name } }

    var body: some View {
        HStack {
            if let tool {
                NavigationLink {
                    HostToolEditor(tool: tool, preferences: $preferences, inherited: inherited, isQuery: isQuery)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HostServiceTitle(serviceName: sectionModel?.title ?? name, sourceName: sectionModel?.sourceLabel)
                        HStack {
                            HostToolCostView(configuration: preferences.configuration(for: tool, inheriting: inherited))
                            if isQuery, preferences.hasOverrides(for: tool) {
                                Text("Custom Settings")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        if let api = WhoisXMLHostAPI.allCases.first(where: { $0.name == name }) {
                            Text(api.description).font(.caption).foregroundStyle(.secondary)
                        } else if let api = TregHostAPI.allCases.first(where: { $0.name == name }) {
                            Text(api.description).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityIdentifier("tool-settings-\(tool.rawValue)")
            } else {
                HostServiceTitle(serviceName: sectionModel?.title ?? name, sourceName: sectionModel?.sourceLabel)
            }
            Toggle(name, isOn: $isEnabled)
                .labelsHidden()
                .accessibilityLabel(isQuery ? "Include \(name) in this lookup" : "Enable \(name)")
                .accessibilityIdentifier(isQuery ? "host-query-tool-enabled-\(name)" : "host-tool-enabled-\(name)")
        }
    }
}

struct HostSectionOrganizerView_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            NavigationView {
                HostSectionOrganizerView()
            }
        }.previewLayout(.sizeThatFits)
    }
}
