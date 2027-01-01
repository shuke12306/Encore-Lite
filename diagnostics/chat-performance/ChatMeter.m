// Opt-in build only. Measures callback intervals, not frames drawn by the GPU.
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <stdatomic.h>
#import <time.h>
#import "Stats.h"

static uint64_t micros(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW)/1000; }
static uint32_t sat(uint64_t n) { return n > UINT32_MAX ? UINT32_MAX : (uint32_t)n; }
static uint64_t cpu(clockid_t clock) {
    struct timespec t;
    if (clock_gettime(clock, &t)) return 0;
    return (uint64_t)t.tv_sec * 1000000 + t.tv_nsec / 1000;
}

static _Atomic(bool) collecting;
static _Atomic(uint32_t) totals[cp_count];
void encoreCPCount(uint32_t slot) {
    if (slot < cp_count && atomic_load_explicit(&collecting, memory_order_relaxed))
        atomic_fetch_add_explicit(&totals[slot], 1, memory_order_relaxed);
}
uint64_t encoreCPBegin(void) {
    return atomic_load_explicit(&collecting, memory_order_relaxed) ? micros() : 0;
}
void encoreCPEnd(uint32_t slot, uint64_t start) {
    if (!start || slot >= cp_count || !atomic_load_explicit(&collecting, memory_order_relaxed)) return;
    uint32_t elapsed = sat(micros() - start);
    atomic_fetch_add_explicit(&totals[slot], elapsed, memory_order_relaxed);
    if (slot == cp_layoutUs) {
        uint32_t prior = atomic_load_explicit(&totals[cp_layoutPeakUs], memory_order_relaxed);
        while (prior < elapsed && !atomic_compare_exchange_weak_explicit(&totals[cp_layoutPeakUs],
            &prior, elapsed, memory_order_relaxed, memory_order_relaxed)) {}
        if (elapsed > 16000) encoreCPCount(cp_layoutOver16);
    }
}

static dispatch_queue_t writer;
static NSString *path;
static uint32_t run;
static bool live;
static uint64_t origin, boundary, previous, mainCPU, processCPU, nextScan, nextSample;
static uint32_t heat, hottest, pressure, probeUs;
static Histogram stats;
static CADisplayLink *chatDisplayLink;
static __weak UIScrollView *list;
static Geometry old;

// Search only key windows on the main queue. Bound the work, skip a list's
// rows, and keep only a weak reference. No content, labels or IDs are read.
static void scan(UIView *v, unsigned depth, unsigned *budget, CGFloat *area, UIScrollView **best) {
    if (!*budget || depth > 26) return;
    --*budget;
    if (v.hidden || v.alpha < 0.01) return;
    if ([v isKindOfClass:UIScrollView.class]) {
        UIScrollView *s = (UIScrollView *)v;
        CGSize size = s.bounds.size;
        if (s.scrollEnabled && size.height >= 160 && size.width >= 160 && s.contentSize.height > size.height) {
            CGFloat score = size.width * size.height;
            if (s.dragging || s.decelerating) score *= 2;
            if (score > *area) { *area = score; *best = s; }
            return;
        }
    }
    for (UIView *child in v.subviews) {
        if (!*budget) break;
        scan(child, depth + 1, budget, area, best);
    }
}
static void motion(uint64_t now) {
    if (now < nextSample) return;
    nextSample = now + 85000;
    if (now >= nextScan) {
        unsigned budget = 360;
        CGFloat area = 0;
        UIScrollView *best = nil;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (scene.activationState != UISceneActivationStateForegroundActive ||
                ![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows)
                if (w.isKeyWindow) scan(w, 0, &budget, &area, &best);
        }
        if (!best || best != list) old.valid = false;
        list = best;
        nextScan = now + 1200000;
    }
    UIScrollView *s = list;
    if (!s.window || s.hidden) { old.valid = false; return; }
    sampleGeometry(&stats, &old, s.contentSize.height, s.contentOffset.y, s.bounds.size.height,
                   s.tracking || s.dragging, s.decelerating);
}

