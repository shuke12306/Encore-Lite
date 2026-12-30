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
            // A late match must also be cached after many unrelated screens.
            if values.count == 128 { values.removeAll(keepingCapacity: true) }
            values[key] = value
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
            guard name.contains("NavigationDestination"), name.contains("SweeperView") else { return false }
            let types = name.split { !$0.isLetter && !$0.isNumber && $0 != "_" }
            return types.contains("SweeperView") && (types.contains("GridView") || types.contains("CleanupView"))
        }) else { return nil }
        // The grid can invalidate its destination while SwiftUI is resolving it.
        return AnyView(CoalescedUpdates(source: source))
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
#endif
