// Loaded only inside Hammerspoon. Use its existing menus, no global key tap.
#import <AppKit/AppKit.h>
#import <dlfcn.h>

@protocol AirMenuProvider
- (NSMenu *)menuBarMenu;
@end
#import <LuaSkin/LuaSkin.h>

@interface AirCenterMenu : NSObject
@property(nonatomic, strong) NSMenuItem *statusEntry;
@property(nonatomic, strong) NSMenuItem *appEntry;
@property(nonatomic, strong) NSMenuItem *preferences;
@property(nonatomic, strong) NSMutableArray<NSMenuItem *> *translated;
@property(nonatomic, strong) NSDictionary<NSString *, NSString *> *labels;
@end

@implementation AirCenterMenu
- (void)openCenter:(id)sender {
    LuaSkin *skin = [LuaSkin sharedWithState:NULL];
    lua_State *L = skin.L;
    int top = lua_gettop(L);
    lua_getglobal(L, "showAirCenter");
    if (lua_isfunction(L, -1) && ![skin protectedCallAndTraceback:0 nresults:0]) {
        NSLog(@"Air settings: %s", lua_tostring(L, -1));
    }
    lua_settop(L, top);
}
- (NSMenuItem *)insertIn:(NSMenu *)menu at:(NSInteger)index {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"功能设置…"
        action:@selector(openCenter:) keyEquivalent:@","];
    item.target = self;
    item.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    [menu insertItem:item atIndex:index];
    return item;
}
- (void)localize:(NSMenu *)menu {
    self.labels = @{
        @"Reload Config": @"重新加载配置",
        @"Open Config": @"打开配置文件",
        @"Console...": @"控制台…",
        @"Preferences...": @"Hammerspoon 偏好设置…",
        @"About Hammerspoon": @"关于 Hammerspoon",
        @"Check for Updates...": @"检查更新…",
        @"Quit Hammerspoon": @"退出 Hammerspoon"
    };
    self.translated = [NSMutableArray array];
    for (NSMenuItem *item in menu.itemArray) {
        NSString *label = self.labels[item.title];
        if (label) {
            [self.translated addObject:item];
            item.title = label;
        }
    }
}
- (void)remove {
    for (NSMenuItem *item in self.translated) {
        NSString *original = [self.labels allKeysForObject:item.title].firstObject;
        if (original) item.title = original;
    }
    [self.statusEntry.menu removeItem:self.statusEntry];
    [self.appEntry.menu removeItem:self.appEntry];
    if (self.preferences && !self.preferences.keyEquivalent.length)
        self.preferences.keyEquivalent = @",";
}
@end

static int cleanup(lua_State *L) {
    void **ref = lua_touserdata(L, 1);
    if (ref && *ref) {
        AirCenterMenu *owner = CFBridgingRelease(*ref);
        *ref = NULL;
        [owner remove];
    }
    return 0;
}

int luaopen_air_menu(lua_State *L) {
    // Lua closes loadlib handles on every reload. AppKit and the ObjC runtime
    // cache classes and constant strings beyond that point. Pin one image
    // for the lifetime of this process, never one handle per config reload.
    static dispatch_once_t once;
    static void *image;
    dispatch_once(&once, ^{
        Dl_info info;
        if (dladdr((const void *)&luaopen_air_menu, &info))
            image = dlopen(info.dli_fname, RTLD_NOW | RTLD_LOCAL | RTLD_NODELETE);
    });
    if (!image) return luaL_error(L, "unable to retain Air menu module");
    // menuBarMenu is an internal outlet. Fail safely on a different app version.
    id delegate = NSApp.delegate;
    if (![delegate respondsToSelector:NSSelectorFromString(@"menuBarMenu")])
        return luaL_error(L, "Hammerspoon menuBarMenu unavailable");
    NSMenu *status = [(id<AirMenuProvider>)delegate menuBarMenu];
    if (![status isKindOfClass:NSMenu.class] || !status.numberOfItems)
        return luaL_error(L, "Hammerspoon status menu unavailable");
    NSMenu *app = NSApp.mainMenu.itemArray.firstObject.submenu;
    AirCenterMenu *owner = [AirCenterMenu new];
    for (NSMenuItem *item in app.itemArray) {
        if ([item.keyEquivalent isEqualToString:@","] &&
            item.keyEquivalentModifierMask == NSEventModifierFlagCommand) {
            owner.preferences = item;
            item.keyEquivalent = @"";
            break;
        }
    }
    NSInteger index = owner.preferences ? [app indexOfItem:owner.preferences] : 0;
    owner.appEntry = [owner insertIn:app at:index];
    [owner localize:status];
    owner.statusEntry = [owner insertIn:status at:0];
    void **ref = lua_newuserdatauv(L, sizeof(void *), 0);
    *ref = (__bridge_retained void *)owner;
    lua_newtable(L);
    lua_pushcfunction(L, cleanup);
    lua_setfield(L, -2, "__gc");
    lua_setmetatable(L, -2);
    return 1;
}
