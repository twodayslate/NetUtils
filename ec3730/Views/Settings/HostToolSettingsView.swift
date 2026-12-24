import SwiftUI

struct HostToolEditor: View {
    let tool: HostTool
    @Binding var preferences: HostToolPreferences
    let inherited: HostToolPreferences
    let isQuery: Bool

    private var configuration: HostToolConfiguration { preferences.configuration(for: tool, inheriting: inherited) }

    var body: some View {
        List {
            Section {
                ForEach(tool.options.filter { isQuery || $0.id != "enabled" }) { option in
                    HostToolOptionRow(option: option, value: value(for: option))
                        .disabled(option.id != "enabled" && !configuration.isEnabled)
                        .accessibilityIdentifier("tool-option-\(tool.rawValue)-\(option.id)")
                }
            } header: {
                Text(isQuery ? "Next Lookup" : "Saved Defaults")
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
            } footer: {
                if isQuery {
                    Text("These options apply to your next lookup. Use Defaults restores your saved choices.")
                } else {
                    Text("Changes are saved automatically as defaults for future lookups.")
                }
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

struct HostToolCostView: View {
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
