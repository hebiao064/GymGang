// 由 speed.py 注入模拟器里的 App，App 的代码一行不改：自己发触摸，记下主线程每次忙了多久、画面什么时候变、页面什么时候出现完。
// 用了系统没公开的接口，只在模拟器里用，不会编进 App。
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <mach/mach_time.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <pthread.h>
#import <os/lock.h>
#import <math.h>
#import <sys/sysctl.h>
#import <sys/time.h>
#import <mach/mach.h>

typedef struct __IOHIDEvent *IOHIDEventRef;
static IOHIDEventRef (*DigitizerEvent)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, double, double, double, double, double, boolean_t, boolean_t, uint32_t);
static IOHIDEventRef (*FingerEvent)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, double, double, double, double, double, boolean_t, boolean_t, uint32_t);
static void (*AppendEvent)(IOHIDEventRef, IOHIDEventRef, uint32_t);
static void (*SetInt)(IOHIDEventRef, uint32_t, CFIndex);
static void (*SetSender)(IOHIDEventRef, uint64_t);
static void (*SetDigitizerInfo)(IOHIDEventRef, uint32_t, boolean_t, boolean_t, CFStringRef, CFTimeInterval, float);
@interface UIApplication (P) - (void)_enqueueHIDEvent:(IOHIDEventRef)e; @end
@interface UIWindow (P) - (uint32_t)_contextId; @end

// ---------- 事件缓冲 ----------
typedef struct { double t; double v; char kind[12]; char info[72]; } Rec;
static Rec *recs; static int nrec; static const int CAP = 400000;
static os_unfair_lock lk = OS_UNFAIR_LOCK_INIT;
static void rec(const char *kind, double t, double v, const char *info) {
    os_unfair_lock_lock(&lk);
    if (nrec < CAP) { Rec *r = &recs[nrec++]; r->t = t; r->v = isfinite(v) ? MIN(v, 1e9) : -1; strlcpy(r->kind, kind, 12); strlcpy(r->info, info ?: "", 72); }
    os_unfair_lock_unlock(&lk);
}
static double now(void) { return CACurrentMediaTime(); }
// 进程是什么时候被拉起来的，换成和别的事件一样的钟
static double born(void) { struct kinfo_proc p; size_t n = sizeof p; int m[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()}; if (sysctl(m, 4, &p, &n, NULL, 0)) return 0;
    struct timeval t; gettimeofday(&t, NULL); double wall = t.tv_sec + t.tv_usec / 1e6, start = p.kp_proc.p_starttime.tv_sec + p.kp_proc.p_starttime.tv_usec / 1e6; return CACurrentMediaTime() - (wall - start); }
static double loaded;
static double cpu(void) { static int (*f)(int, void *, size_t); static bool looked; if (!looked) { looked = true; f = dlsym(RTLD_DEFAULT, "thread_selfcounts"); }
    uint64_t v[2] = {0, 0}; if (f && f(1, v, sizeof v) == 0) return v[0] / 1e9; return -1; }  // 十亿条指令

// ---------- 图层改动 ----------
static _Atomic int dirtyMain, dirtyOther; static double firstDirty; static bool ignoring;
static inline void dirty(CALayer *l) {
    if (pthread_main_np()) { if (!dirtyMain) firstDirty = now(); dirtyMain++; }
    else { dirtyOther++; static _Atomic double last; double t = now(); if (t - last > 0.004) { last = t; rec("async", t, 1, ""); } }
}
#define HOOK0(NAME) static void (*o_##NAME)(id, SEL); static void h_##NAME(CALayer *s, SEL c) { dirty(s); o_##NAME(s, c); }
#define HOOK1(NAME, T) static void (*o_##NAME)(id, SEL, T); static void h_##NAME(CALayer *s, SEL c, T a) { dirty(s); o_##NAME(s, c, a); }
HOOK1(setContents, id) HOOK1(setPosition, CGPoint) HOOK1(setBounds, CGRect) HOOK1(setOpacity, float) HOOK1(setTransform, CATransform3D) HOOK1(setHidden, BOOL)
HOOK1(setBackgroundColor, CGColorRef) HOOK1(addSublayer, CALayer *) HOOK0(removeFromSuperlayer) HOOK0(setNeedsDisplay)
static void (*o_insertAt)(id, SEL, CALayer *, unsigned); static void h_insertAt(CALayer *s, SEL c, CALayer *l, unsigned i) { dirty(s); o_insertAt(s, c, l, i); }
static void (*o_addAnim)(id, SEL, CAAnimation *, NSString *);
static void h_addAnim(CALayer *s, SEL c, CAAnimation *a, NSString *k) {
    dirty(s);
    if (pthread_main_np()) { char b[72]; snprintf(b, 72, "%s", k.UTF8String ?: "-"); rec("anim", now(), a.duration, b); }
    o_addAnim(s, c, a, k);
}
static void swz(Class c, SEL s, IMP n, void *o) { Method m = class_getInstanceMethod(c, s); if (!m) { NSLog(@"probe 没有 %@", NSStringFromSelector(s)); return; } *(IMP *)o = method_setImplementation(m, n); }

