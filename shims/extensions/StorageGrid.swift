#if ENCORE_MOBILE && !ENCORE_IOS15
import Foundation
import SwiftUI

// Only the iOS 16 backport of the newer onChange overloads calls these
// adapters. Unrelated clients skip type lookup and view erasure entirely.
enum StorageClient: String {
    case one = "com.google.one"
    case photos = "com.google.photos"

    static let current = Bundle.main.bundleIdentifier.flatMap(StorageClient.init(rawValue:))

    // Type descriptions can include the complete hierarchy of a screen.
    // Cache decisions per type, never a view, a binding or an item.
    private struct Matches {
        private var values: [ObjectIdentifier: Bool] = [:]

        mutating func check(_ type: Any.Type, _ match: () -> Bool) -> Bool {
            let key = ObjectIdentifier(type)
            if let value = values[key] { return value }
            let value = match()
            if values.count < 128 { values[key] = value }
            return value
        }
    }

    @MainActor private static var gestures = Matches()
    @MainActor private static var destinations = Matches()

    // In Photos the observer of the index range wraps an optional long
    // press followed by drag. On iOS 16 it consumes both taps and pans.
    // Peel only that outer gesture and leave the list's own controls alone.
    @MainActor func grid<Source: View, Value>(_ source: Source, observing: Value.Type) -> AnyView? {
        guard self == .photos, Value.self == Range<Int>.self,
              let layer = source as? any StorageLayer,
              Self.gestures.check(Source.self, { layer.isDragSelection }) else { return nil }
        return layer.gridContent
    }

    // Both clients register the same media destination around their cleanup
    // grid. Match the structure, independent of modifier evaluation order.
    @MainActor func preview<Source: View>(_ source: Source) -> AnyView? {
        guard Self.destinations.check(Source.self, {
            let name = String(describing: Source.self)
            return name.contains("NavigationDestination") && name.contains("SweeperView")
                && (name.contains("GridView") || name.contains("CleanupView"))
        }) else { return nil }
        return AnyView(StorageRoute(source: AnyView(source)))
    }
}

@MainActor private protocol StorageLayer {
    var isDragSelection: Bool { get }
    var gridContent: AnyView { get }
}

extension ModifiedContent: StorageLayer where Content: View, Modifier: ViewModifier {
    @MainActor fileprivate var isDragSelection: Bool {
        guard String(describing: Content.self).contains("DragSelectionViewModifier") else { return false }
        let gesture = String(describing: Modifier.self)
        return gesture.contains("SequenceGesture") && gesture.contains("LongPressGesture")
            && gesture.contains("DragGesture")
    }

    @MainActor fileprivate var gridContent: AnyView { AnyView(content) }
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
#endif
