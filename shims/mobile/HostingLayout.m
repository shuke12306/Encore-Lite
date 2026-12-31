// A SwiftUI root can feed layout requests back into the same Core Animation
// commit hundreds of times. Let UIKit make progress, then carry outstanding
// requests to the next frame. Allow extra passes for size changes, but an
// alternating pair of proposed sizes must not restart the budget indefinitely.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#if ENCORE_AG_PERF
#import "Measure.h"
#endif
#import "WindowRefreshPolicy.h"

// Read once by the mobile Observation module, outside its reader locks.
__attribute__((visibility("hidden")))
uint32_t encoreWindowFallbackOnly(void) {
    return encoreUsesTargetedRefresh(NSBundle.mainBundle.bundleIdentifier.UTF8String);
}

@interface EncoreHostPasses : NSObject {
@public
    NSUInteger passes, total;
    CGSize size;
    BOOL pending;
    Class wrapper;
    BOOL root;
}
@end
@implementation EncoreHostPasses
@end

// Keep the existing four passes at each stable size. Allow two more
// full sets for remeasurement before yielding to the main queue.
enum { stableLimit = 4, frameLimit = 3 * stableLimit };
static char passesKey, classKey, sceneKey;

// A second full-window host can inherit the concrete root's methods.
// Exclude embedded controls and windows in unrelated scenes.
static BOOL fullHost(UIView *view) {
    UIWindow *window = view.window;
    if (!window || !CGSizeEqualToSize(view.bounds.size, window.bounds.size)) return NO;
    id scope = window.windowScene ?: (id)window;
    return objc_getAssociatedObject(scope, &sceneKey) != nil;
}

static void wrapHostMethod(Class cls, SEL selector, BOOL isLayout) {
    Method method = class_getInstanceMethod(cls, selector);
    void (*original)(UIView *, SEL) = (void *)method_getImplementation(method);
    IMP wrapped = imp_implementationWithBlock(^(UIView *view) {
        EncoreHostPasses *state = NSThread.isMainThread
            ? objc_getAssociatedObject(view, &passesKey) : nil;
        if (NSThread.isMainThread && (!state || !state->root) &&
            (state || isLayout) && !fullHost(view)) {
            original(view, selector);
            return;
        }
        if (!state && isLayout && NSThread.isMainThread) {
            state = [EncoreHostPasses new];
            state->wrapper = cls;
            objc_setAssociatedObject(view, &passesKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        // A separately registered subclass can call its wrapped superclass.
        // Count the pass only at the first wrapper for this instance.
        if (state && state->wrapper == cls) {
            CGSize size = view.bounds.size;
            if (isLayout) {
                if (!state->total) {
                    __weak UIView *host = view;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 16 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                        BOOL pending = state->pending;
                        state->pending = NO;
                        state->total = 0;
                        state->passes = 0;
#if ENCORE_AG_PERF
                        if (pending) encoreAGMark(AG_reschedules);
#endif
                        if (pending) [host setNeedsLayout];
                    });
                }
                if (state->total >= frameLimit) {
                    state->pending = YES;
#if ENCORE_AG_PERF
                    encoreAGMark(AG_layoutDeferred);
#endif
                    return;
                }
                if (!CGSizeEqualToSize(size, state->size)) {
                    state->size = size;
                    state->passes = 0;
                }
                if (state->passes >= stableLimit) {
                    state->pending = YES;
#if ENCORE_AG_PERF
                    encoreAGMark(AG_layoutDeferred);
#endif
                    return;
                }
                state->passes++;
                state->total++;
            } else if (state->total >= frameLimit ||
                       (state->passes >= stableLimit && CGSizeEqualToSize(size, state->size))) {
                state->pending = YES;
#if ENCORE_AG_PERF
                encoreAGMark(AG_requestsDeferred);
#endif
                return;
            }
        }
#if ENCORE_AG_PERF
        if (isLayout && state && state->wrapper == cls) {
            uint64_t start = encoreAGStart();
            encoreAGMark(AG_hostLayouts);
            original(view, selector);
            encoreAGEnd(AG_layoutUs, start);
            return;
        }
#endif
        original(view, selector);
    });
    // Add inherited methods on this concrete class only. Replacing a
    // superclass implementation would affect unrelated UIKit views.
    if (!class_addMethod(cls, selector, wrapped, method_getTypeEncoding(method)))
        class_replaceMethod(cls, selector, wrapped, method_getTypeEncoding(method));
}

void encoreTrackHostingLayout(UIView *view) {
    if (!view || !NSThread.isMainThread) return;
    Class cls = object_getClass(view);
    if (![NSStringFromClass(cls) containsString:@"HostingView"]) return;
    id scope = view.window.windowScene ?: (id)view.window;
    if (scope) objc_setAssociatedObject(scope, &sceneKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    EncoreHostPasses *existing = objc_getAssociatedObject(view, &passesKey);
    if (existing) {
        existing->root = YES;
        return;
    }
    if (!objc_getAssociatedObject(cls, &classKey)) {
        wrapHostMethod(cls, @selector(layoutSubviews), YES);
        wrapHostMethod(cls, @selector(setNeedsLayout), NO);
        objc_setAssociatedObject(cls, &classKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    EncoreHostPasses *root = [EncoreHostPasses new];
    root->wrapper = cls;
    root->root = YES;
    objc_setAssociatedObject(view, &passesKey, root, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