// ---------- 页面出现 ----------
static void (*o_did)(id, SEL, BOOL); static void h_did(UIViewController *s, SEL c, BOOL a) { o_did(s, c, a); char b[72]; snprintf(b, 72, "%s", class_getName(s.class)); rec("appear", now(), 0, b); }
static void (*o_gone)(id, SEL, BOOL); static void h_gone(UIViewController *s, SEL c, BOOL a) { o_gone(s, c, a); char b[72]; snprintf(b, 72, "%s", class_getName(s.class)); rec("vanish", now(), 0, b); }
static void (*o_will)(id, SEL, BOOL); static void h_will(UIViewController *s, SEL c, BOOL a) { char b[72]; snprintf(b, 72, "%s", class_getName(s.class)); rec("will", now(), 0, b); o_will(s, c, a); }

// ---------- 触摸 ----------
static void (*o_send)(id, SEL, UIEvent *);
static void h_send(UIWindow *s, SEL c, UIEvent *e) {
    if (e.type == UIEventTypeTouches) for (UITouch *t in e.allTouches) if (t.phase == UITouchPhaseBegan || t.phase == UITouchPhaseEnded || t.phase == UITouchPhaseCancelled)
        rec(t.phase == UITouchPhaseBegan ? "down" : t.phase == UITouchPhaseEnded ? "up" : "cancel", t.timestamp, now(), class_getName(s.class));
    if (e.type == UIEventTypeTouches) for (UITouch *t in e.allTouches) if (t.phase == UITouchPhaseEnded) rec("cpu0", now(), cpu(), "");
    o_send(s, c, e);
}

// ---------- 主线程忙闲 ----------
static double woke; static CADisplayLink *link_;
@interface Ticker : NSObject @end
@implementation Ticker - (void)tick:(CADisplayLink *)l { rec("frame", l.timestamp, now(), ""); } @end
static void installLoop(void) {
    CFRunLoopObserverRef a = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopAfterWaiting | kCFRunLoopEntry, true, -10000000, ^(CFRunLoopObserverRef o, CFRunLoopActivity x) { if (!woke) woke = now(); });
    CFRunLoopObserverRef b = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting | kCFRunLoopExit, true, 10000000, ^(CFRunLoopObserverRef o, CFRunLoopActivity x) {
        double t = now(); int d = dirtyMain; dirtyMain = 0;
        if (d) { rec("commit", t, d, ""); rec("cpu", t, cpu(), ""); }
        if (woke && t - woke > 0.0015) rec("busy", woke, t - woke, "");
        woke = 0;
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), a, kCFRunLoopCommonModes); CFRunLoopAddObserver(CFRunLoopGetMain(), b, kCFRunLoopCommonModes);
}

// ---------- 发触摸 ----------
static double tb(void) { static double k; if (!k) { mach_timebase_info_data_t i; mach_timebase_info(&i); k = 1e-9 * i.numer / i.denom; } return k; }
static UIWindow *windowAt(CGPoint p) {
    NSMutableArray *all = [NSMutableArray array];
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) if ([s isKindOfClass:UIWindowScene.class]) [all addObjectsFromArray:((UIWindowScene *)s).windows];
    [all sortUsingComparator:^(UIWindow *a, UIWindow *b) { return a.windowLevel > b.windowLevel ? NSOrderedAscending : a.windowLevel < b.windowLevel ? NSOrderedDescending : NSOrderedSame; }];
    for (UIWindow *w in all) if (!w.hidden && w.alpha > 0.01 && w.userInteractionEnabled && [w hitTest:p withEvent:nil]) return w;
    return all.firstObject;
}
static double downAt; static uint32_t ctx;
static void sendTouch(int phase, CGPoint p) { // 0 按下 1 移动 2 抬起。时间在调用的线程上定，主线程忙的话算进等待里
    uint64_t t = mach_absolute_time(); double secs = t * tb();
    dispatch_async(dispatch_get_main_queue(), ^{
        if (phase == 0) { downAt = secs; ctx = windowAt(p)._contextId; }
        uint32_t mask = phase == 1 ? 4 : 3; boolean_t on = phase != 2; // position=4, range=1, touch=2
        IOHIDEventRef hand = DigitizerEvent(NULL, t, 3, 0, 0, phase == 1 ? 4 : 2, 0, 0, 0, 0, 0, 0, 0, on, 0);
        SetInt(hand, 0xB0019, 1); SetSender(hand, 0x0ACEFADE00000002);
        IOHIDEventRef f = FingerEvent(NULL, t, 1, 2, mask, p.x, p.y, 0, 0, 0, on, on, 0);
        SetInt(f, 0xB0019, 1); AppendEvent(hand, f, 0);
        SetDigitizerInfo(hand, ctx, false, false, NULL, downAt, 0);
        [UIApplication.sharedApplication _enqueueHIDEvent:hand];
        CFRelease(f); CFRelease(hand);
    });
}
static void waitUntil(double t) { double d = t - now(); if (d > 0) usleep((useconds_t)(d * 1e6)); }

