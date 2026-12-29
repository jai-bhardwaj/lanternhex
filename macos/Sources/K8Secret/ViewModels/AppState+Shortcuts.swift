import Foundation

/// Single letters for what is open, as in Mail or GitHub. They work while
/// nobody types and no panel is open.
enum LetterShortcut {
    static let letters: [(key: Character, does: String)] = [
        ("o", "Overview tab"), ("l", "Logs, or the live logs of a deployment"), ("e", "Events"), ("h", "Rollout history"), ("y", "YAML"),
        ("c", "Copy the kubectl command"), ("r", "Restart a deployment"), ("s", "Open a shell in a pod"), ("f", "Forward a service's port"),
    ]

    /// What a letter does with this resource; nil when it has nothing to do there.
    static func action(for key: Character, on thing: Chain.Thing) -> Chain.Action? {
        let wanted: [Chain.Action] = switch key {
        case "o": [.open]
        case "l": [.logs, .liveTail]
        case "e": [.events]
        case "h": [.history]
        case "y": [.yaml]
        case "c": [.copyCommand]
        case "r": [.restart]
        case "s": [.shell]
        case "f": [.portForward]
        default: []
        }
        let can = Chain.actions(for: thing)
        return wanted.first(where: can.contains)
    }
}

/// Which tab of a resource was asked for, by ⌘K or a letter. Only the panes
/// that keep their tab to themselves need it.
struct TabWish: Equatable {
    let thing: String
    let yaml: Bool
}

extension AppState {
    /// A panel is over the window, and the keys belong to it.
    var panelOpen: Bool {
        showYAMLEditor || settingsOpen || paletteOpen || shortcutsOpen || confirmAction != nil || clusterSwitcherOpen
            || namespaceMenuOpen || tourStep != nil || editingKey != nil || isAddingKey || showBulkImport || secretExportOpen
    }

    /// One key without ⌘, ⌃ or ⌥, pressed while nobody types. True when it
    /// did something.
    func pressed(_ key: Character, openLogs: @escaping (LogStreamID) -> Void) -> Bool {
        guard connectionState == .connected else { return false }
        if shortcutsOpen, key == "?" { shortcutsOpen = false; return true }
        guard !panelOpen else { return false }
        switch key {
        case "?": shortcutsOpen = true
        case ".": openPalette(links: openThing.map { [.thing($0)] } ?? [])
        case "/":
            guard case .resource = selectedDestination else { return false }
            filterRequest += 1
        default:
            guard let thing = openThing, let action = LetterShortcut.action(for: key, on: thing) else { return false }
            Task { await run(.act(action, thing), openLogs: openLogs) }
        }
        return true
    }
}
