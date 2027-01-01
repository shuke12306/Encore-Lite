// Opt-in iOS 16 diagnostic. Only an explicitly tapped, marked empty composer
// can get one delayed focus request. No text, key events or saved coordinates.
#if __has_include(<UIKit/UIGestureRecognizerSubclass.h>)
#import <UIKit/UIGestureRecognizerSubclass.h>
#endif
#import <objc/runtime.h>

__attribute__((visibility("hidden")))
@interface EncoreTapTiming : UIGestureRecognizer
@end
#include "FocusClock.h"

__attribute__((visibility("hidden")))
@interface EncoreComposerTiming : NSObject
@property(nonatomic, strong) EncoreTapTiming *probe;
@property(nonatomic, weak) UIView *field, *otherEditor;
@property(nonatomic) unsigned generation;
@property(nonatomic) BOOL seenField, announced, shown;
@end
static EncoreComposerTiming *focusOwner;
static FocusClock focusClock;
static NSString *focusPath;

static bool focusEditor(UIView *v) {
    if ([v isKindOfClass:UITextView.class]) {
        UITextView *t = (UITextView *)v;
        return !t.isSecureTextEntry && t.editable;
    }
    if ([v isKindOfClass:UITextField.class]) {
        UITextField *f = (UITextField *)v;
        return !f.isSecureTextEntry && f.enabled;
    }
    return false;
}

static UIWindow *focusWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] ||
            scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows)
            if (w.isKeyWindow && w.windowLevel == UIWindowLevelNormal && !w.hidden) return w;
    }
    return nil;
}

// Only consider a visible, wide editor in the lower part of the app window.
static bool focusCandidate(UIView *v, UIWindow *w) {
    if (!w || !focusEditor(v) || v.window != w || v.hidden || v.alpha < 0.01) return false;
    CGRect r = [v convertRect:v.bounds toView:w];
    return CGRectIntersectsRect(w.bounds,r) && CGRectGetWidth(r) >= CGRectGetWidth(w.bounds)*0.30 &&
        CGRectGetHeight(r) >= 12 && CGRectGetMidY(r) >= CGRectGetHeight(w.bounds)*0.38;
}

// A sibling may cover the editor. Test geometry only at contact, with a
// fixed search budget. Skip transcript rows and never persist the point.
static UIView *focusBelow(UIView *v, UIWindow *w, CGPoint p, unsigned *budget, unsigned depth) {
    if (!*budget || depth > 36 || v.hidden || v.alpha < .01) return nil;
    --*budget;
    if (v.clipsToBounds && !CGRectContainsPoint(v.bounds,[v convertPoint:p fromView:w])) return nil;
    if (focusCandidate(v,w) && CGRectContainsPoint([v convertRect:v.bounds toView:w],p)) return v;
    if ([v isKindOfClass:UITableView.class] || [v isKindOfClass:UICollectionView.class]) return nil;
    for (UIView *one in v.subviews.reverseObjectEnumerator) {
        if (!*budget) break;
        UIView *hit = focusBelow(one,w,p,budget,depth+1);
        if (hit) return hit;
    }
    return nil;
}

static unsigned focusFlags(void) {
    UIView *v = focusOwner.field;
    return (v ? 1u:0) | (v.window ? 2u:0) | (v.window.isKeyWindow ? 4u:0) |
        (v.isFirstResponder ? 8u:0) | (focusOwner.announced ? 16u:0) |
        (focusOwner.shown ? 32u:0) | (focusOwner.probe.view ? 64u:0) |
        (v && v.userInteractionEnabled && !v.hidden ? 128u:0);
}

