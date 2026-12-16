import SwiftUI

/// The readings watchfaces show, in order. Tap one to change it, drag to reorder.
struct ComplicationsView: View {
    @State private var complications = Complications.shared
    @State private var confirmReset = false
    /// What each says now.
    @State private var values: [Complications.Reading: String] = [:]

    var body: some View {
        List {
            Section("First to last") {
                ForEach(Array(complications.slots.enumerated()), id: \.offset) { i, reading in
                    NavigationLink {
                        ComplicationEditor(slot: i)
                    } label: {
                        HStack(spacing: 14) {
                            Text("\(i + 1)").font(.headline).foregroundStyle(.secondary).monospacedDigit()
                            if let reading {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(Complications.title(of: reading))
                                    Text(Complications.sourceTitle(of: reading)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let value = values[reading] {
                                    Text(value).foregroundStyle(.secondary).lineLimit(1)
                                }
                            } else {
                                Text("None").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onMove { complications.slots.move(fromOffsets: $0, toOffset: $1) }
            }
            Section("Shown on") {
                ForEach(complications.users) { app in
                    HStack(spacing: 12) {
                        LibraryIcon(app: app, size: 32)
                        Text(app.name)
                    }
                }
            }
        }
        .task(id: complications.slots) {
            await withTaskGroup(of: Void.self) { group in
                for reading in Set(complications.slots.compactMap { $0 }) {
                    group.addTask { @MainActor in
                        let value = await Complications.value(of: reading)
                        if !Task.isCancelled { values[reading] = value ?? "–" }
                    }
                }
            }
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
        .navigationTitle("Watchface Complications")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What to show in one place, each with what it says now.
private struct ComplicationEditor: View {
    let slot: Int
    @State private var complications = Complications.shared
    @State private var groups = Complications.commonGroups
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            row("None", selected: complications.slots[slot] == nil) { complications.slots[slot] = nil }
            ForEach(groups) { group in
                Section(group.title) {
                    ForEach(group.choices) { choice in
                        row(choice.title, detail: choice.detail, value: choice.value,
                            selected: choice.reading.isSame(as: complications.slots[slot])) {
                            complications.slots[slot] = choice.reading
                        }
                    }
                }
            }
        }
        .task {
            await Complications.load { group in
                if let i = groups.firstIndex(where: { $0.id == group.id }) { groups[i] = group } else { groups.append(group) }
            }
        }
        .navigationTitle("Complication \(slot + 1)")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, detail: String? = nil, value: String? = nil, selected: Bool,
                     choose: @escaping () -> Void) -> some View {
        Button {
            choose()
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Color.primary)
                    if let detail { Text(detail).font(.caption).foregroundStyle(Color.secondary) }
                }
                Spacer()
                if let value { Text(value).foregroundStyle(Color.secondary).lineLimit(1) }
                if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
