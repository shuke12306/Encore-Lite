#if ENCORE_MOBILE
import SwiftUI
import Foundation

enum StorageProbe {
    static let app: String? = {
        switch Bundle.main.bundleIdentifier {
        case "com.google.one": return "one"
        case "com.google.photos": return "photos"
        default: return nil
        }
    }()

    @MainActor private(set) static var hasFlashed = false
    @MainActor private(set) static var awaitingObserver = false
    @MainActor static func flash() {
        hasFlashed = true
        if !awaitingObserver {
            awaitingObserver = true
            DispatchQueue.main.async { awaitingObserver = false }
        }
    }

    @MainActor static func consumeFlash() -> Bool {
        defer { awaitingObserver = false }
        return awaitingObserver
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
            return nil
        }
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
                        self.replay.toggle()
                    }
                }
            }
            if evaluations <= 3 { revision &+= 1 }
            return revision
        }
    }

    var body: some View {
        StorageFrame(revision: pass.next(), source: source).equatable()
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
    let matched = (flash && (immediatelyAfterFlash || grid || destination || sweeper)) || (sweeper && destination)
    if storageTypes.count < 128 { storageTypes[key] = matched }
    return matched
}

@_silgen_name("encore_storage_content")
@MainActor public func encoreStorageContent(_ view: Any, _ range: Bool) -> AnyView? {
    guard let app = StorageProbe.app else { return nil }
    if range {
        guard app == "photos" else { return nil }
        return (view as? any StorageLayer)?.grid()
    }
    guard StorageProbe.hasFlashed else { return nil }
    guard storageRoute(type(of: view)), let original = view as? any View else { return nil }
    return AnyView(StorageRoute(source: AnyView(original)))
}
#endif
#endif
