import SwiftUI
import UIKit

#if ENCORE_AG_PERF
@_silgen_name("encoreAGScroll") private func agScroll(_ address: UnsafeMutableRawPointer, _ target: UInt32)
@MainActor func measureScroll(_ view: UIScrollView, target: Bool = false) {
    agScroll(Unmanaged.passUnretained(view).toOpaque(), target ? 1 : 0)
}
#endif

// SwiftUI 18 exposes the scroll view's geometry as a value. Non-frozen
// layout lets the client obtain the size and alignment from this module.
public struct ScrollGeometry: Equatable, CustomDebugStringConvertible {
    public var contentOffset: CGPoint
    public var contentSize: CGSize
    private var insets: EdgeInsets
    public var containerSize: CGSize
    public var contentInsets: EdgeInsets {
        @_silgen_name("$s7SwiftUI14ScrollGeometryV13contentInsetsAA04EdgeF0Vvg")
        get { insets }
        set { insets = newValue }
    }
    public var visibleRect: CGRect {
        CGRect(origin: contentOffset, size: containerSize).intersection(CGRect(origin: .zero, size: contentSize))
    }
    public var bounds: CGRect { CGRect(origin: contentOffset, size: containerSize) }
    public init(contentOffset: CGPoint, contentSize: CGSize, contentInsets: EdgeInsets, containerSize: CGSize) {
        (self.contentOffset, self.contentSize, insets, self.containerSize) = (contentOffset, contentSize, contentInsets, containerSize)
    }
    public var debugDescription: String { "ScrollGeometry(contentOffset: \(contentOffset), contentSize: \(contentSize), contentInsets: \(insets), containerSize: \(containerSize))" }
    @MainActor init(_ scroll: UIScrollView) {
        let inset = scroll.adjustedContentInset
        contentOffset = scroll.contentOffset
        containerSize = scroll.bounds.size
        contentSize = scroll.contentSize
        let rtl = scroll.effectiveUserInterfaceLayoutDirection == .rightToLeft
        insets = EdgeInsets(top: inset.top, leading: rtl ? inset.right : inset.left,
                            bottom: inset.bottom, trailing: rtl ? inset.left : inset.right)
    }
}

@frozen public enum ScrollPhase: Equatable, CustomDebugStringConvertible {
    public var debugDescription: String {
        switch self {
        case .idle: return "ScrollPhase.idle"
        case .tracking: return "ScrollPhase.tracking"
        case .interacting: return "ScrollPhase.interacting"
        case .decelerating: return "ScrollPhase.decelerating"
        case .animating: return "ScrollPhase.animating"
        }
    }
    case idle, tracking, interacting, decelerating, animating
    public var isScrolling: Bool {
        @_silgen_name("$s7SwiftUI11ScrollPhaseO11isScrollingSbvg")
        get { self != .idle }
    }
    public static func ==(lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle), (.tracking, .tracking), (.interacting, .interacting),
             (.decelerating, .decelerating), (.animating, .animating): return true
        default: return false
        }
    }
}
public struct ScrollPhaseChangeContext {
    public let geometry: ScrollGeometry
    public var velocity: CGVector? = nil
}

