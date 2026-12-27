import AppKit
import SwiftUI

/// Keys of this window before anything in it gets them: Tab in a text field,
/// and single letters while nobody types. `handle` answers whether it used the
/// key; what it did not use goes where it was going.
struct KeyDownMonitor: NSViewRepresentable {
    let handle: @MainActor (NSEvent) -> Bool

    func makeNSView(context: Context) -> Catcher { Catcher(handle: handle) }
    func updateNSView(_ view: Catcher, context: Context) { view.handle = handle }
    static func dismantleNSView(_ view: Catcher, coordinator: ()) { view.stop() }

    @MainActor
    final class Catcher: NSView {
        var handle: @MainActor (NSEvent) -> Bool
        private var monitor: Any?

        init(handle: @escaping @MainActor (NSEvent) -> Bool) {
            self.handle = handle
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                return self.handle(event) ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}

extension NSEvent {
    /// The text being edited in the window this key is for.
    @MainActor var editor: NSTextView? {
        guard let text = window?.firstResponder as? NSTextView, text.isEditable else { return nil }
        return text
    }

    /// Neither ⌘, ⌃ nor ⌥ is held.
    var isPlain: Bool { modifierFlags.isDisjoint(with: [.command, .control, .option]) }
}
