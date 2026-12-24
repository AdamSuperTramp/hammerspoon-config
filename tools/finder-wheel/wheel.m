// Single HID tap, either Finder-only or shared by the Air mouse module.
#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <libproc.h>
#import <mach/mach_time.h>
#import <LuaSkin/LuaSkin.h>

#define TYPE "finder.wheel"
typedef struct {
    CFMachPortRef port;
    int callback;
    CGEventFlags modifier;
    int speed, lastDirection, recentCount, recentIndex;
    bool reverse, precise, horizontal, zoom, finder, mini;
    uint64_t lastTick;
    double recentMs[3];
    CGEventRef gesture;
    CFRunLoopTimerRef end;
    pid_t target;
} Wheel;

static bool finderStep(Wheel *w, CGEventRef e, int step) {
    CGPoint pt = CGEventGetLocation(e);
    LuaSkin *skin = [LuaSkin sharedWithState:NULL];
    lua_State *L = skin.L;
    int top = lua_gettop(L);
    lua_rawgeti(L, LUA_REGISTRYINDEX, w->callback);
    lua_pushinteger(L, step);
    lua_pushnumber(L, pt.x);
    lua_pushnumber(L, pt.y);
    int result = lua_pcall(L, 3, 1, 0);
    bool handled = result == LUA_OK && lua_toboolean(L, -1);
    if (result != LUA_OK) NSLog(@"Finder wheel: %s", lua_tostring(L, -1));
    lua_settop(L, top);
    return handled;
}

// AppKit magnify uses a gesture envelope with begin/change/end phases.
// These Quartz fields are undocumented. Keep them isolated from normal scrolling.
static bool chromium(void) {
    NSString *bundle = NSWorkspace.sharedWorkspace.frontmostApplication.bundleIdentifier.lowercaseString;
    for (NSString *prefix in @[@"com.google.chrome", @"org.chromium.chromium", @"com.microsoft.edgemac",
                               @"com.brave.browser", @"company.thebrowser.browser", @"com.vivaldi.vivaldi"]) {
        if ([bundle hasPrefix:prefix]) return true;
    }
    return false;
}

static void postZoom(CGEventRef e, int phase, double amount) {
    CGEventSetIntegerValueField(e, (CGEventField)132, phase);
    CGEventSetDoubleValueField(e, (CGEventField)113, amount);
    CGEventPost(kCGHIDEventTap,e);
}
static void finishZoom(Wheel *w) {
    if (!w->gesture) return;
    postZoom(w->gesture,4,0);
    CFRelease(w->gesture);
    w->gesture=NULL;
    CFRunLoopTimerInvalidate(w->end);
    CFRelease(w->end);
    w->end=NULL;
}
static void endZoom(CFRunLoopTimerRef timer, void *context) {
    finishZoom(context);
}
static bool magnify(Wheel *w, CGPoint location, int step) {
    pid_t pid=NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    if (w->gesture && w->target!=pid) finishZoom(w);
    bool first = !w->gesture;
    if (first) {
        w->gesture = CGEventCreate(NULL);
        if (!w->gesture) return false;
        w->target=pid;
        CGEventSetType(w->gesture,(CGEventType)29);
        CGEventSetLocation(w->gesture,location);
        CGEventSetFlags(w->gesture,0);
        CGEventSetIntegerValueField(w->gesture,(CGEventField)110,8);
        CFRunLoopTimerContext ctx={.info=w};
        w->end=CFRunLoopTimerCreate(NULL,CFAbsoluteTimeGetCurrent()+0.16,0,0,0,endZoom,&ctx);
        CFRunLoopAddTimer(CFRunLoopGetMain(),w->end,kCFRunLoopCommonModes);
        postZoom(w->gesture,1,0);
    } else {
        CGEventSetLocation(w->gesture,location);
        CFRunLoopTimerSetNextFireDate(w->end,CFAbsoluteTimeGetCurrent()+0.16);
    }
    // Cross Chromium's initial pinch threshold only once per burst.
    double factor = first && chromium() ? 1.52 : 1.04;
    postZoom(w->gesture,2,step>0 ? factor-1 : 1/factor-1);
    return true;
}

