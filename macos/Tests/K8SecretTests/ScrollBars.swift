import AppKit
import ObjectiveC
import XCTest
@testable import K8Secret

/// Both kinds of scroll bar, whatever this Mac is set to: the one that hides
/// (a trackpad) and the one that is always shown and takes 15 points (a mouse,
/// or a Mac without a trackpad, like GitHub's). Only this process sees it;
/// nothing is written to any setting.
@MainActor
enum ScrollBars {
    static let both: [NSScroller.Style] = [.overlay, .legacy]
    private nonisolated(unsafe) static var chosen: NSScroller.Style?
    private static var swapped = false

    /// Everything already on screen changes at once, as when a mouse is plugged in.
    static func use(_ style: NSScroller.Style?) {
        if !swapped {
            swapped = true
            let method = class_getClassMethod(NSScroller.self, #selector(getter: NSScroller.preferredScrollerStyle))!
            typealias Getter = @convention(c) (AnyClass, Selector) -> Int
            let real = unsafeBitCast(method_getImplementation(method), to: Getter.self)
            let block: @convention(block) (AnyClass) -> Int = { type in
                chosen?.rawValue ?? real(type, #selector(getter: NSScroller.preferredScrollerStyle))
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
        chosen = style
        // What AppKit does to every scroll view when the real setting changes.
        func change(_ view: NSView) {
            (view as? NSScrollView)?.scrollerStyle = NSScroller.preferredScrollerStyle
            view.subviews.forEach(change)
        }
        NSApplication.shared.windows.compactMap(\.contentView).forEach(change)
        NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
    }

    private static func first(in view: NSView?) -> NSScrollView? {
        (view as? NSScrollView) ?? view?.subviews.lazy.compactMap { first(in: $0) }.first
    }

    /// How much of its width the first scroll view gives to an always-shown bar.
    static func taken(in view: NSView?) -> CGFloat? {
        first(in: view).map { $0.frame.width - $0.contentView.frame.width }
    }

    /// The width it has left beside the bar. Wider content would lie under the bar.
    static func free(in view: NSView?) -> CGFloat? { first(in: view)?.contentView.frame.width }

    /// Runs `body` with each kind, and leaves the Mac's own behind.
    static func each(_ body: @MainActor (String) async throws -> Void) async rethrows {
        defer { use(nil) }
        for style in both {
            use(style)
            try await body(style == .legacy ? "bar always shown" : "bar that hides")
        }
    }
}
