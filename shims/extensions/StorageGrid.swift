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
        return AnyView(StorageRoute(source: source))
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

// iOS 16 can rebuild the cleanup grid while resolving its own destination.
// Admit the leading update immediately. A second update inside the window
// arms one trailing delivery. Until that delivery, later inputs only replace
// the source held by SwiftUI. No timer is needed for a single update.
struct StorageRefresh {
    static let interval: UInt64 = 16_000_000 // nanoseconds
    private(set) var revision: UInt = 0
    private var deadline: UInt64 = 0
    private var pending = false
    private var visible = true

    mutating func evaluate(at now: UInt64) -> UInt64? {
        guard visible else { pending = true; return nil }
        guard !pending else { return nil }
        if now < deadline {
            pending = true
            return deadline
        }
        revision &+= 1
        deadline = now + Self.interval
        return nil
    }

    // A callback from an earlier presentation must not consume the next
    // presentation's pending update. The next evaluation reads fresh input.
    mutating func wake(_ ticket: UInt) -> Bool {
        guard visible, pending, ticket == revision else { return false }
        pending = false
        deadline = 0
        return true
    }

    mutating func disappear() { visible = false }

    mutating func appear() -> Bool {
        guard !visible else { return false }
        visible = true
        deadline = 0
        return wake(revision)
    }
}

private struct StorageFrame<Source: View>: View, Equatable {
    let revision: UInt
    let source: Source
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.revision == rhs.revision }
    var body: some View { source }
}

private final class StoragePass: ObservableObject {
    private var refresh = StorageRefresh()
    @Published private var replay = false

    @MainActor func next() -> UInt {
        if let deadline = refresh.evaluate(at: DispatchTime.now().uptimeNanoseconds) {
            let ticket = refresh.revision
            DispatchQueue.main.asyncAfter(deadline: DispatchTime(uptimeNanoseconds: deadline)) { [weak self] in
                guard let self, self.refresh.wake(ticket) else { return }
                self.replay.toggle()
            }
        }
        return refresh.revision
    }

    @MainActor func appear() {
        if refresh.appear() { replay.toggle() }
    }

    @MainActor func disappear() { refresh.disappear() }
}

private struct StorageRoute<Source: View>: View {
    let source: Source
    @StateObject private var pass = StoragePass()

    var body: some View {
        StorageFrame(revision: pass.next(), source: source).equatable()
            .onAppear { pass.appear() }
            .onDisappear { pass.disappear() }
    }
}
#endif
