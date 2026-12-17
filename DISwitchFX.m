// 漂流岛 DISwitchFX 3.2.44
//
// 给全局开关新增的三套自绘动态款式（黑胶唱片 / 离子漩涡 / 双环轨道）提供系统开关渲染。
// 只有当偏好域 com.saoqiang.switchart 的 builtinTheme 等于三套新款式索引 (1/3/4) 时，
// 才接管引擎绘制系统 UISwitch 的 SaoqiangSwitchArtView：隐藏引擎图层、叠加
// DIGSStyleRenderer；其它原版主题直接返回，不碰引擎任何图层，保持原样。
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <string.h>
#import <stdarg.h>
#import <unistd.h>

#import "prefs/DIGlobalStyles.m"

static void diFXLog(NSString *fmt, ...) {
    @try {
        va_list ap;
        va_start(ap, fmt);
        NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
        va_end(ap);
        NSString *line = [NSString stringWithFormat:@"[FX] %@\n", msg];
        NSString *path = @"/var/mobile/Library/Logs/driftisland-fx.log";
        NSData *d = [line dataUsingEncoding:NSUTF8StringEncoding];
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![fm fileExistsAtPath:path]) [d writeToFile:path atomically:NO];
        else {
            NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
            if (fh) { [fh seekToEndOfFile]; [fh writeData:d]; [fh closeFile]; }
        }
    } @catch (NSException *e) { }
}

#pragma mark - 偏好读取（引擎在 RootHide 下读 canonical plist）

static NSInteger gDIFXThemeCached = -2;

static void diFXPrefsChanged(CFNotificationCenterRef center, void *observer,
                             CFStringRef name, const void *object, CFDictionaryRef info) {
    (void)center; (void)observer; (void)name; (void)object; (void)info;
    gDIFXThemeCached = -2;
}

static NSDictionary *diFXReadPrefsPlist(void) {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *path = _dyld_get_image_name(i);
        if (!path || !strstr(path, ".jbroot-")) continue;
        NSString *ps = [NSString stringWithUTF8String:path];
        NSRange r = [ps rangeOfString:@".jbroot-"];
        if (r.location == NSNotFound) continue;
        NSUInteger end = r.location;
        while (end < ps.length) {
            if ([ps characterAtIndex:end] == '/') break;
            end++;
        }
        if (end <= r.location) continue;
        NSString *root = [ps substringToIndex:end];
        NSString *cand = [root stringByAppendingPathComponent:
            @"var/mobile/Library/Preferences/com.saoqiang.switchart.plist"];
        if (cand && ![paths containsObject:cand]) [paths addObject:cand];
        NSString *cand2 = [root stringByAppendingPathComponent:
            @"var/jb/var/mobile/Library/Preferences/com.saoqiang.switchart.plist"];
        if (cand2 && ![paths containsObject:cand2]) [paths addObject:cand2];
    }
    [paths addObject:@"/var/jb/var/mobile/Library/Preferences/com.saoqiang.switchart.plist"];
    [paths addObject:@"/var/mobile/Library/Preferences/com.saoqiang.switchart.plist"];
    for (NSString *path in paths) {
        NSData *data = [NSData dataWithContentsOfFile:path];
        if (data.length < 8) continue;
        id pl = nil;
        @try {
            pl = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable
                                                            format:NULL error:NULL];
        } @catch (NSException *e) { pl = nil; }
        if ([pl isKindOfClass:[NSDictionary class]]) return pl;
    }
    @try {
        NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"com.saoqiang.switchart"];
        id s = [d persistentDomainForName:@"com.saoqiang.switchart"];
        if ([s isKindOfClass:[NSDictionary class]]) return s;
    } @catch (NSException *e) { }
    return nil;
}

static NSInteger diFXCurrentTheme(void) {
    if (gDIFXThemeCached != -2) return gDIFXThemeCached;
    NSDictionary *dict = diFXReadPrefsPlist();
    NSInteger theme = 0;
    if (dict) {
        id v = dict[@"builtinTheme"];
        if ([v respondsToSelector:@selector(integerValue)]) theme = [v integerValue];
    }
    gDIFXThemeCached = theme;
    return theme;
}

#pragma mark - SaoqiangSwitchArtView 接管

static char kDIFXArtRendererKey;
static NSMutableSet<NSString *> *gDIFXLogged;

static Method diFXOwnMethod(Class cls, SEL sel) {
    unsigned int n = 0;
    Method *list = class_copyMethodList(cls, &n);
    Method found = NULL;
    for (unsigned int i = 0; i < n; i++) {
        if (sel_isEqual(method_getName(list[i]), sel)) { found = list[i]; break; }
    }
    if (list) free(list);
    return found;
}