static void focusRecord(unsigned event, unsigned value) {
    if (!live || !focusOwner || !NSThread.isMainThread) return;
    if (!focusAppend(&focusClock, sat((micros()-origin)/1000),event,focusFlags(),value)) return;
    FocusRow row = focusClock.rows[focusClock.count-1];
    NSString *file = focusPath;
    uint32_t seq = run;
    dispatch_async(writer,^{
        @autoreleasepool {
            static NSMutableString *buffer;
            if (row.kind == kStart)
                buffer = [NSMutableString stringWithString:@"run,atMs,event,flags,value\n"];
            [buffer appendFormat:@"%u,%u,%u,%u,%u\n",seq,row.at,row.kind,row.flags,row.value];
            [buffer writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        }
    });
}

static void focusTrack(UIView *editor) {
    if (focusOwner.seenField && focusOwner.field != editor) focusRecord(kReplacement,0);
    focusOwner.seenField=YES;
    focusOwner.field=editor;
}

// Use a non-recognizing observer. It fails on lift and cannot prevent or be
// prevented by another gesture. A point exists only for the lifetime of a tap.
static char composerKey;
static __weak UIView *lastComposer;
__attribute__((visibility("hidden")))
void encoreCPComposer(void *ptr) {
    if (!NSThread.isMainThread || !ptr) return;
    static dispatch_once_t once;
    static BOOL allowed;
    dispatch_once(&once,^{ allowed = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.openai.chat"]; });
    if (!allowed) return;
    UIView *v=(__bridge UIView *)ptr;
    if (lastComposer == v) return;
    lastComposer=v;
    objc_setAssociatedObject(v,&composerKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static bool isMarked(UIView *v) {
    for (;v;v=v.superview) if (objc_getAssociatedObject(v,&composerKey)) return true;
    return false;
}
static bool visiblePath(UIView *v, UIWindow *w) {
    if (!w || v.window != w || !w.isKeyWindow) return false;
    for (;v;v=v.superview) {
        if (v.hidden || v.alpha < 0.05 || !v.userInteractionEnabled) return false;
        if ([v isKindOfClass:UIScrollView.class]) {
            UIScrollView *s=(UIScrollView *)v;
            if (s.dragging || s.decelerating) return false;
        }
    }
    return true;
}

static unsigned focusRoute(UIView *editor, UIView *hit, UIWindow *w) {
    unsigned route=0;
    if (editor && (editor==hit || [hit isDescendantOfView:editor])) route |= routeDirect;
    else if (hit && [editor isDescendantOfView:hit]) route |= routeHost;
    for (UIView *v=hit; v && v!=editor; v=v.superview) {
        if ([v isKindOfClass:UIControl.class]) { route |= routeControl; break; }
    }
    if (!editor) return route;
    if (isMarked(editor)) route |= routeMarked;
    if (visiblePath(editor,w)) route |= routeInteractive;
    if (focusEditor(editor)) route |= routeEditable;
    if (w && editor.window==w && w.isKeyWindow && !w.hidden) route |= routeAttached;
    if (w && focusCandidate(editor,w)) {
        CGRect r=[editor convertRect:editor.bounds toView:w];
        if (CGRectGetMidY(r) > .64*CGRectGetHeight(w.bounds) && CGRectGetHeight(r) <= 100)
            route |= routeLower;
    }
    return route;
}

static BOOL eligibleForRetry(UITextView *v, UIView *hit, UIWindow *w) {
    if (!v || !hit || !w || hit.window!=w || w!=focusWindow() ||
        !focusAllowsTap(focusRoute(v,hit,w),0,0) || !visiblePath(hit,w) ||
        v.isFirstResponder || !v.canBecomeFirstResponder || v.hasText) return NO;
    UIViewController *top=w.rootViewController;
    while (top.presentedViewController) top=top.presentedViewController;
    return top.viewIfLoaded && !top.isBeingDismissed && !top.isBeingPresented &&
        [v isDescendantOfView:top.viewIfLoaded];
}

@interface EncoreTapTiming ()
@property(nonatomic, weak) UITouch *finger;
@property(nonatomic, weak) UITextView *candidate;
@property(nonatomic, weak) UIView *hit;
@property(nonatomic) CGPoint down;
@property(nonatomic) uint64_t start;
@property(nonatomic) unsigned route, ticket;
@property(nonatomic) double travelSquared;
@end

@implementation EncoreTapTiming
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other { return NO; }
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other { return NO; }
- (void)reset {
    [super reset];
    self.finger=nil; self.candidate=nil; self.hit=nil; self.down=CGPointZero;
    self.start=0; self.route=0; self.travelSquared=0;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    EncoreComposerTiming *owner=focusOwner;
    if (owner && owner.probe==self) owner.generation++;
    UITouch *t=touches.anyObject;
    UIWindow *w=t.window;
    if (!owner || owner.probe!=self || !live || owner.shown || owner.announced ||
        self.start || touches.count!=1 || t.type!=UITouchTypeDirect ||
        !w || w!=self.view || !w.isKeyWindow || w.windowLevel!=UIWindowLevelNormal) {
        self.state=UIGestureRecognizerStateFailed;
        return;
    }
    CGPoint p=[t locationInView:w];
    if (p.y < CGRectGetHeight(w.bounds)*.55) { self.state=UIGestureRecognizerStateFailed; return; }
    UIView *editor=nil;
    for (UIView *v=t.view;v;v=v.superview) {
        if ([v isKindOfClass:UITextView.class] || [v isKindOfClass:UITextField.class]) {
            if ([(id<UITextInputTraits>)v isSecureTextEntry]) {
                self.state=UIGestureRecognizerStateFailed; return;
            }
            editor=v;
            break;
        }
    }
    if (!editor) {
        unsigned budget=96;
        UIView *recent=lastComposer;
        if (recent && recent.window==w) editor=focusBelow(recent,w,p,&budget,0);
        budget=550;
        if (!editor) editor=focusBelow(w,w,p,&budget,0);
    }
    unsigned route=focusRoute(editor,t.view,w);
    if (!editor) {
        // Includes a possible host with no visible native input yet. Diagnostic
        // only. Do not equate the lower area with an editor or attempt focus.
        if (p.y > .68*CGRectGetHeight(w.bounds) && p.y < CGRectGetHeight(w.bounds)-w.safeAreaInsets.bottom &&
            p.x > .06*CGRectGetWidth(w.bounds) && p.x < .94*CGRectGetWidth(w.bounds))
            focusRecord(kUnresolved,route);
        self.state=UIGestureRecognizerStateFailed;
        return;
    }
    focusTrack(editor);
    focusRecord(route & routeDirect ? kContact:kCovered,route);
    if (![editor isKindOfClass:UITextView.class] || !focusAllowsTap(route,0,0) ||
        !eligibleForRetry((UITextView *)editor,t.view,w)) {
        self.state=UIGestureRecognizerStateFailed; return;
    }
    self.start=micros(); self.ticket=owner.generation; self.finger=t; self.candidate=(UITextView *)editor;
    self.hit=t.view; self.down=p; self.route=route;
}
- (void)measure:(UITouch *)touch {
    CGPoint p=[touch locationInView:self.view];
    double x=p.x-self.down.x,y=p.y-self.down.y;
    self.travelSquared=fmax(self.travelSquared,x*x+y*y);
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (self.finger) [self measure:self.finger];
    if (self.travelSquared>64) self.state=UIGestureRecognizerStateFailed;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    self.state=UIGestureRecognizerStateFailed;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *t=self.finger;
    if (t && [touches containsObject:t] && self.candidate && self.hit && self.start &&
        focusOwner && focusOwner.probe==self) {
        [self measure:t];
        uint64_t lifted=micros();
        if (focusAllowsTap(self.route,lifted-self.start,self.travelSquared) && t.tapCount==1) {
            [self scheduleRetry:lifted];
        }
    }
    self.state=UIGestureRecognizerStateFailed;
}
- (void)scheduleRetry:(uint64_t)lifted {
    __weak UITextView *weakField=self.candidate;
    __weak UIView *weakHit=self.hit;
    __weak UIWindow *weakWindow=weakField.window;
    __weak EncoreComposerTiming *weakOwner=focusOwner;
    unsigned generation=self.ticket;
    focusRecord(kLift,1);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)focusWaitMs*NSEC_PER_MSEC),
                   dispatch_get_main_queue(),^{
        EncoreComposerTiming *owner=weakOwner;
        UITextView *v=weakField;
        if (!owner || !live || owner!=focusOwner) return;
        BOOL busy=owner.announced || owner.shown || v.isFirstResponder || owner.otherEditor ||
            UIApplication.sharedApplication.applicationState!=UIApplicationStateActive;
        if (!focusCanRetry(v && owner.field==v, owner.generation!=generation, busy, micros()-lifted) ||
            !eligibleForRetry(v,weakHit,weakWindow)) {
            focusRecord(kSkip,0); return;
        }
        owner.generation++;
        focusRecord(kRetry,0);
        BOOL accepted=[v becomeFirstResponder];
        if (focusOwner==owner) focusRecord(kResult,accepted?1:0);
    });
}
@end

@implementation EncoreComposerTiming
- (void)edit:(NSNotification *)n {
    if (!NSThread.isMainThread || self != focusOwner || !live) return;
    UIView *v=n.object;
    self.generation++;
    if ([n.name isEqualToString:UITextViewTextDidEndEditingNotification] ||
        [n.name isEqualToString:UITextFieldTextDidEndEditingNotification]) {
        if (v && v == self.otherEditor) self.otherEditor=nil;
        if (v && v == self.field) focusRecord(kEnd,0);
    } else if (focusCandidate(v,focusWindow())) {
        self.otherEditor=v;
        focusTrack(v);
        focusRecord(kBegin,0);
        focusRecord(kTarget,focusRoute(v,v,v.window));
    } else if (v) {
        self.otherEditor=v;
    }
}
- (void)keyboard:(NSNotification *)n {
    if (!NSThread.isMainThread || self != focusOwner || !live) return;
    self.generation++;
    unsigned kind=kFrame;
    if ([n.name isEqualToString:UIKeyboardWillShowNotification]) { kind=kWillShow; self.announced=YES; }
    else if ([n.name isEqualToString:UIKeyboardDidShowNotification]) { kind=kDidShow; self.shown=YES; }
    else if ([n.name isEqualToString:UIKeyboardWillHideNotification]) { kind=kWillHide; self.announced=NO; }
    else if ([n.name isEqualToString:UIKeyboardDidHideNotification]) { kind=kDidHide; self.shown=NO; self.announced=NO; }
    double seconds=[n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    focusRecord(kind,seconds>0 && seconds<=10 ? (unsigned)(1000*seconds+.5):0);
}
@end

static void focusStop(unsigned cause) {
    if (!focusOwner) return;
    focusRecord(kStop,cause);
    [NSNotificationCenter.defaultCenter removeObserver:focusOwner];
    EncoreTapTiming *g=focusOwner.probe;
    [g.view removeGestureRecognizer:g];
    focusOwner=nil;
    focusPath=nil;
}
static void focusPoll(void) {
    if (!focusOwner) return;
    if (micros()-origin >= 1000ULL*focusLifetimeMs || focusClock.count >= focusMax-1) {
        focusStop(4);
        return;
    }
    EncoreTapTiming *g=focusOwner.probe;
    UIWindow *w=focusWindow();
    if (g.view != w) {
        focusOwner.generation++;
        [g.view removeGestureRecognizer:g];
        [w addGestureRecognizer:g];
        focusRecord(kWindow,0);
    }
    focusRecord(kPoll,0);
}
static void focusStart(void) {
    focusClock=(FocusClock){0};
    focusOwner=[EncoreComposerTiming new];
    focusPath=[NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"encore-chat-focus-%u.csv",run]];
    EncoreTapTiming *g=[[EncoreTapTiming alloc] initWithTarget:nil action:NULL];
    g.allowedTouchTypes=@[@(UITouchTypeDirect)];
    g.delaysTouchesBegan=NO;
    g.delaysTouchesEnded=NO;
    g.cancelsTouchesInView=NO;
    focusOwner.probe=g;
    focusRecord(kStart,0);
    NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
    for (NSString *name in @[UITextViewTextDidBeginEditingNotification, UITextViewTextDidEndEditingNotification,
                             UITextFieldTextDidBeginEditingNotification, UITextFieldTextDidEndEditingNotification])
        [nc addObserver:focusOwner selector:@selector(edit:) name:name object:nil];
    for (NSString *name in @[UIKeyboardWillShowNotification,UIKeyboardDidShowNotification,
                             UIKeyboardWillHideNotification,UIKeyboardDidHideNotification,
                             UIKeyboardDidChangeFrameNotification])
        [nc addObserver:focusOwner selector:@selector(keyboard:) name:name object:nil];
    focusPoll();
}
