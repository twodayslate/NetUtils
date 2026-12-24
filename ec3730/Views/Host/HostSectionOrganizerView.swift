import SwiftUI

struct HostSectionOrganizerView: View {
    @EnvironmentObject var model: HostViewModel

    var body: some View {
        List {
            Section {
                ForEach(model.sections) { section in
                    let name = section.sectionModel.service.name
                    toolToggle(name)
                        .swipeActions {
                            Button("Disable", systemImage: "power") {
                                withAnimation { model.setToolEnabled(name, isEnabled: false) }
                            }
                            .tint(.red)
                        }
                }
                .onMove { indexSet, offset in
                    withAnimation {
                        model.sections.move(fromOffsets: indexSet, toOffset: offset)
                    }
                }
            } header: {
                Text("Enabled Tools")
            } footer: {
                Text("Enabled tools run during lookups, even when hidden by the filter. Turn off a tool to stop running it. Use Edit to change the order.")
            }

            if !model.disabledTools.isEmpty {
                Section {
                    ForEach(model.disabledTools, id: \.self) { name in
                        toolToggle(name)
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
        }.toolbar {
            EditButton()
        }.navigationTitle("Tools")
    }

    private func toolToggle(_ name: String) -> some View {
        let sectionModel = HostSectionModel.availableModels().first { $0.service.name == name }
        return Toggle(isOn: Binding(
            get: { !model.disabledTools.contains(name) },
            set: { isEnabled in
                withAnimation { model.setToolEnabled(name, isEnabled: isEnabled) }
            }
        )) {
            VStack(alignment: .leading, spacing: 4) {
                HostServiceTitle(serviceName: sectionModel?.title ?? name,
                                 sourceName: sectionModel?.sourceLabel)
                if let api = WhoisXMLHostAPI.allCases.first(where: { $0.name == name }) {
                    Text(api.description)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier("host-tool-enabled-\(name)")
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