typedef struct {
    uint32_t seq, at, span, end, thermal, peakThermal, lowPower, warning;
    uint32_t mainUs, processUs, samplerUs;
    Histogram h;
} Row;

// Append batches on a utility queue. At most four files, one per foreground
// run. The first row is written immediately for a short preflight check.
static void save(Row r, NSString *file) {
    dispatch_async(writer, ^{
        @autoreleasepool {
            static NSMutableString *buf;
            static unsigned pending;
            static uint32_t last, initialized;
            bool first = last != r.seq;
            if (first) {
                last = r.seq;
                pending = 0;
                buf = [NSMutableString stringWithString:
                    @"run,atMs,spanMs,end,thermal,peakThermal,lowPower,memoryWarnings,mainUs,processUs,samplerUs,"
                     "ticks,gaps,maxGapUs,over33,over50,over100,periodMinUs,periodMaxUs,pings,maxQueueUs,queueOver50,"
                     "samples,dragging,coasting,moving,grow,shrink,growthHalfScreen,transitions"];
#define LABEL(name) [buf appendFormat:@",%s", #name];
                CP_METRICS(LABEL)
#undef LABEL
                [buf appendString:@"\n"];
            }
            Histogram h=r.h;
            uint32_t values[] = {r.seq, r.at, r.span, r.end, r.thermal, r.peakThermal, r.lowPower,
                r.warning, r.mainUs, r.processUs, r.samplerUs, h.ticks, h.gaps, h.maxGapUs, h.over33,
                h.over50, h.over100, h.periodMinUs, h.periodMaxUs, h.pings, h.maxQueueUs, h.queueOver50,
                h.samples, h.dragging, h.coasting, h.moving, h.grow, h.shrink, h.growthHalfScreen, h.transitions};
            for (unsigned i=0; i<sizeof(values)/sizeof(*values); i++)
                [buf appendFormat:(i ? @",%u" : @"%u"), values[i]];
            for (unsigned i=0; i<cp_count; i++) [buf appendFormat:@",%u", h.values[i]];
            [buf appendString:@"\n"];
            if (++pending < 8 && !r.end && !first) return;
            NSData *bytes = [buf dataUsingEncoding:NSUTF8StringEncoding];
            if (initialized != r.seq) {
                if (![bytes writeToFile:file options:NSDataWritingAtomic error:NULL]) return;
                initialized=r.seq;
            } else {
                FILE *f = fopen(file.fileSystemRepresentation,"ab");
                if (!f) return;
                fwrite(bytes.bytes,1,bytes.length,f);
                fclose(f);
            }
            [buf setString:@""];
            pending=0;
        }
    });
}

#ifdef ENCORE_CHAT_FOCUS
#include "FocusMeter.inc"
#endif

