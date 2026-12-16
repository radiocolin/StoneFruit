import SwiftUI

/// The readings watchfaces show, in order. Tap one to change it, drag to reorder.
struct ComplicationsView: View {
    @State private var complications = Complications.shared
    @State private var confirmReset = false

    var body: some View {
        List {
            ForEach(Array(complications.slots.enumerated()), id: \.offset) { i, reading in
                NavigationLink {
                    ComplicationEditor(slot: i)
                } label: {
                    if let reading {
                        LabeledContent(Complications.title(reading.property),
                                       value: Complications.sourceTitle(reading.source))
                    } else {
                        Text("Empty").foregroundStyle(.secondary)
                    }
                }
            }
            .onMove { complications.slots.move(fromOffsets: $0, toOffset: $1) }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Reset") { confirmReset = true }
                    .disabled(complications.slots == Complications.standard)
            }
        }
        .confirmationDialog("Reset complications?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { complications.slots = Complications.standard }
        }
        .navigationTitle("Complications")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One slot: any reading of any plugin, and of which instance where there are several.
private struct ComplicationEditor: View {
    let slot: Int
    @State private var complications = Complications.shared
    @State private var host = PluginHost.shared
    @State private var names: [String] = []

    private var reading: Complications.Reading? { complications.slots[slot] }

    var body: some View {
        let choices = Complications.choices(in: host.plugins)
        List {
            if let reading, choices.first(where: { $0.source == reading.source })?.multiple == true {
                Section {
                    Picker("Which", selection: Binding(get: { reading.index },
                                                       set: { complications.slots[slot]?.index = $0 })) {
                        ForEach(0 ..< max(5, names.count, reading.index + 1), id: \.self) { i in
                            Text(i < names.count ? "\(i + 1): \(names[i])" : "\(i + 1)").tag(i)
                        }
                    }
                }
            }
            Section {
                row("Empty", selected: reading == nil) { complications.slots[slot] = nil }
            }
            ForEach(choices, id: \.source) { choice in
                Section(Complications.sourceTitle(choice.source)) {
                    ForEach(choice.readings, id: \.self) { r in
                        let selected = reading?.source == r.source && reading?.property == r.property
                        row(Complications.title(r.property), selected: selected) {
                            // Another property of the same source stays with the same instance.
                            var new = r
                            if reading?.source == r.source { new.index = reading?.index ?? 0 }
                            complications.slots[slot] = new
                        }
                    }
                }
            }
        }
        .task(id: reading?.source) { await loadNames() }
        .navigationTitle("Complication \(slot + 1)")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, selected: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The instances' names, such as the next events'.
    private func loadNames() async {
        names = []
        guard let reading, let plugin = host.provider(of: reading.category, reading.item),
              plugin.declaration(reading.category, reading.item)?["supportsMultiple"] as? Bool == true else { return }
        let answer = await host.ask(plugin, kind: "source", request: ["category": reading.category, "item": reading.item,
                                                                      "properties": ["name"]])
        guard !Task.isCancelled else { return }
        names = (answer["instances"] as? [[String: Any]] ?? []).map { instance in
            let name = (instance["properties"] as? [String: Any])?["name"] as? [String: Any]
            return (name?["shortText"] as? [String: Any])?["text"] as? String ?? ""
        }
    }
}