static CGEventRef setLines(CGEventRef e, int lines, bool horizontal) {
    CGEventSetIntegerValueField(e,kCGScrollWheelEventDeltaAxis1,horizontal?0:lines);
    CGEventSetIntegerValueField(e,kCGScrollWheelEventDeltaAxis2,horizontal?lines:0);
    CGEventSetDoubleValueField(e,kCGScrollWheelEventFixedPtDeltaAxis1,horizontal?0:lines);
    CGEventSetDoubleValueField(e,kCGScrollWheelEventFixedPtDeltaAxis2,horizontal?lines:0);
    CGEventSetIntegerValueField(e,kCGScrollWheelEventPointDeltaAxis1,horizontal?0:lines*10);
    CGEventSetIntegerValueField(e,kCGScrollWheelEventPointDeltaAxis2,horizontal?lines*10:0);
    return e;
}

static bool uuSender(pid_t pid) {
    char name[64];
    return pid > 0 && proc_name(pid,name,sizeof(name)) > 0 && !strcmp(name,"UURemoteServer");
}

// The sender has already applied mouse reversal and acceleration.
// Paired traces: one line arrives as 120 points, up to eight lines.
// Leave pixel scrolling untouched except for UU's missing direction bit.
static CGEventRef uuScroll(CGEventRef e, int64_t dy, int64_t dx) {
    int64_t axis = dy ? dy : dx;
    if (!(dx && dy) && axis && axis % 120 == 0 && axis >= -960 && axis <= 960) {
        CGEventSetIntegerValueField(e,kCGScrollWheelEventIsContinuous,0);
        return setLines(e,(int)(axis/120),dx!=0);
    }
    CGEventSetIntegerValueField(e,(CGEventField)137,1);
    return e;
}

static double ticksToMs(uint64_t ticks) {
    static mach_timebase_info_data_t tb;
    if (tb.denom == 0) mach_timebase_info(&tb);
    return ((double)ticks * tb.numer) / ((double)tb.denom * 1e6);
}

static double mmfBezierCurve(double xMin, double yMin, double xMax, double yMax, double curvature, double x) {
    if (x <= xMin) return yMin;
    if (x >= xMax) return yMax;
    // Match Mac Mouse Fix 3.0.8 BezierCappedAccelerationCurve (De Casteljau).
    double degree = curvature + 1.0;
    double bx[8], by[8];
    int n = 0;
    for (int i = 0; i < 8; i++) {
        bool isLast = (double)i >= degree;
        double px = xMin + (xMax - xMin) * ((double)i / degree);
        if (px > xMax) px = xMax;
        bx[n] = px;
        by[n] = i == 0 ? yMin : yMax;
        n++;
        if (isLast) break;
    }
    double lo = 0.0, hi = 1.0;
    double tx[8], ty[8];
    for (int iter = 0; iter < 20; iter++) {
        double t = 0.5 * (lo + hi);
        for (int i = 0; i < n; i++) tx[i] = bx[i];
        for (int k = n - 1; k > 0; k--)
            for (int i = 0; i < k; i++) tx[i] = tx[i] * (1.0 - t) + tx[i + 1] * t;
        if (tx[0] < x) lo = t;
        else hi = t;
    }
    double t = 0.5 * (lo + hi);
    for (int i = 0; i < n; i++) ty[i] = by[i];
    for (int k = n - 1; k > 0; k--)
        for (int i = 0; i < k; i++) ty[i] = ty[i] * (1.0 - t) + ty[i + 1] * t;
    return ty[0];
}