static void finishBin(uint64_t now, unsigned end) {
    if (!live) return;
    if (expired(now-origin)) end=2;
    if (heat >= NSProcessInfoThermalStateSerious) end=3;
    if (!end && now-boundary < cp_binMs*1000u) return;
    if (end) {
#ifdef ENCORE_CHAT_FOCUS
        focusWindDown(end);
#endif
        live=false;
        atomic_store_explicit(&collecting,false,memory_order_relaxed);
        [chatDisplayLink invalidate];
        chatDisplayLink=nil;
        list=nil;
    }
    for (unsigned i=0; i<cp_count; i++)
        stats.values[i] = atomic_exchange_explicit(&totals[i],0,memory_order_relaxed);
    uint64_t m=cpu(CLOCK_THREAD_CPUTIME_ID), p=cpu(CLOCK_PROCESS_CPUTIME_ID);
    Row row = {run, sat((boundary-origin)/1000), sat((now-origin)/1000-(boundary-origin)/1000),
               end, heat, hottest, NSProcessInfo.processInfo.lowPowerModeEnabled, pressure,
               m >= mainCPU && mainCPU ? sat(m-mainCPU) : 0,
               p >= processCPU && processCPU ? sat(p-processCPU) : 0, probeUs, stats};
    save(row,path);
    mainCPU=m;
    processCPU=p;
    stats=(Histogram){0};
    probeUs=pressure=0;
    hottest=heat;
    boundary=now;
}
static void sampleHeat(void) {
    heat=(uint32_t)NSProcessInfo.processInfo.thermalState;
    if (heat>hottest) hottest=heat;
}
// At most one outstanding ping. No timer that piles up when main stalls.
static void ping(uint32_t ticket) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,100*NSEC_PER_MSEC),writer,^{
        uint64_t sent=micros();
        dispatch_async(dispatch_get_main_queue(),^{
            if (!accepts(ticket,run,live)) return;
            uint64_t now=micros();
            pingStats(&stats,sat(now-sent));
            sampleHeat();
#ifdef ENCORE_CHAT_FOCUS
            if (heat < NSProcessInfoThermalStateSerious) focusPoll();
#endif
            if (heat < NSProcessInfoThermalStateSerious) motion(now);
            probeUs+=sat(micros()-now);
            finishBin(micros(),0);
            if (live) ping(ticket);
        });
    });
}
__attribute__((visibility("hidden")))
@interface EncoreChatMeterV3 : NSObject
@end
@implementation EncoreChatMeterV3
- (void)tick:(CADisplayLink *)l {
    if (!live || l != chatDisplayLink) return;
    uint64_t now=micros();
    double period=l.targetTimestamp-l.timestamp;
    tickStats(&stats,previous?sat(now-previous):0,period>0 && period<1?(uint32_t)(period*1000000+0.5):0);
    previous=now;
    finishBin(now,0);
}
@end

static void beginRun(void) {
    if (live || run>=cp_maxRuns || UIApplication.sharedApplication.applicationState!=UIApplicationStateActive) return;
#ifdef ENCORE_CHAT_FOCUS
    if (focusOwner) focusStop(1);
#endif
    ++run;
    path=[NSTemporaryDirectory() stringByAppendingPathComponent:
#ifdef ENCORE_CHAT_FOCUS
        [NSString stringWithFormat:@"encore-chat-focus-perf-%u.csv",run]];
#else
        [NSString stringWithFormat:@"encore-chat-v3-%u.csv",run]];
#endif
    stats=(Histogram){0};
    old=(Geometry){0};
    previous=nextScan=nextSample=0;
    pressure=probeUs=hottest=0;
    sampleHeat();
    mainCPU=cpu(CLOCK_THREAD_CPUTIME_ID);
    processCPU=cpu(CLOCK_PROCESS_CPUTIME_ID);
    origin=boundary=micros();
    for (unsigned i=0; i<cp_count; i++) atomic_store_explicit(&totals[i],0,memory_order_relaxed);
    live=true;
    if (heat>=NSProcessInfoThermalStateSerious) { finishBin(micros(),3); return; }
#ifdef ENCORE_CHAT_FOCUS
    focusStart();
#endif
    atomic_store_explicit(&collecting,true,memory_order_relaxed);
    chatDisplayLink=[CADisplayLink displayLinkWithTarget:[EncoreChatMeterV3 new] selector:@selector(tick:)];
    [chatDisplayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    ping(run);
}
__attribute__((constructor))
static void initChatMeter(void) {
    dispatch_async(dispatch_get_main_queue(),^{
        if (!permitted(NSBundle.mainBundle.bundleIdentifier.UTF8String)) return;
#ifdef ENCORE_CHAT_FOCUS
        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.openai.chat"]) return;
#endif
        writer=dispatch_queue_create("encore.chat.performance",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_UTILITY,0));
        NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
        [nc addObserverForName:NSProcessInfoThermalStateDidChangeNotification object:nil queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *n){ if (live) { sampleHeat(); finishBin(micros(),0); } }];
        [nc addObserverForName:UIApplicationDidReceiveMemoryWarningNotification object:nil queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *n){ if (live) pressure++; }];
        [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *n){ if (live) {sampleHeat(); finishBin(micros(),1);} }];
        [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *n){ beginRun(); }];
        beginRun();
    });
}