// A passive background probe observes only scroll geometry. It never replaces
// the scroll view's delegate or takes part in hit testing.
final class ScrollProbe: UIView {
    weak var scroll: UIScrollView?
    var handle: ((UIScrollView) -> Void)?
    private var observations: [NSKeyValueObservation] = []
    private var pending = false
    private var retry: DispatchWorkItem?
    private var attempts = 0
    private var provisional = false
    private var visibilityChanged = false
    /// For what is set on a scroll view from outside: the one this is behind, never the one it is in.
    var isSetting = false
    /// When false, ignore scroll offset changes and react only to size, contentSize and inset changes.
    var tracksOffset = true

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            retry?.cancel()
            retry = nil
            attempts = 0
            observations.removeAll()
            scroll = nil
        } else { requestSample() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        requestSample()
    }

    func requestSample() {
        #if ENCORE_AG_PERF
        AGMetric.scrollRequests.count()
        #endif
        guard !pending, window != nil else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pending = false
            guard self.window != nil else { return }
            #if ENCORE_AG_PERF
            AGMetric.scrollRuns.count()
            let agBegan = AGMetric.start()
            defer { AGMetric.scrollUs.elapsed(agBegan) }
            #endif
            if self.scroll == nil || self.scroll?.window !== self.window {
                self.observations.removeAll()
                self.scroll = nil
                self.attach()
            } else if self.visibilityChanged {
                self.attach()
            }
            self.visibilityChanged = false
            if let scroll = self.scroll {
                #if ENCORE_AG_PERF
                measureScroll(scroll)
                if scroll.isDragging { AGMetric.dragging.count() }
                if scroll.isDecelerating { AGMetric.coasting.count() }
                if scroll.refreshControl?.isRefreshing == true { AGMetric.refreshing.count() }
                #endif
                self.handle?(scroll)
            }
            if self.scroll == nil || self.provisional {
                self.retryAttachment()
            } else {
                self.retry?.cancel()
                self.retry = nil
                self.attempts = 0
            }
        }
    }

    // UIKit may install the backing scroll view after SwiftUI has
    // finished laying out the probe. No geometry observation exists yet
    // to wake us up. Limit the search to six retries per attachment.
    private func retryAttachment() {
        guard retry == nil, attempts < 6 else { return }
        let delay = 32 << attempts
        attempts += 1
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.window != nil else { return }
            self.retry = nil
            // A faded sibling can stay attached while the foreground
            // list is installed. Recheck on this bounded timer only.
            if self.provisional { self.attach() }
            self.requestSample()
        }
        retry = item
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay), execute: item)
    }

    private func attach() {
        #if ENCORE_AG_PERF
        AGMetric.attachments.count()
        let began = AGMetric.start()
        defer { AGMetric.attachUs.elapsed(began) }
        #endif
        var parent = superview
        var best: UIScrollView?
        var bestArea: CGFloat = 0
        var bestVisible = false
        var host: UIView?
        let region = convert(bounds, to: nil)
        // A full-window background can be larger than the foreground
        // list, even while a parent has faded it out. Keep transparent
        // sources eligible when they are the only match: initial geometry
        // can itself be what allows the content to become visible.
        func consider(_ view: UIView, visible: Bool) {
            guard !view.isHidden, view !== self else { return }
            let drawn = visible && view.alpha > 0
            if let candidate = view as? UIScrollView, !(candidate is UITextView) {
                let intersection = region.intersection(candidate.convert(candidate.bounds, to: nil))
                let area = intersection.width * intersection.height
                if area > 0 && (drawn == bestVisible ? area > bestArea : drawn) {
                    bestArea = area
                    bestVisible = drawn
                    best = candidate
                }
                return
            }
            for child in view.subviews { consider(child, visible: drawn) }
        }
        while let view = parent {
            if let owner = view as? UIScrollView {
                // Put on a scroll view that is itself in the content of another, this lies behind it and is as large.
                for child in view.subviews { consider(child, visible: true) }
                if let inner = best, isSetting || Self.same(region, inner.convert(inner.bounds, to: nil)) { host = view; break }
                (best, bestArea) = isSetting ? (nil, 0) : (owner, 0)
                bestVisible = !isSetting
                break
            }
            if String(describing: type(of: view)).hasPrefix("_UIHostingView") {
                host = view
                for child in view.subviews { consider(child, visible: true) }
                break
            }
            parent = view.superview
        }
        provisional = best != nil && !bestVisible
        guard let best else {
            observations.removeAll()
            scroll = nil
            return
        }
        guard best !== scroll else { return }
        scroll = best
        var list: [NSKeyValueObservation] = [
            best.observe(\.contentSize) { [weak self] _, _ in self?.scheduleSample() },
            best.observe(\.contentInset) { [weak self] _, _ in self?.scheduleSample() }
        ]
        if tracksOffset {
            list.append(best.observe(\.contentOffset) { [weak self] _, _ in self?.scheduleSample() })
            list.append(best.observe(\.bounds) { [weak self] _, _ in self?.scheduleSample() })
        } else {
            list.append(best.observe(\.bounds, options: [.old, .new]) { [weak self] _, change in
                if change.oldValue?.size != change.newValue?.size { self?.scheduleSample() }
            })
        }
        observations = list
        // During a cross-fade the old list can stay in the window without
        // sending another layout or offset change. Observe only the path
        // that won the sibling search. An enclosing scroll always owns its
        // probe, regardless of its ancestors' opacity.
        guard let host else { return }
        var current: UIView? = best
        while let node = current, node !== host {
            observations.append(node.observe(\.alpha) { [weak self] _, _ in
                self?.recheckVisibility()
            })
            observations.append(node.observe(\.isHidden) { [weak self] _, _ in
                self?.recheckVisibility()
            })
            current = node.superview
        }
    }

    private static func same(_ a: CGRect, _ b: CGRect) -> Bool {
        let common = a.intersection(b), area = common.width * common.height
        return area > 0 && area >= 0.85 * a.width * a.height && area >= 0.85 * b.width * b.height
    }

    private nonisolated func scheduleSample() {
        if Thread.isMainThread {
            MainActor.assumeIsolatedAnyway { self.requestSample() }
        } else {
            DispatchQueue.main.async { [weak self] in self?.requestSample() }
        }
    }

    private nonisolated func recheckVisibility() {
        DispatchQueue.main.async { [weak self] in
            self?.visibilityChanged = true
            self?.requestSample()
        }
    }
}

struct GeometryProbe<Value: Equatable>: UIViewRepresentable {
    let transform: (UIScrollView) -> Value
    let action: (Value, Value, UIScrollView) -> Void
    var deliverInitial = false
    final class Coordinator {
        weak var source: UIScrollView?
        var previous: Value?
        var endCheck: DispatchWorkItem?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> ScrollProbe {
        let view = ScrollProbe()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: ScrollProbe, context: Context) {
        let state = context.coordinator
        view.handle = { [weak view] scroll in
            #if ENCORE_AG_PERF
            AGMetric.geometryCalls.count()
            let began = AGMetric.start()
            defer { AGMetric.geometryUs.elapsed(began) }
            #endif
            let value = transform(scroll)
            let old = state.source === scroll ? state.previous : nil
            state.source = scroll
            state.previous = .some(value)
            if let old {
                if old != value {
                    #if ENCORE_AG_PERF
                    AGMetric.geometryChanges.count()
                    #endif
                    action(old, value, scroll)
                }
            } else if deliverInitial {
                // The scroll view can already have its final size when
                // the background probe first enters the window.
                action(value, value, scroll)
            }
            if Value.self == ScrollPhase.self {
                state.endCheck?.cancel()
                if scroll.isDragging || scroll.isDecelerating || scroll.isTracking {
                    let item = DispatchWorkItem { [weak view] in view?.requestSample() }
                    state.endCheck = item
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
                }
            }
        }
        view.requestSample()
    }
}

@MainActor func phase(_ scroll: UIScrollView) -> ScrollPhase {
    if scroll.isDragging { return .interacting }
    if scroll.isTracking { return .tracking }
    if scroll.isDecelerating { return .decelerating }
    if let layer = scroll.layer.presentation(), layer.bounds.origin != scroll.bounds.origin { return .animating }
    return .idle
}