static int mmfLinesForMs(int speed, bool precise, double avgMs, bool consecutive) {
    // Mac Mouse Fix 3.0.8 ScrollConfig.swift (smooth = off):
    //   low:    min=20 (or 10 if precise), max=40, curvature=4.25
    //   medium: min=30 (or 10 if precise), max=60, curvature=3.00
    //   high:   min=40 (or 10 if precise), max=80, curvature=2.25
    static const double minTable[3] = {20.0, 30.0, 40.0};
    static const double maxTable[3] = {40.0, 60.0, 80.0};
    static const double curvTable[3] = {4.25, 3.00, 2.25};
    int idx = speed >= 1 && speed <= 3 ? speed - 1 : 2;
    double yMin = precise ? 10.0 : minTable[idx];
    double yMax = maxTable[idx];
    double px = yMin;
    if (consecutive) {
        double clampedMs = fmax(15.0, avgMs);
        double xMin = 1000.0 / 160.0;
        double xMax = 1000.0 / 15.0;
        px = mmfBezierCurve(xMin, yMin, xMax, yMax, curvTable[idx], 1000.0 / clampedMs);
    }
    int lines = (int)llround(px / 10.0);
    return lines < 1 ? 1 : lines;
}

static CGEventRef wheelEvent(CGEventTapProxy proxy, CGEventType type, CGEventRef e, void *ctx) {
    Wheel *w = ctx;
    if (type == kCGEventTapDisabledByTimeout) {
        if (w->port) CGEventTapEnable(w->port, true);
        return e;
    }
    if (type != kCGEventScrollWheel) return e;
    int64_t phase = CGEventGetIntegerValueField(e,kCGScrollWheelEventScrollPhase);
    int64_t momentum = CGEventGetIntegerValueField(e,kCGScrollWheelEventMomentumPhase);
    if (phase || momentum) return e;
    const CGEventFlags mask = kCGEventFlagMaskControl | kCGEventFlagMaskAlternate |
        kCGEventFlagMaskCommand | kCGEventFlagMaskShift | kCGEventFlagMaskSecondaryFn;
    CGEventFlags flags = CGEventGetFlags(e) & mask;
    int64_t y = CGEventGetIntegerValueField(e,kCGScrollWheelEventDeltaAxis1);
    int64_t x = CGEventGetIntegerValueField(e,kCGScrollWheelEventDeltaAxis2);
    if (CGEventGetIntegerValueField(e,kCGScrollWheelEventIsContinuous)) {
        pid_t source = (pid_t)CGEventGetIntegerValueField(e,kCGEventSourceUnixProcessID);
        if (!w->speed || flags || !source || CGEventGetIntegerValueField(e,kCGEventSourceStateID)==1) return e;
        int64_t points = CGEventGetIntegerValueField(e,kCGScrollWheelEventPointDeltaAxis1);
        int64_t across = CGEventGetIntegerValueField(e,kCGScrollWheelEventPointDeltaAxis2);
        if (w->mini && uuSender(source)) return uuScroll(e,points,across);
        if (x || across || (points > -10 && points < 10)) return e;
        CGEventSetIntegerValueField(e,kCGScrollWheelEventIsContinuous,0);
        return setLines(e,points>0 ? 1 : -1,false);
    }
    if (y && !x && ((w->finder && flags==w->modifier) || (w->zoom && flags==kCGEventFlagMaskControl))) {
        int step = y>0 ? 1 : -1;
        if ([NSEvent eventWithCGEvent:e].directionInvertedFromDevice) step=-step;
        if (w->finder && flags==w->modifier && finderStep(w,e,step)) return NULL;
        if (w->zoom && flags==kCGEventFlagMaskControl && magnify(w,CGEventGetLocation(e),(y>0 ? 1 : -1)*(w->reverse ? -1 : 1))) return NULL;
        return e;
    }
    // Holding Command (e.g. voice dictation) should keep normal scroll direction and speed.
    CGEventFlags scrollFlags = flags & ~kCGEventFlagMaskCommand;
    bool horizontal = w->horizontal && scrollFlags==kCGEventFlagMaskShift;
    if ((scrollFlags && !horizontal) || (x && (!horizontal || y)) || (!x && !y)) return e;
    if (w->speed == 0) {
        // System native (Apple acceleration): keep original magnitude, only apply
        // direction reversal and Shift horizontal remapping when enabled.
        // Snapshot all three delta representations before writing, because macOS
        // cross-updates FixedPt/Point fields when DeltaAxis is written.
        double fy = CGEventGetDoubleValueField(e,kCGScrollWheelEventFixedPtDeltaAxis1);
        double fx = CGEventGetDoubleValueField(e,kCGScrollWheelEventFixedPtDeltaAxis2);
        int64_t py = CGEventGetIntegerValueField(e,kCGScrollWheelEventPointDeltaAxis1);
        int64_t px = CGEventGetIntegerValueField(e,kCGScrollWheelEventPointDeltaAxis2);
        if (w->reverse) {
            const CGEventField inverted = (CGEventField)137;
            CGEventSetIntegerValueField(e,inverted,!CGEventGetIntegerValueField(e,inverted));
            y = -y; x = -x; fy = -fy; fx = -fx; py = -py; px = -px;
        }
        if (horizontal) {
            CGEventSetFlags(e,CGEventGetFlags(e)&~kCGEventFlagMaskShift);
            x = y; y = 0; fx = fy; fy = 0; px = py; py = 0;
        }
        if (w->reverse || horizontal) {
            CGEventSetIntegerValueField(e,kCGScrollWheelEventDeltaAxis1,y);
            CGEventSetIntegerValueField(e,kCGScrollWheelEventDeltaAxis2,x);
            CGEventSetDoubleValueField(e,kCGScrollWheelEventFixedPtDeltaAxis1,fy);
            CGEventSetDoubleValueField(e,kCGScrollWheelEventFixedPtDeltaAxis2,fx);
            CGEventSetIntegerValueField(e,kCGScrollWheelEventPointDeltaAxis1,py);
            CGEventSetIntegerValueField(e,kCGScrollWheelEventPointDeltaAxis2,px);
        }
        return e;
    }
    int sign = ((y ? y : x)>0 ? 1 : -1) * (w->reverse ? -1 : 1);
    int direction = horizontal ? sign*2 : sign;
    uint64_t now = CGEventGetTimestamp(e);
    // On kCGHIDEventTap, CGEventGetTimestamp returns Mach absolute ticks (41.67 ns
    // on Apple Silicon, not nanoseconds). Convert via mach_timebase_info before
    // comparing against millisecond thresholds.
    bool sameDir = direction==w->lastDirection && now>w->lastTick;
    double rawMs = sameDir ? ticksToMs(now-w->lastTick) : 200.0;
    w->lastTick=now;
    w->lastDirection=direction;
    bool consecutive = rawMs <= 160.0;
    double avgMs = 160.0;
    if (!consecutive) {
        w->recentCount = 0;
        w->recentIndex = 0;
    } else {
        // Mac Mouse Fix 3.0.8 ScrollAnalyzer.m uses RollingAverage(3).
        w->recentMs[w->recentIndex] = rawMs;
        w->recentIndex = (w->recentIndex + 1) % 3;
        if (w->recentCount < 3) w->recentCount++;
        double sum = 0.0;
        for (int i = 0; i < w->recentCount; i++) sum += w->recentMs[i];
        avgMs = sum / w->recentCount;
    }
    int lines = sign * mmfLinesForMs(w->speed, w->precise, avgMs, consecutive);
    // Keep AppKit's physical direction consistent with the transformed delta.
    // Field 137 carries NSEvent.directionInvertedFromDevice on macOS.
    if (w->reverse) {
        const CGEventField inverted = (CGEventField)137;
        CGEventSetIntegerValueField(e,inverted,!CGEventGetIntegerValueField(e,inverted));
    }
    if (horizontal) CGEventSetFlags(e,CGEventGetFlags(e)&~kCGEventFlagMaskShift);
    return setLines(e,lines,horizontal);
}