static CFMutableDictionaryRef gDIFXOrigLayoutIMPs;
static CFMutableDictionaryRef gDIFXOrigUpdateIMPs;
static CFMutableDictionaryRef gDIFXOrigProgressIMPs;
static CFMutableDictionaryRef gDIFXOrigReloadIMPs;

typedef void (*diFXViewVoidFn)(id, SEL);
typedef void (*diFXViewUpdateOnFn)(id, SEL, BOOL, BOOL);
typedef void (*diFXViewProgressFn)(id, SEL, double);

static void diFXHookClassMethod(Class c, SEL sel, IMP hook,
                                CFMutableDictionaryRef dict, int *changed,
                                const char *label) {
    if (!c || !sel) return;
    @try {
        Method m = diFXOwnMethod(c, sel);
        IMP orig = NULL;
        if (!m) {
            Method sup = class_getInstanceMethod(c, sel);
            if (!sup) return;
            orig = method_getImplementation(sup);
            if (!class_addMethod(c, sel, hook, method_getTypeEncoding(sup))) return;
        } else {
            orig = method_getImplementation(m);
            if (orig == hook) return;
            method_setImplementation(m, hook);
        }
        intptr_t old = (intptr_t)orig;
        CFDictionarySetValue(dict, (__bridge const void *)c, (const void *)old);
        if (changed) (*changed)++;
        const char *name = class_getName(c);
        NSString *key = [NSString stringWithFormat:@"%s:%s", name ? name : "?", label];
        if (gDIFXLogged && ![gDIFXLogged containsObject:key]) {
            [gDIFXLogged addObject:key];
            diFXLog(@"hooked %s %s", name ? name : "?", label);
        }
    } @catch (NSException *e) { }
}

static IMP diFXOrigIMPForClass(Class cls, CFMutableDictionaryRef dict) {
    if (!cls || !dict) return NULL;
    const void *val = CFDictionaryGetValue(dict, (__bridge const void *)cls);
    return (IMP)val;
}

static UISwitch *diFXFindSwitchForArtView(UIView *view) {
    UIView *p = view.superview;
    for (int i = 0; i < 6 && p; i++, p = p.superview) {
        if ([p isKindOfClass:[UISwitch class]]) return (UISwitch *)p;
    }
    return nil;
}

