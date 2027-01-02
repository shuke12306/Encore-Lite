// iOS 16. A tap on the SwiftUI placeholder can leave its empty backing
// editor unfocused until the scene deactivates. Allow one delayed request.
// No dependency on a display link, a recording session or a timer while idle.
#import <UIKit/UIKit.h>
#if __has_include(<UIKit/UIGestureRecognizerSubclass.h>)
#import <UIKit/UIGestureRecognizerSubclass.h>
#endif
#import <objc/runtime.h>
#include <string.h>
#include <time.h>
#include "FocusClock.h"

#ifdef ENCORE_MEASURE_COMPOSER
__attribute__((visibility("hidden"))) void encoreCPFocus(unsigned event, unsigned value);
#else
#define encoreCPFocus(event,value) ((void)0)
#endif

static uint64_t nowUs(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW)/1000; }
static bool active(UIWindow *w) {
    return w && w.isKeyWindow && w.windowLevel==UIWindowLevelNormal && !w.hidden &&
        w.windowScene.activationState==UISceneActivationStateForegroundActive &&
        UIApplication.sharedApplication.applicationState==UIApplicationStateActive;
}
static bool moving(UIView *v) {
    if (![v isKindOfClass:UIScrollView.class]) return false;
    UIScrollView *s=(UIScrollView *)v;
    return s.dragging || s.decelerating;
}
static UIView *hostFor(UIView *hit, UIWindow *window) {
    if (!hit || hit.window!=window) return nil;
    UIView *host=nil;
    for (UIView *v=hit; v; v=v.superview) {
        if (v.hidden || v.alpha<.05 || !v.userInteractionEnabled || moving(v) ||
            [v isKindOfClass:UIControl.class] || [v isKindOfClass:UITextView.class] ||
            [v isKindOfClass:UITableView.class] || [v isKindOfClass:UICollectionView.class]) return nil;
        if (!host && strstr(object_getClassName(v),"HostingView")) host=v;
    }
    return host;
}
typedef struct {
    unsigned budget, overlaps;
    __unsafe_unretained UITextView *field;
} Search;

// Never ask for text, traverse transcript rows, or guess between editors.
static void search(UIView *v, UIWindow *w, CGPoint point, Search *s, unsigned depth) {
    if (!s->budget || depth>60) { s->budget=0; return; }
    --s->budget;
    if ([v isKindOfClass:UITextView.class] || [v isKindOfClass:UITextField.class]) {
        if (v.isFirstResponder) { s->budget=0; return; }
        CGRect r=[v convertRect:v.bounds toView:w];
        if (CGRectContainsPoint(r,point)) {
            ++s->overlaps;
            if ([v isKindOfClass:UITextView.class]) s->field=(UITextView *)v;
        }
        return;
    }
    if ([v isKindOfClass:UITableView.class] || [v isKindOfClass:UICollectionView.class]) return;
    for (UIView *child in v.subviews) {
        search(child,w,point,s,depth+1);
        if (!s->budget || s->overlaps>1) break;
    }
}
static UITextView *candidate(UIWindow *w, UIView *hit, CGPoint point) {
    if (!active(w)) return nil;
    UIView *host=hostFor(hit,w);
    if (!host) return nil;
    Search s={.budget=780};
    search(w,w,point,&s,0);
    UITextView *v=s.field;
    if (!s.budget || s.overlaps!=1 || !v || v.window!=w || ![v isDescendantOfView:host] ||
        v.isSecureTextEntry || !v.editable || !v.canBecomeFirstResponder || v.isFirstResponder ||
        v.hidden || v.alpha<.05 || !v.userInteractionEnabled || moving(v)) return nil;
    CGRect r=[v convertRect:v.bounds toView:w];
    if (!focusMatchesBox(CGRectGetWidth(r)/CGRectGetWidth(w.bounds),CGRectGetHeight(r),
                         CGRectGetMidY(r)/CGRectGetHeight(w.bounds))) return nil;
    UIViewController *top=w.rootViewController;
    while (top.presentedViewController) top=top.presentedViewController;
    if (!top.viewIfLoaded || top.isBeingDismissed || top.isBeingPresented ||
        ![hit isDescendantOfView:top.viewIfLoaded] || ![v isDescendantOfView:top.viewIfLoaded]) return nil;
    bool faded=false, passive=false;
    for (UIView *p=v.superview; p && p!=host; p=p.superview) {
        if (p.hidden || moving(p)) return nil;
        faded |= p.alpha<.05;
        passive |= !p.userInteractionEnabled;
    }
    return focusBackingEditor(strstr(object_getClassName(v),"MessageInput")!=NULL, v.hidden,
                              faded,passive,[hit isDescendantOfView:v],v.hasText) ? v:nil;
}

__attribute__((visibility("hidden")))
@interface EncoreComposerAssist : UIGestureRecognizer
@property(nonatomic,weak) UITouch *finger;
@property(nonatomic,weak) UIView *hit;
@property(nonatomic,weak) UITextView *editor;
@property(nonatomic) CGPoint point;
@property(nonatomic) uint64_t down;
@property(nonatomic) unsigned generation, ticket;
@property(nonatomic) BOOL keyboard;
- (void)attach;
@end