static Wheel *get(lua_State *L) { return luaL_checkudata(L, 1, TYPE); }
static int stop(lua_State *L) {
    Wheel *w = get(L);
    finishZoom(w);
    if (w->port) {
        CFMachPortInvalidate(w->port);
        CFRelease(w->port);
        w->port = NULL;
    }
    return 0;
}
static int releaseWheel(lua_State *L) {
    stop(L);
    luaL_unref(L, LUA_REGISTRYINDEX, get(L)->callback);
    get(L)->callback = LUA_NOREF;
    return 0;
}
static int start(lua_State *L) {
    Wheel *w = get(L);
    if (!w->port) {
        w->port = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap,
            kCGEventTapOptionDefault, CGEventMaskBit(kCGEventScrollWheel), wheelEvent, w);
        if (!w->port) return luaL_error(L, "Cannot create Finder wheel tap");
        CFRunLoopSourceRef src = CFMachPortCreateRunLoopSource(NULL, w->port, 0);
        CFRunLoopAddSource(CFRunLoopGetMain(), src, kCFRunLoopCommonModes);
        CFRelease(src);
    }
    CGEventTapEnable(w->port, true);
    return 0;
}
static void resetBurst(Wheel *w) {
    w->lastTick = 0;
    w->recentCount = 0;
    w->recentIndex = 0;
}
static int setReverse(lua_State *L) {
    Wheel *w = get(L);
    luaL_checktype(L, 2, LUA_TBOOLEAN);
    w->reverse = lua_toboolean(L, 2);
    resetBurst(w);
    return 0;
}
static int setSpeed(lua_State *L) {
    Wheel *w = get(L);
    lua_Integer v = luaL_checkinteger(L, 2);
    luaL_argcheck(L, v >= 0 && v <= 3, 2, "speed must be 0..3");
    w->speed = (int)v;
    resetBurst(w);
    return 0;
}
static int setPrecise(lua_State *L) {
    Wheel *w = get(L);
    luaL_checktype(L, 2, LUA_TBOOLEAN);
    w->precise = lua_toboolean(L, 2);
    resetBurst(w);
    return 0;
}
static int enabled(lua_State *L) {
    Wheel *w = get(L);
    lua_pushboolean(L, w->port && CGEventTapIsEnabled(w->port));
    return 1;
}
int luaopen_finder_wheel(lua_State *L) {
    luaL_checktype(L, 1, LUA_TFUNCTION);
    bool alt = lua_toboolean(L, 2);
    Wheel *w = lua_newuserdatauv(L, sizeof(Wheel), 0);
    *w = (Wheel){.finder=true};
    w->modifier = alt ? kCGEventFlagMaskAlternate : kCGEventFlagMaskControl;
    lua_pushvalue(L, 1);
    w->callback = luaL_ref(L, LUA_REGISTRYINDEX);
    if (luaL_newmetatable(L, TYPE)) {
        const luaL_Reg methods[] = {{"start",start},{"stop",stop},{"isEnabled",enabled},
                                    {"setReverse",setReverse},{"setSpeed",setSpeed},{"setPrecise",setPrecise},{"__gc",releaseWheel},{NULL,NULL}};
        luaL_setfuncs(L, methods, 0);
        lua_pushvalue(L,-1);
        lua_setfield(L,-2,"__index");
    }
    lua_setmetatable(L,-2);
    return 1;
}