// ---------- 找元素（只在录坐标时用，量的时候不开） ----------
static void walk(NSObject *e, NSMutableArray *out, NSMutableSet *seen, int depth) {
    if (!e || depth > 60 || [seen containsObject:[NSValue valueWithNonretainedObject:e]]) return;
    [seen addObject:[NSValue valueWithNonretainedObject:e]];
    if ([e isKindOfClass:UIView.class]) { UIView *v = (UIView *)e; if (v.hidden || v.alpha < 0.01 || v.accessibilityElementsHidden) return; }
    if (e.isAccessibilityElement) {
        CGRect r = e.accessibilityFrame; if (!isfinite(r.origin.x + r.origin.y + r.size.width + r.size.height)) r = CGRectZero; NSString *ident = [e respondsToSelector:@selector(accessibilityIdentifier)] ? [(id)e accessibilityIdentifier] : nil;
        NSString *lab = [NSString stringWithFormat:@"%@", e.accessibilityLabel ?: @""];
        [out addObject:@{@"label": lab, @"id": [ident isKindOfClass:NSString.class] ? ident : @"", @"value": [e.accessibilityValue description] ?: @"", @"traits": @(e.accessibilityTraits), @"frame": @[@(r.origin.x), @(r.origin.y), @(r.size.width), @(r.size.height)]}];
        return;
    }
    NSArray *kids = e.accessibilityElements;
    if (kids.count) { for (id k in kids) walk(k, out, seen, depth + 1); if (![e isKindOfClass:UIView.class]) return; }
    else { NSInteger n = [e accessibilityElementCount]; if (n > 0 && n < 5000) for (NSInteger i = 0; i < n; i++) walk([e accessibilityElementAtIndex:i], out, seen, depth + 1); }
    if ([e isKindOfClass:UIView.class]) for (UIView *s in ((UIView *)e).subviews) walk(s, out, seen, depth + 1);
}
static BOOL inTransit(UIViewController *c, int d) { if (!c || d > 12) return NO;
    if (c.isBeingPresented || c.isBeingDismissed || c.transitionCoordinator) return YES;
    if (inTransit(c.presentedViewController.presentingViewController == c ? c.presentedViewController : nil, d + 1)) return YES;
    for (UIViewController *k in c.childViewControllers) if (inTransit(k, d + 1)) return YES; return NO; }
static UIView *firstResponder(UIView *v) { if (v.isFirstResponder) return v; for (UIView *s in v.subviews) { UIView *r = firstResponder(s); if (r) return r; } return nil; }

