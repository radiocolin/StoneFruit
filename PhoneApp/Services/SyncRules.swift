import Foundation

/// What the iPhone decides when the watch reports, apart from carrying it out, so the rules can
/// be tested: which Pebble this is, whether to offer a backup, what to send it and what to take
/// from it.
enum SyncRules {
    /// What the iPhone remembers of the watch.
    struct State: Equatable {
        /// The Pebble it last knew.
        var flashID: String?
        /// The apps that should be on the watch.
        var wanted: Set<UUID> = []
        /// Apps taken off the watch that it may still list.
        var deleted: Set<UUID> = []
        /// Apps new to My Apps, to send the watch if it lacks them.
        var offered: Set<UUID> = []
        /// The Pebble the backup was offered to.
        var restoreOffered: String?
        /// A new Pebble, waiting to say which apps it has before they're put back.
        var catchingUp = false
    }

    /// What the watch says.
    struct Report {
        var flashID: String
        var fresh = false
        var reset = false
        /// Absent until PebbleOS has listed them.
        var apps: Set<UUID>?
    }

    /// What else the iPhone has.
    struct Context {
        var hasBackup = false
        /// My Apps' apps that go on the watch (not plugins).
        var library: Set<UUID> = []
        /// Apps waiting to be sent.
        var pending: Set<UUID> = []
    }

    enum Action: Equatable {
        /// Send the backup, for the watch to offer.
        case offerRestore
        /// Tell a new Pebble there's no backup for it.
        case noRestore
        /// A Pebble the iPhone hasn't seen: keep the settings it should get back.
        case newPebble
        /// Send these apps, quietly.
        case send(Set<UUID>)
        /// Put back a new Pebble's settings, timeline and apps' data; and these apps, quietly.
        case putBack(Set<UUID>)
        /// Add these apps on the watch to My Apps, if it lacks them.
        case adopt(Set<UUID>)
    }

    struct Decision: Equatable {
        var state: State
        var actions: [Action] = []
        /// The apps on the watch, less those being deleted; nil if it hasn't said.
        var apps: Set<UUID>?
        /// Whether to take the watch's settings: not while a new Pebble may be restored.
        var takeSettings = true
    }

    static func decide(_ state: State, _ report: Report, _ context: Context) -> Decision {
        var s = state
        var actions: [Action] = []
        if let reported = report.apps { s.deleted.formIntersection(reported) }
        let apps = report.apps?.subtracting(s.deleted)

        if report.flashID != s.flashID {
            guard s.flashID != nil else {
                // The first report, once it says which apps it has: My Apps and the watch get
                // each other's, so both have them all.
                guard let apps else { return Decision(state: s, apps: apps) }
                s.flashID = report.flashID
                s.wanted = apps.union(context.library)
                let missing = context.library.subtracting(apps)
                if !missing.isEmpty { actions.append(.send(missing)) }
                s.offered = []
                actions.append(.adopt(apps))
                return Decision(state: s, actions: actions, apps: apps)
            }
            if report.fresh {
                if !report.reset, context.hasBackup {
                    if s.restoreOffered != report.flashID {
                        s.restoreOffered = report.flashID
                        actions.append(.offerRestore)
                    }
                    // The watch restores it or starts fresh; either way its id changes.
                    return Decision(state: s, actions: actions, apps: apps, takeSettings: false)
                }
                actions.append(.noRestore)
            }
            s.flashID = report.flashID
            s.catchingUp = true
            actions.append(.newPebble)
        }
        if s.catchingUp, let apps {
            s.catchingUp = false
            actions.append(.putBack(s.wanted.subtracting(apps)))
        } else if let apps, !s.catchingUp {
            // The same Pebble: what it has is the truth, with what's still on its way.
            s.wanted = apps.union(context.pending)
        }
        if let apps {
            actions.append(.adopt(apps))
            let offered = s.offered.subtracting(apps)
            s.offered = []
            if !offered.isEmpty {
                s.wanted.formUnion(offered)
                actions.append(.send(offered))
            }
        }
        return Decision(state: s, actions: actions, apps: apps)
    }
}