int luaopen_mouse_wheel(lua_State *L) {
    int speed = (int)luaL_checkinteger(L,3);
    luaL_argcheck(L,speed>=0 && speed<=3,3,"invalid speed");
    bool mini = lua_toboolean(L,8);
    bool precise = lua_gettop(L) >= 9 ? lua_toboolean(L,9) : true;
    luaopen_finder_wheel(L);
    Wheel *w = lua_touserdata(L,-1);
    w->speed = speed;
    w->precise = precise;
    w->mini = mini;
    w->reverse = lua_toboolean(L,4);
    w->horizontal = lua_toboolean(L,5);
    w->zoom = lua_toboolean(L,6);
    w->finder = lua_toboolean(L,7);
    return 1;
}

// Accessory helpers do not reliably emit application launch/terminate notifications.
// Observe transitions only, without a timer or a separate process.
@interface AirMouseOwner : NSObject
@property(nonatomic) BOOL active;
@property(nonatomic) BOOL original;
@property(nonatomic) int ref;
@end
@implementation AirMouseOwner
- (BOOL)present {
    return [NSRunningApplication runningApplicationsWithBundleIdentifier:
            @"com.nuebling.mac-mouse-fix.helper"].count > 0;
}
- (void)refresh {
    if (!self.active || self.original == self.present) return;
    self.original = !self.original;
    LuaSkin *skin = [LuaSkin sharedWithState:NULL];
    lua_State *L = skin.L;
    int top = lua_gettop(L);
    lua_rawgeti(L, LUA_REGISTRYINDEX, self.ref);
    lua_pushboolean(L, self.original);
    if (![skin protectedCallAndTraceback:1 nresults:0]) NSLog(@"Mouse ownership change failed");
    lua_settop(L, top);
}
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object
                        change:(NSDictionary *)change context:(void *)context {
    if (NSThread.isMainThread) [self refresh];
    else dispatch_async(dispatch_get_main_queue(), ^{ [self refresh]; });
}
@end

