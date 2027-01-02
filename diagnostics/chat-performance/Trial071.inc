// Included only in the measured builds. Keep the navigation sample outside
// the per-frame path. Do not read titles, labels, identifiers or search text.
#include "FocusClock.h"
static void measureNav(UIViewController *c, UIWindow *w, unsigned depth, unsigned *left) {
    if (!c || !*left || depth>12 || c.viewIfLoaded.window!=w || c.viewIfLoaded.hidden) return;
    --*left;
    if ([c isKindOfClass:UINavigationController.class]) {
        UINavigationController *n=(UINavigationController *)c;
        UINavigationBar *bar=n.navigationBar;
        if (bar.window==w && !n.navigationBarHidden && !bar.hidden && bar.alpha>.05) {
            encoreCPCount(cp_navSamples);
            if (n.viewControllers.count>1) encoreCPCount(cp_navPushed);
            if (bar.backItem && !bar.topItem.hidesBackButton) encoreCPCount(cp_navBackItem);
            if (bar.topItem.searchController) encoreCPCount(cp_navSearch);
            if (bar.topItem!=n.topViewController.navigationItem) encoreCPCount(cp_navMismatch);
            if (n.transitionCoordinator) encoreCPCount(cp_navTransition);
        }
    }
    for (UIViewController *child in c.childViewControllers) {
        if (!*left) break;
        measureNav(child,w,depth+1,left);
    }
    measureNav(c.presentedViewController,w,depth+1,left);
}

// The recorder may expire while the assist continues normally.
__attribute__((visibility("hidden")))
void encoreCPFocus(unsigned event, unsigned value) {
    static FocusClock clock;
    static unsigned last;
    if (!live || !NSThread.isMainThread || !run) return;
    uint32_t at=sat((micros()-origin)/1000);
    if (at>=focusLifetimeMs) return;
    if (last!=run) {
        last=run;
        clock=(FocusClock){0};
        focusAppend(&clock,0,kStart,0,0);
    }
    if (!focusAppend(&clock,at,event,0,value)) return;
    unsigned seq=run;
    FocusRow row=clock.rows[clock.count-1];
    dispatch_async(writer,^{
        @autoreleasepool {
            static unsigned previousRun;
            static NSMutableString *buffer;
            if (previousRun!=seq) {
                previousRun=seq;
                buffer=[NSMutableString stringWithFormat:@"run,atMs,event,flags,value\n%u,0,1,0,0\n",seq];
            }
            [buffer appendFormat:@"%u,%u,%u,%u,%u\n",seq,row.at,row.kind,row.flags,row.value];
            NSString *file=[NSTemporaryDirectory() stringByAppendingPathComponent:
                [NSString stringWithFormat:@"encore-071-focus-%u.csv",seq]];
            [buffer writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        }
    });
}