static NSString *handle(NSString *line) {
    NSArray<NSString *> *a = [line componentsSeparatedByString:@" "]; NSString *cmd = a[0];
    #define F(i) (a.count > i ? a[i].doubleValue : 0)
    if ([cmd isEqual:@"tap"]) { CGPoint p = CGPointMake(F(1), F(2)); double hold = a.count > 3 ? F(3) : 70, t = now(); sendTouch(0, p); waitUntil(t + hold / 1000); sendTouch(2, p); return @"ok"; }
    if ([cmd isEqual:@"drag"]) { // x1 y1 x2 y2 毫秒 [先按住多久] [停住多久再抬]
        CGPoint p = CGPointMake(F(1), F(2)), q = CGPointMake(F(3), F(4)); double ms = F(5), pre = F(6), post = F(7), t = now();
        sendTouch(0, p); t += pre / 1000; waitUntil(t + 0.008); int n = MAX(2, (int)(ms / 8.333));
        for (int i = 1; i <= n; i++) { double k = (double)i / n; waitUntil(t + ms / 1000 * k); sendTouch(1, CGPointMake(p.x + (q.x - p.x) * k, p.y + (q.y - p.y) * k)); }
        if (post) { double e = now() + post / 1000; while (now() < e) { usleep(8333); sendTouch(1, q); } }
        sendTouch(2, q); return @"ok"; }
    if ([cmd isEqual:@"settle"]) {
        __block BOOL moving = NO; // 安静毫秒 最多毫秒：没有新的页面、动画和大块的活就算停稳
        double t = now(), limit = t + F(2) / 1000; usleep(120000);
        while (now() < limit) {
            double last = 0; os_unfair_lock_lock(&lk);
            for (int i = nrec - 1; i >= 0 && i > nrec - 4000; i--) { Rec *r = &recs[i]; const char *k = r->kind;
                if (!strcmp(k, "appear") || !strcmp(k, "vanish") || !strcmp(k, "will") || !strcmp(k, "async") || !strcmp(k, "down") || !strcmp(k, "up") || (!strcmp(k, "busy") && r->v > 0.006) || (!strcmp(k, "anim"))) { last = MAX(last, r->t + (!strcmp(k, "anim") ? MIN(MAX(r->v, 0), 0.8) : 0)); if (r->t < now() - 1.2) break; } }
            os_unfair_lock_unlock(&lk);
            if (now() - last > F(1) / 1000) { dispatch_sync(dispatch_get_main_queue(), ^{ moving = NO; for (UIScene *s in UIApplication.sharedApplication.connectedScenes) if ([s isKindOfClass:UIWindowScene.class]) for (UIWindow *w in ((UIWindowScene *)s).windows) if (!w.hidden) moving = moving || inTransit(w.rootViewController, 0); }); if (!moving) break; usleep(30000); }
            usleep(15000); }
        return [NSString stringWithFormat:@"%.0f", (now() - t) * 1000]; }
    if ([cmd isEqual:@"reset"]) { os_unfair_lock_lock(&lk); nrec = 0; os_unfair_lock_unlock(&lk); return @"ok"; }
    if ([cmd isEqual:@"log"]) {
        NSMutableArray *out = [NSMutableArray array]; os_unfair_lock_lock(&lk); int n = nrec; Rec *copy = malloc(sizeof(Rec) * (n + 1)); memcpy(copy, recs, sizeof(Rec) * n); os_unfair_lock_unlock(&lk);
        for (int i = 0; i < n; i++) [out addObject:@[@(copy[i].t), @(copy[i].kind), @(copy[i].v), @(copy[i].info) ?: @""]]; free(copy);
        return [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:out options:0 error:nil] encoding:4]; }
    __block NSString *r = @"?";
    dispatch_sync(dispatch_get_main_queue(), ^{
        if ([cmd isEqual:@"ax"]) {
            void *h = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW); BOOL on = F(1) > 0;
            void (*s1)(BOOL) = dlsym(h, "_AXSSetAutomationEnabled"), (*s2)(BOOL) = dlsym(h, "_AXSApplicationAccessibilitySetEnabled");
            if (s1) s1(on); if (s2) s2(on); r = [NSString stringWithFormat:@"%d %d", s1 != 0, s2 != 0];
        } else if ([cmd isEqual:@"dump"]) {
            NSMutableArray *out = [NSMutableArray array]; NSMutableSet *seen = [NSMutableSet set];
            for (UIScene *s in UIApplication.sharedApplication.connectedScenes) if ([s isKindOfClass:UIWindowScene.class]) for (UIWindow *w in ((UIWindowScene *)s).windows) if (!w.hidden) walk(w, out, seen, 0);
            r = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:out options:0 error:nil] encoding:4];
        } else if ([cmd isEqual:@"text"]) {
            UIView *f = nil; for (UIScene *s in UIApplication.sharedApplication.connectedScenes) if ([s isKindOfClass:UIWindowScene.class]) for (UIWindow *w in ((UIWindowScene *)s).windows) f = f ?: firstResponder(w);
            NSString *t = [line substringFromIndex:5]; double x = now(); rec("down", x, x, "text"); rec("up", x, x, "text");
            if ([t isEqual:@"<"]) [(id<UIKeyInput>)f deleteBackward]; else [(id<UIKeyInput>)f insertText:t]; r = f ? NSStringFromClass(f.class) : @"没有输入框";
        } else if ([cmd isEqual:@"mem"]) { task_vm_info_data_t v; mach_msg_type_number_t n = TASK_VM_INFO_COUNT; task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&v, &n); r = [NSString stringWithFormat:@"%.1f", v.phys_footprint / 1048576.0];
        } else if ([cmd isEqual:@"info"]) { r = [NSString stringWithFormat:@"pid=%d born=%f loaded=%f now=%f state=%ld screen=%@", getpid(), born(), loaded, now(), (long)UIApplication.sharedApplication.applicationState, NSStringFromCGRect(UIScreen.mainScreen.bounds)]; }
    });
    return r;
}
static void *serve(void *_) {
    int port = getenv("PROBE_PORT") ? atoi(getenv("PROBE_PORT")) : 7788, s = socket(AF_INET, SOCK_STREAM, 0), on = 1; setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &on, 4);
    struct sockaddr_in ad = {.sin_family = AF_INET, .sin_port = htons(port), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    int tries = 0; while (bind(s, (struct sockaddr *)&ad, sizeof ad)) { if (++tries > 100) { NSLog(@"probe 端口占用"); return NULL; } usleep(100000); } listen(s, 4);
    for (;;) { int c = accept(s, NULL, NULL); if (c < 0) continue; FILE *f = fdopen(c, "r"), *w = fdopen(dup(c), "w"); char *line = NULL; size_t cap = 0; ssize_t n;
        while ((n = getline(&line, &cap, f)) > 0) { @autoreleasepool { if (line[n - 1] == '\n') line[n - 1] = 0; NSData *d = [[handle(@(line)) stringByAppendingString:@"\n"] dataUsingEncoding:4]; fwrite(d.bytes, 1, d.length, w); fflush(w); } }
        free(line); fclose(f); fclose(w); }
}
static void h_auth(id self, SEL c, NSUInteger o, void (^done)(BOOL, NSError *)) { if (done) dispatch_async(dispatch_get_global_queue(0, 0), ^{ done(NO, nil); }); }
__attribute__((constructor)) static void start(void) {
    if (![NSBundle.mainBundle.bundleIdentifier hasPrefix:@"com.hebiao.gymgang"] || [NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) return;
    loaded = now(); recs = malloc(sizeof(Rec) * CAP); 
    void *io = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW), *bb = dlopen("/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices", RTLD_NOW);
    DigitizerEvent = dlsym(io, "IOHIDEventCreateDigitizerEvent"); FingerEvent = dlsym(io, "IOHIDEventCreateDigitizerFingerEvent"); AppendEvent = dlsym(io, "IOHIDEventAppendEvent");
    SetInt = dlsym(io, "IOHIDEventSetIntegerValue"); SetSender = dlsym(io, "IOHIDEventSetSenderID"); SetDigitizerInfo = dlsym(bb, "BKSHIDEventSetDigitizerInfo");
    Class L = CALayer.class;
    #define S(NAME, SEL_) swz(L, @selector(SEL_), (IMP)h_##NAME, &o_##NAME)
    S(setContents, setContents:); S(setPosition, setPosition:); S(setBounds, setBounds:); S(setOpacity, setOpacity:); S(setTransform, setTransform:); S(setHidden, setHidden:);
    S(setBackgroundColor, setBackgroundColor:); S(addSublayer, addSublayer:); S(removeFromSuperlayer, removeFromSuperlayer); S(setNeedsDisplay, setNeedsDisplay); S(insertAt, insertSublayer:atIndex:); S(addAnim, addAnimation:forKey:);
    swz(UIViewController.class, @selector(viewDidAppear:), (IMP)h_did, &o_did); swz(UIViewController.class, @selector(viewDidDisappear:), (IMP)h_gone, &o_gone); swz(UIViewController.class, @selector(viewWillAppear:), (IMP)h_will, &o_will);
    dlopen("/System/Library/Frameworks/UserNotifications.framework/UserNotifications", RTLD_NOW); static IMP o_auth; swz(NSClassFromString(@"UNUserNotificationCenter"), sel_registerName("requestAuthorizationWithOptions:completionHandler:"), (IMP)h_auth, &o_auth);
    swz(UIWindow.class, @selector(sendEvent:), (IMP)h_send, &o_send);
    NSDictionary *marks = @{UIApplicationWillEnterForegroundNotification: @"fore", UIApplicationDidBecomeActiveNotification: @"active", UIApplicationDidEnterBackgroundNotification: @"back"};
    for (NSString *n in marks) { NSString *k = marks[n]; [NSNotificationCenter.defaultCenter addObserverForName:n object:nil queue:nil usingBlock:^(NSNotification *x) { rec(k.UTF8String, now(), 0, ""); }]; }
    dispatch_async(dispatch_get_main_queue(), ^{
        installLoop(); static Ticker *k; k = [Ticker new]; link_ = [CADisplayLink displayLinkWithTarget:k selector:@selector(tick:)]; [link_ addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        pthread_t t; pthread_create(&t, NULL, serve, NULL);
    });
}