static int detach(lua_State *L) {
    void **slot = luaL_checkudata(L,1,"air.mouse.owner");
    if (*slot) {
        AirMouseOwner *owner = (__bridge_transfer AirMouseOwner *)*slot;
        *slot = NULL;
        owner.active = NO;
        [NSWorkspace.sharedWorkspace removeObserver:owner forKeyPath:@"runningApplications"];
        luaL_unref(L,LUA_REGISTRYINDEX,owner.ref);
    }
    return 0;
}
int luaopen_mouse_owner(lua_State *L) {
    luaL_checktype(L,1,LUA_TFUNCTION);
    // Foundation caches KVO metadata beyond the Lua state lifetime. Keep
    // the image mapped across reloads, but detach each state's observer.
    static dispatch_once_t once;
    static void *image;
    dispatch_once(&once, ^{
        Dl_info info;
        if (dladdr((const void *)&luaopen_mouse_owner, &info))
            image = dlopen(info.dli_fname, RTLD_NOW | RTLD_LOCAL | RTLD_NODELETE);
    });
    if (!image) return luaL_error(L, "cannot retain wheel extension");
    AirMouseOwner *owner = [AirMouseOwner new];
    owner.ref = luaL_ref(L,LUA_REGISTRYINDEX);
    void **slot = lua_newuserdatauv(L,sizeof(void *),0);
    *slot = (__bridge_retained void *)owner;
    if (luaL_newmetatable(L,"air.mouse.owner")) {
        const luaL_Reg methods[] = {{"stop",detach},{"__gc",detach},{NULL,NULL}};
        luaL_setfuncs(L, methods, 0);
        lua_pushvalue(L,-1);
        lua_setfield(L,-2,"__index");
    }
    lua_setmetatable(L,-2);
    owner.original = owner.present;
    owner.active = YES;
    [NSWorkspace.sharedWorkspace addObserver:owner forKeyPath:@"runningApplications" options:0 context:NULL];
    lua_pushboolean(L,owner.original);
    return 2;
}

// Standalone modifiers need to reach HID taps and update the shared flag state.
// Hammerspoon's event:post() starts later, at the session tap.
int luaopen_mouse_modifier(lua_State *L) {
    if (lua_gettop(L) == 0) {
        // checkKeyboardModifiers() strips device-specific left/right bits.
        lua_pushinteger(L, CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState));
        return 1;
    }
    lua_Integer key = luaL_checkinteger(L, 1);
    luaL_argcheck(L, key >= 54 && key <= 62 && key != 57, 1, "expected a sided modifier");
    luaL_checktype(L, 2, LUA_TBOOLEAN);
    CGEventFlags flags = (CGEventFlags)luaL_checkinteger(L, 3);
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
    if (!source) return luaL_error(L, "cannot create keyboard source");
    CGEventRef event = CGEventCreateKeyboardEvent(source, (CGKeyCode)key, lua_toboolean(L, 2));
    CFRelease(source);
    if (!event) return luaL_error(L, "cannot create modifier event");
    CGEventSetFlags(event, flags);
    CGEventPost(kCGHIDEventTap, event);
    CFRelease(event);
    return 0;
}
