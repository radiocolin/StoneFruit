import SwiftUI

/// Arranges the watch's launcher and watchface list, and picks the watchface it opens to.
struct ArrangeView: View {
    @State private var order = LauncherOrder.shared
    @State private var settings = PebbleSettings.shared
    @State private var faces: [LauncherOrder.Entry] = []
    @State private var apps: [LauncherOrder.Entry] = []
    @State private var changed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(faces) { face in
                        Button {
                            WatchLink.shared.launch(uuid: face.id)
                        } label: {
                            HStack {
                                ArrangeRow(entry: face)
                                Spacer()
                                if order.defaultFace == face.id {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                        .accessibilityLabel("Current watchface")
                                }
                            }
                        }
                        .tint(.primary)
                    }
                    .onMove { faces.move(fromOffsets: $0, toOffset: $1); changed = true }
                } header: {
                    Text("Watchfaces")
                } footer: {
                    Text("Tap a watchface to use it. Drag to change the order of the watch's Watchfaces list.")
                }
                Section {
                    ForEach(apps) { ArrangeRow(entry: $0) }
                        .onMove { apps.move(fromOffsets: $0, toOffset: $1); changed = true }
                } header: {
                    Text("Apps")
                } footer: {
                    Text("The order of the watch's launcher. Music and Workout still move to the top while they're in use.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Arrange")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if changed { order.set(apps: apps, faces: faces) }
                        dismiss()
                    }
                }
            }
            .onAppear {
                faces = order.faces
                apps = order.apps
            }
        }
    }
}

private struct ArrangeRow: View {
    let entry: LauncherOrder.Entry

    var body: some View {
        HStack(spacing: 12) {
            if let app = AppLibrary.shared.app(entry.id) {
                LibraryIcon(app: app, size: 32)
            } else {
                Image(systemName: entry.symbol ?? "app")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            }
            Text(entry.name)
            if (LauncherOrder.systemApps + LauncherOrder.systemFaces).contains(entry) {
                Text("Built in").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
