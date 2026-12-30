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
        let leaf = "encore-grid-v2-\(app)-\(ProcessInfo.processInfo.processIdentifier).txt"
        queue.async {
            do {
                try snapshot.write(to: URL(fileURLWithPath: "/private/var/tmp/" + leaf), options: .atomic)
            } catch {
                try? snapshot.write(to: FileManager.default.temporaryDirectory.appendingPathComponent(leaf), options: .atomic)
            }
        }
    }

    @MainActor private(set) static var flashes = 0
    @MainActor static func flash() {
        flashes &+= 1
        if [1, 8, 64, 512].contains(flashes) { note("flash builds=\(flashes)") }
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
        if vertical, interactive, let window = scroll.window {
            let point = CGPoint(x: scroll.bounds.midX, y: scroll.bounds.midY)
            let hit = window.hitTest(scroll.convert(point, to: window), with: nil)
            note("touch insideList=\(hit?.isDescendant(of: scroll) == true) isCollection=\(scroll is UICollectionView)")
        }
    }
}

protocol StorageIndicator {}

#if !ENCORE_IOS15
// The observer immediately outside the gesture sees a Range<Int>. The one
// outside the destination sees the cover. Work on these already-built values
// so that every other gesture and NavigationStack stays entirely native.
@MainActor private protocol StorageLayer {
    var indicator: Bool { get }
    func grid() -> AnyView?
    func route(remaining: Int) -> AnyView?
}

extension ModifiedContent: StorageLayer where Content: View, Modifier: ViewModifier {
    fileprivate var indicator: Bool { modifier is any StorageIndicator }

    @MainActor fileprivate func grid() -> AnyView? {
        let source = String(describing: Content.self)
        guard source.contains("DragSelectionViewModifier") else { return nil }
        let gesture = String(describing: Modifier.self)
        guard gesture.contains("Gesture"), gesture.contains("SequenceGesture"),
              gesture.contains("LongPressGesture"), gesture.contains("DragGesture") else {
            StorageProbe.note("grid different gesture")
            return nil
        }
        StorageProbe.note("grid omitted drag selection")
        return AnyView(content)
    }

    @MainActor fileprivate func route(remaining: Int) -> AnyView? {
        guard let inner = content as? any StorageLayer else { return nil }
        if inner.indicator {
            let kind = String(describing: Modifier.self)
            let named = kind.contains("SweeperView")
            StorageProbe.note("nav indicator destination=\(kind.contains("NavigationDestination")) sweeper=\(named)")
            guard named || (remaining == 0 && kind.contains("NavigationDestination")) else { return nil }
            return AnyView(StorageDestination(source: content, destination: modifier))
        }
        guard remaining > 0, let child = inner.route(remaining: remaining - 1) else { return nil }
        return AnyView(child.modifier(modifier))
    }
}

// A path change can cause the list to register another destination before
// SwiftUI has finished resolving the previous one. Reuse only the registration
// during that synchronous pass. The list and the cover still get fresh values.
private struct StorageDestination<Source: View, Destination: ViewModifier>: View {
    let source: Source
    let destination: Destination
    @State private var pass = Pass()

    private final class Pass {
        var first: Destination?
        var count = 0
        @MainActor func registration(_ current: Destination) -> Destination {
            count += 1
            if let first {
                if [2, 8, 64, 512].contains(count) { StorageProbe.note("nav repeated=\(count)") }
                return first
            }
            first = current
            DispatchQueue.main.async { [weak self] in
                self?.first = nil
                self?.count = 0
            }
            return current
        }
    }

    var body: some View {
        source.modifier(pass.registration(destination))
            .onAppear { StorageProbe.note("nav grid appeared") }
            .onDisappear { StorageProbe.note("nav grid disappeared") }
    }
}

@_silgen_name("encore_storage_content")
@MainActor public func encoreStorageContent(_ view: Any, _ range: Bool) -> AnyView? {
    guard let app = StorageProbe.app else { return nil }
    if range {
        guard app == "photos" else { return nil }
        StorageProbe.note("grid range observer")
        return (view as? any StorageLayer)?.grid()
    }
    guard StorageProbe.flashes > 0 else { return nil }
    StorageProbe.note("nav observer")
    return (view as? any StorageLayer)?.route(remaining: 1)
}
#endif
#endif
