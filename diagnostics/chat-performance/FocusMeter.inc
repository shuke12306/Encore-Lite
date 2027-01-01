// Opt-in iOS 16 diagnostic. Only an explicitly tapped, stable empty composer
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
@property(nonatomic, weak) UIView *field, *otherEditor, *underTap;
@property(nonatomic) unsigned generation;
@property(nonatomic) BOOL seenField, announced, shown;
@end
static EncoreComposerTiming *focusOwner;
static FocusClock focusClock;
static NSString *focusPath;
static uint64_t focusExitDeadline;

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
    if (!focusOwner || !NSThread.isMainThread) return;
    if (!live && (!focusExitDeadline || (event!=kStop && micros()>focusExitDeadline))) return;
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

// This observer never recognizes a gesture or prevents other gestures.
// A tap comparison ends after the single short retry window.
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
    if (live && focusOwner) focusRecord(kMounted,[v isKindOfClass:UITextView.class]?1:0);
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

static UIView *containingHost(UIView *v) {
    for (;v;v=v.superview)
        if (strstr(object_getClassName(v),"HostingView")) return v;
    return nil;
}

// For the opt-in test only. A transparent backing editor may still accept
// first responder. Leave visibility, interaction, selection and text alone.
static unsigned retryBlock(UIView *v, UIView *hit, UIWindow *w, CGPoint point) {
    if (!v || v.window!=w || !w || w!=focusWindow() || !w.isKeyWindow ||
        UIApplication.sharedApplication.applicationState!=UIApplicationStateActive) return 1;
    if (!hit || hit.window!=w || !visiblePath(hit,w)) return 2;
    UIView *host=containingHost(hit);
    if (!host || ![v isDescendantOfView:host] || !visiblePath(host,w)) return 3;
    UIViewController *top=w.rootViewController;
    while (top.presentedViewController) top=top.presentedViewController;
    if (!top.viewIfLoaded || top.isBeingDismissed || top.isBeingPresented ||
        ![hit isDescendantOfView:top.viewIfLoaded] || ![v isDescendantOfView:top.viewIfLoaded]) return 4;
    if (!focusEditor(v) || !v.canBecomeFirstResponder || v.isFirstResponder ||
        ![v conformsToProtocol:@protocol(UIKeyInput)] || [(id<UIKeyInput>)v hasText]) return 5;
    CGRect r=[v convertRect:v.bounds toView:w];
    if (!CGRectContainsPoint(r,point) || !focusMatchesBox(CGRectGetWidth(r)/CGRectGetWidth(w.bounds),
        CGRectGetHeight(r),CGRectGetMidY(r)/CGRectGetHeight(w.bounds))) return 6;
    for (UIView *parent=v; parent && parent!=host; parent=parent.superview) {
        if ([parent isKindOfClass:UIScrollView.class]) {
            UIScrollView *s=(UIScrollView *)parent;
            if (s.dragging || s.decelerating) return 7;
        }
    }
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.openai.chat"] ||
        ![[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] isEqual:@"1.2026.342"])
        return 8;
    return 0;
}

// Record only categories, not view names, text or user identifiers.
static unsigned pathTraits(UIView *v, UIView *hit) {
    if (!v) return 0;
    unsigned result=[v isKindOfClass:UITextView.class] ? 1u:2u;
    if (v.hidden) result|=4;
    if (v.alpha<.05) result|=8;
    if (!v.userInteractionEnabled) result|=16;
    for (UIView *p=v.superview;p;p=p.superview) {
        if (p.hidden) result|=32;
        if (p.alpha<.05) result|=64;
        if (!p.userInteractionEnabled) result|=128;
    }
    UIView *host=containingHost(hit);
    if (host && [v isDescendantOfView:host]) result|=256;
    if (hit && [v isDescendantOfView:hit]) result|=512;
    if (strstr(object_getClassName(v),"MessageInput")) result|=1024;
    if (strstr(object_getClassName(v),"Codex")) result|=2048;
    return result;
}

// A SwiftUI label may be the only hit before SwiftUI builds a text view.
// Distinguish a late editor from a disabled, obscured or displaced one. Only
// aggregate presence bits leave the main queue, never a point or view name.
typedef struct {
    unsigned bits,budget,overlaps;
    __unsafe_unretained UIView *target;
} FocusSurvey;

