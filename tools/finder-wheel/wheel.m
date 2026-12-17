// Replace the session tap with a single pre-acceleration tap while Finder is active.
#import <AppKit/AppKit.h>
#import <LuaSkin/LuaSkin.h>

#define TYPE "finder.wheel"
typedef struct {
    CFMachPortRef port;
    int callback;
    CGEventFlags modifier;
} Wheel;

static CGEventRef wheelEvent(CGEventTapProxy proxy, CGEventType type, CGEventRef e, void *ctx) {
    Wheel *w = ctx;
    if (type == kCGEventTapDisabledByTimeout) {
        if (w->port) CGEventTapEnable(w->port, true);
        return e;
    }
    const CGEventFlags mask = kCGEventFlagMaskControl | kCGEventFlagMaskAlternate |
        kCGEventFlagMaskCommand | kCGEventFlagMaskShift | kCGEventFlagMaskSecondaryFn;
    if (type != kCGEventScrollWheel || (CGEventGetFlags(e) & mask) != w->modifier ||
        CGEventGetIntegerValueField(e, kCGScrollWheelEventIsContinuous) ||
        CGEventGetIntegerValueField(e, kCGScrollWheelEventDeltaAxis2)) return e;
    int64_t delta = CGEventGetIntegerValueField(e, kCGScrollWheelEventDeltaAxis1);
    if (!delta) return e;
    // Magnitude can reflect system acceleration. Count one discrete report once.
    int step = delta > 0 ? 1 : -1;
    if ([NSEvent eventWithCGEvent:e].directionInvertedFromDevice) step = -step;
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
    return handled ? NULL : e;
}

static Wheel *get(lua_State *L) { return luaL_checkudata(L, 1, TYPE); }
static int stop(lua_State *L) {
    Wheel *w = get(L);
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
static int enabled(lua_State *L) {
    Wheel *w = get(L);
    lua_pushboolean(L, w->port && CGEventTapIsEnabled(w->port));
    return 1;
}
int luaopen_finder_wheel(lua_State *L) {
    luaL_checktype(L, 1, LUA_TFUNCTION);
    bool alt = lua_toboolean(L, 2);
    Wheel *w = lua_newuserdatauv(L, sizeof(Wheel), 0);
    w->port = NULL;
    w->modifier = alt ? kCGEventFlagMaskAlternate : kCGEventFlagMaskControl;
    lua_pushvalue(L, 1);
    w->callback = luaL_ref(L, LUA_REGISTRYINDEX);
    if (luaL_newmetatable(L, TYPE)) {
        const luaL_Reg methods[] = {{"start",start},{"stop",stop},{"isEnabled",enabled},
                                    {"__gc",releaseWheel},{NULL,NULL}};
        luaL_setfuncs(L, methods, 0);
        lua_pushvalue(L,-1);
        lua_setfield(L,-2,"__index");
    }
    lua_setmetatable(L,-2);
    return 1;
}