@implementation EncoreComposerAssist
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other { return NO; }
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other { return NO; }
- (void)attach {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (!active(w)) continue;
            if (w!=self.view) {
                ++_generation;
                [self.view removeGestureRecognizer:self];
                [w addGestureRecognizer:self];
            }
            return;
        }
    }
}
- (void)changed:(NSNotification *)note {
    if (!NSThread.isMainThread) return;
    ++_generation;
    NSString *n=note.name;
    if ([n isEqual:UIWindowDidResignKeyNotification] && note.object!=self.view) return;
    if ([n isEqual:UIApplicationWillResignActiveNotification] || [n isEqual:UIWindowDidResignKeyNotification]) {
        [self.view removeGestureRecognizer:self];
        _keyboard=NO;
    } else if ([n isEqual:UIApplicationDidBecomeActiveNotification] || [n isEqual:UIWindowDidBecomeKeyNotification]) {
        [self attach];
    } else if ([n isEqual:UIKeyboardWillShowNotification]) {
        _keyboard=YES;
        encoreCPFocus(kWillShow,0);
    } else if ([n isEqual:UIKeyboardDidShowNotification]) {
        _keyboard=YES;
        encoreCPFocus(kDidShow,0);
    } else if ([n isEqual:UIKeyboardDidHideNotification]) {
        _keyboard=NO;
        encoreCPFocus(kDidHide,0);
    } else if ([n isEqual:UITextViewTextDidBeginEditingNotification]) {
        encoreCPFocus(kBegin,0);
    }
}
- (void)reset {
    [super reset];
    _finger=nil; _editor=nil; _hit=nil; _point=CGPointZero; _down=0;
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    ++_generation;
    UITouch *t=touches.anyObject;
    UIWindow *w=t.window;
    if (!_keyboard && !_down && touches.count==1 && t.type==UITouchTypeDirect && w && w==self.view) {
        CGPoint p=[t locationInView:w];
        if (p.y>.68*w.bounds.size.height && p.y<w.bounds.size.height-w.safeAreaInsets.bottom &&
            p.x>.06*w.bounds.size.width && p.x<.94*w.bounds.size.width) {
            UITextView *v=candidate(w,t.view,p);
            if (v) {
                _finger=t; _editor=v; _hit=t.view; _point=p; _down=nowUs(); _ticket=_generation;
                encoreCPFocus(kSurveyDown,0);
                return;
            }
        }
    }
    self.state=UIGestureRecognizerStateFailed;
}
- (BOOL)stationary {
    if (!_finger || !_down) return NO;
    CGPoint p=[_finger locationInView:self.view];
    double dx=p.x-_point.x,dy=p.y-_point.y;
    return focusShortTap(nowUs()-_down,dx*dx+dy*dy);
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (![self stationary]) self.state=UIGestureRecognizerStateFailed;
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    ++_generation;
    self.state=UIGestureRecognizerStateFailed;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_editor && _finger && [touches containsObject:_finger] && _finger.tapCount==1 &&
        _ticket==_generation && [self stationary]) {
        unsigned ticket=_ticket;
        uint64_t lifted=nowUs();
        CGPoint p=_point;
        __weak UITextView *expected=_editor;
        __weak UIView *hit=_hit;
        __weak UIWindow *window=_hit.window;
        __block BOOL stable=NO;
        encoreCPFocus(kLift,0);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,100*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            if (ticket!=self.generation || self.keyboard || self.view!=window) return;
            UITextView *v=candidate(window,hit,p);
            stable=v && v==expected;
            encoreCPFocus(kSurveySoon,stable);
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,focusWaitMs*NSEC_PER_MSEC),dispatch_get_main_queue(),^{
            if (ticket!=self.generation || self.keyboard || !stable || self.view!=window) return;
            UITextView *v=candidate(window,hit,p);
            if (!focusCanRetry(v && v==expected,ticket!=self.generation,self.keyboard,nowUs()-lifted)) return;
            ++self.generation;
            encoreCPFocus(kRetry,0);
            BOOL accepted=[v becomeFirstResponder];
            encoreCPFocus(kResult,accepted);
            (void)accepted;
        });
    }
    self.state=UIGestureRecognizerStateFailed;
}
@end

__attribute__((constructor))
static void installComposerAssist(void) {
    dispatch_async(dispatch_get_main_queue(),^{
        NSBundle *bundle=NSBundle.mainBundle;
        if (![bundle.bundleIdentifier isEqual:@"com.openai.chat"] ||
            ![[bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] isEqual:@"1.2026.342"] ||
            NSProcessInfo.processInfo.operatingSystemVersion.majorVersion!=16) return;
        static EncoreComposerAssist *g;
        g=[[EncoreComposerAssist alloc] initWithTarget:nil action:NULL];
        g.allowedTouchTypes=@[@(UITouchTypeDirect)];
        g.cancelsTouchesInView=NO;
        g.delaysTouchesBegan=NO;
        g.delaysTouchesEnded=NO;
        for (NSString *name in @[UIApplicationDidBecomeActiveNotification,UIApplicationWillResignActiveNotification,
             UIWindowDidBecomeKeyNotification,UIWindowDidResignKeyNotification,
             UITextViewTextDidBeginEditingNotification,UITextFieldTextDidBeginEditingNotification,
             UITextViewTextDidEndEditingNotification,UITextFieldTextDidEndEditingNotification,
             UIKeyboardWillShowNotification,UIKeyboardDidShowNotification,UIKeyboardDidHideNotification])
            [NSNotificationCenter.defaultCenter addObserver:g selector:@selector(changed:) name:name object:nil];
        [g attach];
    });
}