static void surveyInputs(UIView *v, UIWindow *w, CGPoint p, FocusSurvey *s, unsigned depth) {
    if (!s->budget) return;
    if (depth>60) { s->budget=0; return; }
    s->budget--;
    if ([v isKindOfClass:UITextView.class] || [v isKindOfClass:UITextField.class]) {
        CGRect box=[v convertRect:v.bounds toView:w];
        if ([(id<UITextInputTraits>)v isSecureTextEntry]) {
            if (CGRectContainsPoint(box,p)) s->budget=0;
            return;
        }
        if (CGRectGetMidY(box)<.55*CGRectGetHeight(w.bounds)) return;
        s->bits |= 4;
        BOOL visible=visiblePath(v,w);
        BOOL marked=isMarked(v);
        BOOL covers=CGRectContainsPoint(box,p);
        if (marked) s->bits |= 2;
        if (visible) s->bits |= 8;
        if (covers) s->bits |= 16;
        if (focusEditor(v)) s->bits |= 32;
        if (v.isFirstResponder) s->bits |= 64;
        if (v.canBecomeFirstResponder) s->bits |= 128;
        if (covers) {
            ++s->overlaps;
            if (focusEditor(v) && v.canBecomeFirstResponder && !v.isFirstResponder) s->target=v;
        }
        return;
    }
    if ([v isKindOfClass:UITableView.class] || [v isKindOfClass:UICollectionView.class]) return;
    for (UIView *child in v.subviews.reverseObjectEnumerator) {
        surveyInputs(child,w,p,s,depth+1);
        if (!s->budget) break;
    }
}

static unsigned hitTraits(UIView *v) {
    unsigned b=0;
    for (;v;v=v.superview) {
        if ([v isKindOfClass:UIControl.class]) b|=512;
        if ([v isKindOfClass:UITableView.class] || [v isKindOfClass:UICollectionView.class]) b|=1024;
        if (strstr(object_getClassName(v),"HostingView")) b|=2048;
    }
    return b;
}
static unsigned survey(UIView *hit, UIWindow *w, CGPoint p, unsigned kind, UIView **found) {
    FocusSurvey s={.bits=hitTraits(hit),.budget=780};
    UIView *v=lastComposer;
    if (v && v.window==w) {
        s.bits|=1;
        if (CGRectContainsPoint([v convertRect:v.bounds toView:w],p)) s.bits|=256;
    }
    surveyInputs(w,w,p,&s,0);
    if (!s.budget) s.bits|=4096;
    if (found) *found=focusCoveredTarget(s.bits,s.overlaps) ? s.target:nil;
    focusRecord(kind,s.bits);
    return s.bits;
}

@interface EncoreTapTiming ()
@property(nonatomic, weak) UITouch *finger;
@property(nonatomic, weak) UIView *candidate;
@property(nonatomic, weak) UIView *hit;
@property(nonatomic) CGPoint down;
@property(nonatomic) uint64_t start;
@property(nonatomic) unsigned ticket;
@property(nonatomic) double travelSquared;
@end

