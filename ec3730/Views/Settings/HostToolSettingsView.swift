import SwiftUI

struct HostToolDefaultsView: View {
    @AppStorage(HostToolPreferences.defaultsKey) private var defaults = HostToolPreferences()

    var body: some View {
        HostToolSettingsList(preferences: $defaults, inherited: .init(), isQuery: false)
            .navigationTitle("Tools")
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct HostQuerySettingsView: View {
    @Binding var overrides: HostToolPreferences
    @AppStorage(HostToolPreferences.defaultsKey) private var defaults = HostToolPreferences()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HostToolSettingsList(preferences: $overrides, inherited: defaults, isQuery: true)
                .navigationTitle("Query Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

private struct HostToolSettingsList: View {
    @Binding var preferences: HostToolPreferences
    let inherited: HostToolPreferences
    let isQuery: Bool

    var body: some View {
        List {
            Section {
                ForEach(HostTool.allCases) { tool in
                    NavigationLink {
                        HostToolEditor(tool: tool, preferences: $preferences, inherited: inherited, isQuery: isQuery)
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(tool.serviceName)
                                if isQuery, preferences.hasOverrides(for: tool) {
                                    Text("Custom Settings").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            HostToolCostView(configuration: preferences.configuration(for: tool, inheriting: inherited))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("tool-settings-\(tool.rawValue)")
                }
            } footer: {
                if isQuery {
                    Text("Changes apply to your next lookup only. Other options follow Settings → Host → Tools. Disabled tools are excluded. Hidden tools still run.")
                } else {
                    Text("Default settings for new host lookups. You can override individual options for a single query. Disabled tools are excluded. Hidden tools still run.")
                }
            }
            Section {
                if isQuery {
                    Button("Use Defaults for All Tools") { preferences = .init() }
                        .accessibilityIdentifier("reset-query-tool-settings")
                } else {
                    Button("Restore All Tool Defaults") { preferences = .init() }
                }
            } footer: {
                Text("Paid requests use your shared NetUtils credits, with a minimum of 10 credits per tool. Cached results and personal API keys do not spend NetUtils credits.")
            }
        }
    }
}

private struct HostToolEditor: View {
    let tool: HostTool
    @Binding var preferences: HostToolPreferences
    let inherited: HostToolPreferences
    let isQuery: Bool

    private var configuration: HostToolConfiguration { preferences.configuration(for: tool, inheriting: inherited) }

    var body: some View {
        List {
            Section {
                ForEach(tool.options) { option in
                    HostToolOptionRow(option: option, value: value(for: option))
                        .disabled(option.id != "enabled" && !configuration.isEnabled)
                        .accessibilityIdentifier("tool-option-\(tool.rawValue)-\(option.id)")
                }
            } footer: {
                if tool == .whois {
                    Text("Freshest Available costs \(tool.formattedCreditCost(settings: ["freshness": "live"])) credits and requests a record within the provider’s minimum 24-hour refresh window. Exact IP Range Match applies to IP lookups.")
                } else if tool == .reputation {
                    Text("Full analysis runs all reputation checks and costs \(tool.formattedCreditCost(settings: ["mode": "full"])) credits instead of \(tool.formattedCreditCost()).")
                } else if [HostTool.reverseIP, .reverseMX, .reverseNS, .reverseDNS].contains(tool) {
                    Text("Additional checks cost \(tool.formattedCreditCost(settings: ["includeAdditionalChecks": "1"])) credits instead of \(tool.formattedCreditCost()).")
                } else if tool == .categorization {
                    Text("Higher confidence returns fewer categories and reduces false positives.")
                } else if tool == .contacts {
                    Text("Refresh Contacts requests new contact information and bypasses cached results.")
                } else if tool == .geolocation {
                    Text("Include up to five domains associated with the IP address.")
                }
            }
            if tool.isPaid {
                Section {
                    LabeledContent("Credits per Request") { HostToolCostView(configuration: configuration) }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("tool-credit-cost")
                        .accessibilityValue(configuration.isEnabled ? Text("\(configuration.creditCost)") : Text("Off"))
                }
            }
            Section {
                Button(isQuery ? "Use Defaults" : "Restore Defaults") { preferences.reset(tool) }
                    .accessibilityIdentifier("reset-tool-\(tool.rawValue)")
            }
        }
        .navigationTitle(tool.serviceName)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func value(for option: HostToolOption) -> Binding<String> {
        Binding {
            configuration.values[option.id] ?? option.defaultValue
        } set: {
            preferences.set($0, for: tool, option: option)
        }
    }
}

private struct HostToolCostView: View {
    let configuration: HostToolConfiguration

    var body: some View {
        if !configuration.isEnabled {
            Text("Off")
        } else if configuration.tool.isPaid {
            Text("\(configuration.creditCost.formatted()) credits")
        } else {
            Text("Free")
        }
    }
}

private struct HostToolOptionRow: View {
    let option: HostToolOption
    @Binding var value: String

    var body: some View {
        switch option.kind {
        case .toggle:
            Toggle(isOn: Binding(get: { value == "1" }, set: { value = $0 ? "1" : "0" })) { Text(option.title) }
        case .choice:
            Picker(selection: $value) {
                ForEach(option.choices) { choice in Text(choice.title).tag(choice.id) }
            } label: { Text(option.title) }
        case .multiple:
            NavigationLink {
                HostToolMultipleChoiceView(option: option, value: $value)
            } label: {
                LabeledContent {
                    selectionSummary
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                } label: { Text(option.title) }
            }
        case .confidence:
            VStack(alignment: .leading) {
                LabeledContent { Text(Double(value) ?? 0.55, format: .percent.precision(.fractionLength(0))) } label: { Text(option.title) }
                Slider(value: Binding(get: { Double(value) ?? 0.55 }, set: { value = String($0) }), in: 0 ... 1, step: 0.05) {
                    Text(option.title)
                }
            }
        }
    }

    private var selectionSummary: Text {
        if value == "_all" { return Text("All Records") }
        let selected = option.choices.filter { value.split(separator: ",").contains(Substring($0.id)) }
        if let choice = selected.first, selected.count == 1 { return Text(choice.title) }
        return Text("\(selected.count) selected")
    }
}

private struct HostToolMultipleChoiceView: View {
    let option: HostToolOption
    @Binding var value: String

    var body: some View {
        List(option.choices) { choice in
            let selected = value.split(separator: ",").contains(Substring(choice.id))
            Button {
                var values = Set(value.split(separator: ",").map(String.init))
                if choice.id == "_all" {
                    values = ["_all"]
                } else if selected {
                    // At least one type must be selected for a valid request.
                    if values.count > 1 { values.remove(choice.id) }
                } else {
                    values.remove("_all")
                    values.insert(choice.id)
                }
                value = values.sorted().joined(separator: ",")
            } label: {
                HStack {
                    Text(choice.title).foregroundStyle(.primary)
                    Spacer()
                    if selected { Image(systemName: "checkmark") }
                }
                .contentShape(.rect)
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
        .navigationTitle(Text(option.title))
    }
}