static void diFXSyncView(id obj, BOOL hasOn, BOOL on, BOOL animated) {
    if (![obj isKindOfClass:[UIView class]]) return;
    UIView *view = (UIView *)obj;
    NSInteger theme = diFXCurrentTheme();
    Class cls = DIGSRendererClassForTheme(theme);
    DIGSStyleRenderer *renderer = objc_getAssociatedObject(view, &kDIFXArtRendererKey);

    if (!cls) {
        /* 原版主题：若之前挂过自绘层则还原，否则完全不碰引擎图层 */
        if (renderer) {
            CALayer *root = renderer.root;
            @try { [renderer remove]; } @catch (NSException *e) { }
            objc_setAssociatedObject(view, &kDIFXArtRendererKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            for (CALayer *l in [view.layer.sublayers copy]) {
                if (l != root) l.hidden = NO;
            }
        }
        return;
    }

    if (renderer && renderer.theme != theme) {
        CALayer *root = renderer.root;
        @try { [renderer remove]; } @catch (NSException *e) { }
        objc_setAssociatedObject(view, &kDIFXArtRendererKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        for (CALayer *l in [view.layer.sublayers copy]) {
            if (l != root) l.hidden = NO;
        }
        renderer = nil;
    }
    if (!renderer) {
        renderer = [[cls alloc] initWithTheme:theme];
        objc_setAssociatedObject(view, &kDIFXArtRendererKey, renderer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [view.layer addSublayer:renderer.root];
    }

    /* 隐藏引擎自己的艺术层，但保留引擎内部状态更新 */
    for (CALayer *l in [view.layer.sublayers copy]) {
        if (l != renderer.root) l.hidden = YES;
    }
    if (view.layer.sublayers.lastObject != renderer.root) {
        [view.layer addSublayer:renderer.root];
    }

    CGRect b = view.bounds;
    if (b.size.width < 6.0 || b.size.height < 4.0) return;
    if (!CGSizeEqualToSize(renderer.root.bounds.size, b.size)) {
        [renderer layoutWithSize:b.size];
    }
    renderer.root.position = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b));

    BOOL state = on;
    if (!hasOn) {
        UISwitch *sw = diFXFindSwitchForArtView(view);
        if (sw) state = sw.isOn;
        else if (renderer.root.bounds.size.width > 0) state = renderer.isOn;
        else state = YES;
    }
    [renderer setOn:state animated:animated];
}

static void diFXArtLayoutHook(id self, SEL _cmd) {
    IMP orig = diFXOrigIMPForClass(object_getClass(self), gDIFXOrigLayoutIMPs);
    if (orig) ((diFXViewVoidFn)orig)(self, _cmd);
    @try { diFXSyncView(self, NO, NO, NO); } @catch (NSException *e) { }
}

static void diFXArtUpdateOnHook(id self, SEL _cmd, BOOL on, BOOL animated) {
    IMP orig = diFXOrigIMPForClass(object_getClass(self), gDIFXOrigUpdateIMPs);
    if (orig) ((diFXViewUpdateOnFn)orig)(self, _cmd, on, animated);
    @try { diFXSyncView(self, YES, on, animated); } @catch (NSException *e) { }
}

static void diFXArtProgressHook(id self, SEL _cmd, double progress) {
    IMP orig = diFXOrigIMPForClass(object_getClass(self), gDIFXOrigProgressIMPs);
    if (orig) ((diFXViewProgressFn)orig)(self, _cmd, progress);
    @try {
        if (!DIGSIsCustomTheme(diFXCurrentTheme())) return;
        DIGSStyleRenderer *renderer = objc_getAssociatedObject(self, &kDIFXArtRendererKey);
        if (!renderer) {
            diFXSyncView(self, NO, NO, NO);
            renderer = objc_getAssociatedObject(self, &kDIFXArtRendererKey);
        }
        if (renderer) [renderer setInteractiveProgress:(CGFloat)progress];
    } @catch (NSException *e) { }
}

static void diFXArtReloadHook(id self, SEL _cmd) {
    gDIFXThemeCached = -2;
    IMP orig = diFXOrigIMPForClass(object_getClass(self), gDIFXOrigReloadIMPs);
    if (orig) ((diFXViewVoidFn)orig)(self, _cmd);
    @try { diFXSyncView(self, NO, NO, NO); } @catch (NSException *e) { }
}

static void diFXHookArtView(Class c, int *changed) {
    if (!c) return;
    if (!gDIFXOrigLayoutIMPs) {
        gDIFXOrigLayoutIMPs = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, NULL, NULL);
        gDIFXOrigUpdateIMPs = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, NULL, NULL);
        gDIFXOrigProgressIMPs = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, NULL, NULL);
        gDIFXOrigReloadIMPs = CFDictionaryCreateMutable(kCFAllocatorDefault, 0, NULL, NULL);
        gDIFXLogged = [NSMutableSet set];
    }
    diFXHookClassMethod(c, NSSelectorFromString(@"layoutSubviews"), (IMP)diFXArtLayoutHook,
                        gDIFXOrigLayoutIMPs, changed, "layout");
    diFXHookClassMethod(c, NSSelectorFromString(@"saoqiang_switchart_updateOn:animated:"),
                        (IMP)diFXArtUpdateOnHook, gDIFXOrigUpdateIMPs, changed, "updateOn");
    diFXHookClassMethod(c, NSSelectorFromString(@"saoqiang_switchart_setProgress:"),
                        (IMP)diFXArtProgressHook, gDIFXOrigProgressIMPs, changed, "progress");
    diFXHookClassMethod(c, NSSelectorFromString(@"saoqiang_switchart_reloadMedia"),
                        (IMP)diFXArtReloadHook, gDIFXOrigReloadIMPs, changed, "reload");
}

static void diFXInstallHooks(void) {
    int changed = 0;
    int total = objc_getClassList(NULL, 0);
    if (total > 0) {
        Class *classes = (Class *)malloc(sizeof(Class) * (size_t)total);
        if (classes) {
            total = objc_getClassList(classes, total);
            for (int i = 0; i < total; i++) {
                const char *name = class_getName(classes[i]);
                if (!name || strcmp(name, "SaoqiangSwitchArtView") != 0) continue;
                diFXHookArtView(classes[i], &changed);
            }
            free(classes);
        }
    }
}

__attribute__((constructor)) static void diFXInit(void) {
    @try {
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
            diFXPrefsChanged, CFSTR("com.saoqiang.switchart.preferences-changed"),
            NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        static const double delays[] = { 0.0, 0.25, 0.9, 2.2, 5.0, 10.0 };
        for (size_t i = 0; i < sizeof(delays) / sizeof(delays[0]); i++) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                @try { diFXInstallHooks(); } @catch (NSException *e) { }
            });
        }
    } @catch (NSException *e) { }
}
