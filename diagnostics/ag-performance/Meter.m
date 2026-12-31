// Compiled only by the opt-in diagnostic workflow. All lifecycle and frame
// state lives on main. Producers do one relaxed increment, never file I/O.
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <stdatomic.h>
#import <time.h>
#import "Measure.h"

static _Atomic(bool) collecting, deferred;
static _Atomic(uint32_t) counters[AG_count];
static inline uint64_t nowUs(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000; }
static uint32_t us32(uint64_t d) { return d > UINT32_MAX ? UINT32_MAX : (uint32_t)d; }

uint32_t encoreAGDeferred(void) {
    return atomic_load_explicit(&deferred, memory_order_relaxed);
}
void encoreAGMark(uint32_t index) {
    if (index < AG_count && atomic_load_explicit(&collecting, memory_order_relaxed))
        atomic_fetch_add_explicit(&counters[index], 1, memory_order_relaxed);
}
uint64_t encoreAGStart(void) {
    return atomic_load_explicit(&collecting, memory_order_relaxed) ? nowUs() : 0;
}
void encoreAGEnd(uint32_t index, uint64_t start) {
    if (start && index < AG_count && atomic_load_explicit(&collecting, memory_order_relaxed))
        atomic_fetch_add_explicit(&counters[index], us32(nowUs() - start), memory_order_relaxed);
}

// One bounded CSV for this run. Only relative time, counts and durations.
// A serial utility queue snapshots it every two seconds and on resignation.
static dispatch_queue_t writer;
static void save(AGSample s, uint32_t run, uint32_t atMs, uint32_t spanMs, bool end) {
    dispatch_async(writer, ^{
        static NSMutableString *text;
        static uint32_t pending;
        if (!text) {
            text = [NSMutableString stringWithString:@"run,trial,atMs,spanMs,ticks,gapMaxUs,over33,over50,over100,periodMinUs,periodMaxUs,pings,queueMaxUs,queueOver50"];
#define AG_LABEL(name) [text appendFormat:@",%s", #name];
            AG_METRICS(AG_LABEL)
#undef AG_LABEL
            [text appendString:@"\n"];
        }
        [text appendFormat:@"%u,%u,%u,%u,%u,%u,%u,%u,%u,%u,%u,%u,%u,%u",
            run, (uint32_t)agTrial(run), atMs, spanMs, s.ticks, s.gapMaxUs, s.over33, s.over50, s.over100,
            s.periodMinUs, s.periodMaxUs, s.pings, s.queueMaxUs, s.queueOver50];
        for (unsigned i = 0; i < AG_count; i++) [text appendFormat:@",%u", s.values[i]];
        [text appendString:@"\n"];
        if (++pending < 8 && !end) return;
        pending = 0;
        NSString *leaf = @"encore-ag-perf-v1.csv";
        NSData *bytes = [text dataUsingEncoding:NSUTF8StringEncoding];
        if (![bytes writeToFile:[@"/private/var/tmp" stringByAppendingPathComponent:leaf]
                        options:NSDataWritingAtomic error:nil]) {
            [bytes writeToFile:[NSTemporaryDirectory() stringByAppendingPathComponent:leaf]
                       options:NSDataWritingAtomic error:nil];
        }
    });
}

static uint32_t session;
static uint64_t began, boundary, prior;
static bool active;
static CADisplayLink *display;
static AGSample current;

static void cut(uint64_t now, bool end) {
    if (!active || !agCut(now - began, now - boundary, end)) return;
    end = end || now - began >= AG_sessionMs * 1000u;
    if (end) {
        active = false;
        atomic_store_explicit(&deferred, false, memory_order_relaxed);
        atomic_store_explicit(&collecting, false, memory_order_relaxed);
        [display invalidate];
        display = nil;
    }
    for (unsigned i = 0; i < AG_count; i++)
        current.values[i] = atomic_exchange_explicit(&counters[i], 0, memory_order_relaxed);
    save(current, session, us32((boundary - began) / 1000), us32((now - boundary) / 1000), end);
    current = (AGSample){0};
    boundary = now;
}

// The worker sends the next ping only after main has returned the previous
// one. A busy app cannot accumulate a backlog of diagnostic work.
static void ping(uint32_t ticket) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC), writer, ^{
        uint64_t sent = nowUs();
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!agLive(session, ticket, active)) return;
            uint64_t now = nowUs();
            agPing(&current, us32(now - sent));
            cut(now, false);
            if (active) ping(ticket);
        });
    });
}

__attribute__((visibility("hidden")))
@interface EncoreAGFrameMeterV1 : NSObject
@end
@implementation EncoreAGFrameMeterV1
- (void)tick:(CADisplayLink *)link {
    if (!active || link != display) return;
    uint64_t now = nowUs();
    double period = link.targetTimestamp - link.timestamp;
    agFrame(&current, prior ? us32(now - prior) : 0,
            period > 0 && period < 1 ? (uint32_t)(period * 1000000 + 0.5) : 0);
    prior = now;
    cut(now, false);
}
@end

static void start(void) {
    if (active || session >= AG_limit || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    ++session;
    active = true;
    atomic_store_explicit(&deferred, agTrial(session), memory_order_relaxed);
    prior = 0;
    began = boundary = nowUs();
    current = (AGSample){0};
    for (unsigned i = 0; i < AG_count; i++) atomic_store_explicit(&counters[i], 0, memory_order_relaxed);
    atomic_store_explicit(&collecting, true, memory_order_relaxed);
    display = [CADisplayLink displayLinkWithTarget:[EncoreAGFrameMeterV1 new] selector:@selector(tick:)];
    [display addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    ping(session);
}

__attribute__((constructor))
static void setupAGMeter(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!agAllowed(NSBundle.mainBundle.bundleIdentifier.UTF8String)) return;
        writer = dispatch_queue_create("encore.ag.performance",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil
                    usingBlock:^(NSNotification *note) { start(); }];
        [nc addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil
                    usingBlock:^(NSNotification *note) { cut(nowUs(), true); }];
        start();
    });
}
