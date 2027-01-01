// Included only in the opt-in iOS 16 ChatGPT focus experiment. Observe when
// the composer receives focus and when UIKit presents the keyboard. Never
// change responders, cancel a touch, invoke a target, or read editor content.
#include "FocusClock.h"

__attribute__((visibility("hidden")))
@interface EncoreComposerTiming : NSObject <UIGestureRecognizerDelegate>
@property(nonatomic, strong) UITapGestureRecognizer *probe;
@property(nonatomic, weak) UIView *field;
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

@implementation EncoreComposerTiming
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    // Never recognize anything. Observe initial contact only before the
    // software keyboard appears, never key presses or successive typing.
    if (self != focusOwner || !live || self.shown || touch.type != UITouchTypeDirect ||
        touch.phase != UITouchPhaseBegan || !touch.window.isKeyWindow ||
        touch.window != g.view || touch.window.windowLevel != UIWindowLevelNormal) return NO;
    UIWindow *w = touch.window;
    CGPoint p = [touch locationInView:w];
    if (p.y < CGRectGetHeight(w.bounds)*0.38) return NO;
    for (UIView *v=touch.view; v; v=v.superview) {
        if ([v isKindOfClass:UITextView.class] || [v isKindOfClass:UITextField.class]) {
            if (focusCandidate(v,w)) {
                focusTrack(v);
                focusRecord(kContact,0);
            }
            return NO;
        }
        if ([v isKindOfClass:UIControl.class]) return NO;
    }
    unsigned budget = 250;
    UIView *v=focusBelow(w,w,p,&budget,0);
    if (v) {
        focusTrack(v);
        focusRecord(kCovered,0);
    }
    return NO;
}
- (void)edit:(NSNotification *)n {
    if (!NSThread.isMainThread || self != focusOwner || !live) return;
    UIView *v=n.object;
    if ([n.name isEqualToString:UITextViewTextDidEndEditingNotification] ||
        [n.name isEqualToString:UITextFieldTextDidEndEditingNotification]) {
        if (v && v == self.field) focusRecord(kEnd,0);
    } else if (focusCandidate(v,focusWindow())) {
        focusTrack(v);
        focusRecord(kBegin,0);
    }
}
- (void)keyboard:(NSNotification *)n {
    if (!NSThread.isMainThread || self != focusOwner || !live) return;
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
    UITapGestureRecognizer *g=focusOwner.probe;
    g.delegate=nil;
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
    UITapGestureRecognizer *g=focusOwner.probe;
    UIWindow *w=focusWindow();
    if (g.view != w) {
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
    UITapGestureRecognizer *g=[[UITapGestureRecognizer alloc] initWithTarget:nil action:NULL];
    g.delegate=focusOwner;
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