@implementation EncoreTapTiming
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other { return NO; }
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other { return NO; }
- (void)reset {
    [super reset];
    self.finger=nil; self.candidate=nil; self.hit=nil; self.down=CGPointZero;
    self.start=0; self.travelSquared=0;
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
        if (p.y > .68*CGRectGetHeight(w.bounds) && p.y < CGRectGetHeight(w.bounds)-w.safeAreaInsets.bottom &&
            p.x > .06*CGRectGetWidth(w.bounds) && p.x < .94*CGRectGetWidth(w.bounds)) {
            focusRecord(kUnresolved,route);
            UIView *candidate=nil;
            survey(t.view,w,p,kSurveyDown,&candidate);
            self.candidate=candidate;
            owner.underTap=candidate;
            focusRecord(kPath,pathTraits(candidate,t.view));
            if (!(route & routeControl) && t.view) {
                self.start=micros(); self.ticket=owner.generation; self.finger=t;
                self.hit=t.view; self.down=p;
                return;
            }
        }
        self.state=UIGestureRecognizerStateFailed;
        return;
    }
    focusTrack(editor);
    focusRecord(route & routeDirect ? kContact:kCovered,route);
    // Direct editor taps keep UIKit's original behavior.
    self.state=UIGestureRecognizerStateFailed;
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
    if (t && [touches containsObject:t] && self.hit && self.start &&
        focusOwner && focusOwner.probe==self) {
        [self measure:t];
        uint64_t lifted=micros();
        if (t.tapCount==1 && focusShortTap(lifted-self.start,self.travelSquared))
            [self checkPlaceholder:lifted];
    }
    self.state=UIGestureRecognizerStateFailed;
}
- (void)checkPlaceholder:(uint64_t)lifted {
    // Hold only weak identities. Compare geometry on the main queue during
    // the short retry window, never store the contact point in a report.
    CGPoint point=self.down;
    __weak UIView *initial=self.candidate;
    __weak UIView *weakHit=self.hit;
    __weak UIWindow *weakWindow=self.hit.window;
    __weak EncoreComposerTiming *weakOwner=focusOwner;
    unsigned generation=self.ticket;
    __block BOOL stable=NO;
    focusRecord(kLift,0);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,100*NSEC_PER_MSEC), dispatch_get_main_queue(),^{
        EncoreComposerTiming *owner=weakOwner;
        UIWindow *w=weakWindow;
        if (!live || !owner || focusOwner!=owner || !w || w!=focusWindow() ||
            owner.generation!=generation) return;
        UIView *next=nil;
        survey(weakHit,w,point,kSurveySoon,&next);
        stable=next && next==initial;
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)focusWaitMs*NSEC_PER_MSEC),
                   dispatch_get_main_queue(),^{
        EncoreComposerTiming *owner=weakOwner;
        UIWindow *w=weakWindow;
        if (!live || !owner || owner!=focusOwner || !w || w!=focusWindow()) return;
        if (owner.generation!=generation) { focusRecord(kSkip,9); return; }
        UIView *v=nil;
        survey(weakHit,w,point,kSurveyLate,&v);
        BOOL busy=owner.announced || owner.shown || owner.otherEditor.isFirstResponder ||
            owner.field.isFirstResponder || v.isFirstResponder;
        BOOL same=stable && initial && initial==v;
        if (!focusCanRetry(same,owner.generation!=generation,busy,micros()-lifted)) {
            focusRecord(kSkip,!same ? 10 : busy ? 11 : 12); return;
        }
        unsigned block=retryBlock(v,weakHit,w,point);
        if (block) { focusRecord(kSkip,block); return; }
        focusTrack(v);
        owner.generation++;
        focusRecord(kRetry,0);
        BOOL accepted=[v becomeFirstResponder];
        if (focusOwner==owner) focusRecord(kResult,accepted?1:0);
    });
}
@end

@implementation EncoreComposerTiming
- (void)edit:(NSNotification *)n {
    if (!NSThread.isMainThread || self != focusOwner || (!live && !focusExitDeadline)) return;
    UIView *v=n.object;
    self.generation++;
    if ([n.name isEqualToString:UITextViewTextDidEndEditingNotification] ||
        [n.name isEqualToString:UITextFieldTextDidEndEditingNotification]) {
        if (v && v == self.otherEditor) self.otherEditor=nil;
        if (v && v == self.field) focusRecord(kEnd,0);
    } else if (focusCandidate(v,live ? focusWindow():v.window)) {
        self.otherEditor=v;
        focusTrack(v);
        focusRecord(kBegin,0);
        focusRecord(kConfirmed,self.underTap ? (self.underTap==v?1:2):0);
        focusRecord(kTarget,focusRoute(v,v,v.window));
    } else if (v) {
        self.otherEditor=v;
    }
}
- (void)keyboard:(NSNotification *)n {
    if (!NSThread.isMainThread || self != focusOwner || (!live && !focusExitDeadline)) return;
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
    focusExitDeadline=0;
    [NSNotificationCenter.defaultCenter removeObserver:focusOwner];
    EncoreTapTiming *g=focusOwner.probe;
    [g.view removeGestureRecognizer:g];
    focusOwner=nil;
    focusPath=nil;
}
// A pending UIKit transition may start while the scene resigns active.
// Detach the touch observer immediately. Keep only passive keyboard/edit
// notifications until reactivation or at most 1.2 s.
static void focusWindDown(unsigned cause) {
    if (!focusOwner || cause!=1) { focusStop(cause); return; }
    focusOwner.generation++;
    [focusOwner.probe.view removeGestureRecognizer:focusOwner.probe];
    UIView *v=lastComposer;
    unsigned bits=(v ? 1u:0) | (v.window ? 2u:0) | (v.isFirstResponder ? 4u:0) |
        (focusOwner.otherEditor.isFirstResponder ? 8u:0);
    focusRecord(kExit,bits);
    focusExitDeadline=micros()+1200000;
    __weak EncoreComposerTiming *leaving=focusOwner;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,1200*NSEC_PER_MSEC), dispatch_get_main_queue(),^{
        if (leaving && focusOwner==leaving && focusExitDeadline) focusStop(1);
    });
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
    focusExitDeadline=0;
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
