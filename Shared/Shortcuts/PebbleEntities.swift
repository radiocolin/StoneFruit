import AppIntents
import Foundation

struct PebbleAppEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Pebble App"
    static let defaultQuery = PebbleAppQuery()

    let id: UUID
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    struct PebbleAppQuery: EntityStringQuery {
        func entities(for ids: [UUID]) async throws -> [PebbleAppEntity] {
            let all = await PebbleActions.apps(faces: false)
            // One this device doesn't know may still be on the Pebble.
            return ids.map { id in PebbleAppEntity(id: id, name: all.first { $0.id == id }?.name ?? "Pebble App") }
        }

        func entities(matching string: String) async throws -> [PebbleAppEntity] {
            try await suggestedEntities().filter { $0.name.localizedCaseInsensitiveContains(string) }
        }

        func suggestedEntities() async throws -> [PebbleAppEntity] {
            await PebbleActions.apps(faces: false).map { PebbleAppEntity(id: $0.id, name: $0.name) }
        }
    }
}

struct PebbleFaceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Pebble Watchface"
    static let defaultQuery = PebbleFaceQuery()

    let id: UUID
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    struct PebbleFaceQuery: EntityStringQuery {
        func entities(for ids: [UUID]) async throws -> [PebbleFaceEntity] {
            let all = await PebbleActions.apps(faces: true)
            // One this device doesn't know may still be on the Pebble.
            return ids.map { id in PebbleFaceEntity(id: id, name: all.first { $0.id == id }?.name ?? "Pebble Watchface") }
        }

        func entities(matching string: String) async throws -> [PebbleFaceEntity] {
            try await suggestedEntities().filter { $0.name.localizedCaseInsensitiveContains(string) }
        }

        func suggestedEntities() async throws -> [PebbleFaceEntity] {
            await PebbleActions.apps(faces: true).map { PebbleFaceEntity(id: $0.id, name: $0.name) }
        }
    }
}

/// An app on the Pebble, as Shortcuts lists it.
struct PebbleActionApp: Sendable {
    let id: UUID
    let name: String

    /// PebbleOS's own apps.
    static let system: [PebbleActionApp] = [
        ("Alarms", "67A32D95-EF69-46D4-A0B9-854CC62F97F9"),
        ("Health", "36D8C6ED-4C83-4FA1-A9E2-8F12DC941F8C"),
        ("Music", "1F03293D-47AF-4F28-B960-F2B02A6DD757"),
        ("Notifications", "B2CAE818-10F8-46DF-AD2B-98AD2254A3C1"),
        ("Timeline", "79C76B48-6111-4E80-8DEB-3119EEBEF33E"),
        ("Watchfaces", "18E443CE-38FD-47C8-84D5-6D0C775FBE55"),
        ("Weather", "61B22BC8-1E29-460D-A236-3FE409A439FF"),
        ("Workout", "FEF82C82-7176-4E22-88DE-35A3FC18D43F"),
    ].map { PebbleActionApp(id: UUID(uuidString: $0.1)!, name: $0.0) }
}

enum PebbleActionError: Error, CustomLocalizedStringResourceConvertible {
    case noWatch, notOpen, refused

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noWatch: return "StoneFruit isn't installed on an Apple Watch paired with this iPhone."
        case .notOpen: return "StoneFruit isn't open on your Apple Watch."
        case .refused: return "The Pebble couldn't do that. Make sure StoneFruit on your Apple Watch is up to date."
        }
    }
}
