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
        let leaf = "encore-grid-v3-\(app)-\(ProcessInfo.processInfo.processIdentifier).txt"
        queue.async {
            do {
                try snapshot.write(to: URL(fileURLWithPath: "/private/var/tmp/" + leaf), options: .atomic)
            } catch {
                try? snapshot.write(to: FileManager.default.temporaryDirectory.appendingPathComponent(leaf), options: .atomic)
            }
        }
    }

    @MainActor private(set) static var flashes = 0
    @MainActor private(set) static var awaitingObserver = false
    @MainActor static func flash() {
        flashes &+= 1
        if !awaitingObserver {
            awaitingObserver = true
            DispatchQueue.main.async { awaitingObserver = false }
        }
        if [1, 8, 64, 512].contains(flashes) { note("flash builds=\(flashes)") }
    }

    @MainActor static func consumeFlash() -> Bool {
        defer { awaitingObserver = false }
        return awaitingObserver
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

#if !ENCORE_IOS15
// The observer immediately outside the gesture sees a Range<Int>. The one
// outside the destination sees the cover. Work on these already-built values
// so that every other gesture and NavigationStack stays entirely native.
@MainActor private protocol StorageLayer {
    func grid() -> AnyView?
}

extension ModifiedContent: StorageLayer where Content: View, Modifier: ViewModifier {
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
}

// The inner destination can be hidden inside SwiftUI's private cover.
// Keep the already constructed view intact. Coalesce re-entrant evaluations
// of this one observer and always replay its most recent input on the main
// queue. Do not compare media, retain item keys, or replace the destination.
private struct StorageFrame: View, Equatable {
    let revision: UInt
    let source: AnyView
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.revision == rhs.revision }
    var body: some View { source }
}

private struct StorageRoute: View {
    let source: AnyView
    @StateObject private var pass = Pass()

    private final class Pass: ObservableObject {
        private var revision: UInt = 0
        private var evaluations = 0
        @Published private var replay = false

        @MainActor func next() -> UInt {
            evaluations += 1
            if evaluations == 1 {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16)) { [weak self] in
                    guard let self else { return }
                    let skipped = self.evaluations > 3
                    self.evaluations = 0
                    if skipped {
                        StorageProbe.note("nav replay latest")
                        self.replay.toggle()
                    }
                }
            }
            if evaluations <= 3 { revision &+= 1 }
            if [4, 16, 64, 512].contains(evaluations) {
                StorageProbe.note("nav same pass=\(evaluations)")
            }
            return revision
        }
    }

    var body: some View {
        StorageFrame(revision: pass.next(), source: source).equatable()
            .onAppear { StorageProbe.note("nav grid appeared") }
            .onDisappear { StorageProbe.note("nav grid disappeared") }
    }
}

@MainActor private var storageTypes: [ObjectIdentifier: Bool] = [:]

@MainActor private func storageRoute(_ type: Any.Type) -> Bool {
    let key = ObjectIdentifier(type)
    let immediatelyAfterFlash = StorageProbe.consumeFlash()
    if let known = storageTypes[key] { return known }
    let name = String(describing: type)
    let flash = name.contains("FlashTrigger")
    let destination = name.contains("NavigationDestination")
    let sweeper = name.contains("SweeperView")
    let grid = name.contains("GridView") || name.contains("CleanupView")
    StorageProbe.note("nav shape flash=\(flash) destination=\(destination) sweeper=\(sweeper) grid=\(grid)")
    let matched = (flash && (immediatelyAfterFlash || grid || destination || sweeper)) || (sweeper && destination)
    if storageTypes.count < 128 { storageTypes[key] = matched }
    return matched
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
    guard storageRoute(type(of: view)), let original = view as? any View else { return nil }
    StorageProbe.note("nav route matched")
    return AnyView(StorageRoute(source: AnyView(original)))
}
#endif
#endif
