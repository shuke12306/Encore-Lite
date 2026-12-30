#if ENCORE_MOBILE
import SwiftUI
import UIKit
import Foundation

// Test branch only. Collect a bounded set of layout states, never item IDs,
// filenames, view text, account data, URLs or the coordinates of touches.
enum StorageProbe {
    static let app: String? = {
        switch Bundle.main.bundleIdentifier {
        case "com.google.one": return "one"
        case "com.google.photos": return "photos"
        default: return nil
        }
    }()

    private static let queue = DispatchQueue(label: "encore.storage.layout", qos: .utility)
    @MainActor private static var seen = Set<String>()
    @MainActor private static var lines = ""

    @MainActor static func note(_ event: String) {
        guard let app, seen.count < 48, seen.insert(event).inserted else { return }
        lines += event + "\n"
        let snapshot = Data(lines.utf8)
        let leaf = "encore-grid-v1-\(app)-\(ProcessInfo.processInfo.processIdentifier).txt"
        queue.async {
            do {
                try snapshot.write(to: URL(fileURLWithPath: "/private/var/tmp/" + leaf), options: .atomic)
            } catch {
                try? snapshot.write(to: URL(fileURLWithPath: NSTemporaryDirectory() + leaf), options: .atomic)
            }
        }
    }

    @MainActor static func sample(_ scroll: UIScrollView) {
        let inset = scroll.adjustedContentInset
        let vertical = scroll.contentSize.height + inset.top + inset.bottom > scroll.bounds.height + 1
        let horizontal = scroll.contentSize.width + inset.left + inset.right > scroll.bounds.width + 1
        var node: UIView? = scroll
        var interactive = true
        while let view = node {
            if !view.isUserInteractionEnabled || view.isHidden || view.alpha < 0.01 { interactive = false }
            node = view.superview
        }
        let pan = scroll.panGestureRecognizer
        note("grid vertical=\(vertical) horizontal=\(horizontal) enabled=\(scroll.isScrollEnabled) pan=\(pan.isEnabled) visibleAndInteractive=\(interactive) moved=\(scroll.isDragging || scroll.isDecelerating)")
    }
}
#endif
