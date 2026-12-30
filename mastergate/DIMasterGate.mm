// 3.3.7 起：原生键盘 / 微信键盘 的插件总开关门控
// 3.4.0 重写：
//   1) 删除 3.3.11/3.3.12 在 NSDictionary / NSData / NSFileManager 上的全局方法替换
//      （ARC 下替换 initWithContentsOfFile: 这类 init 方法会破坏引用计数，导致系统键盘/皮肤
//       读取 plist 出问题，表现为“原生键盘皮肤失效”），也彻底避免影响 SpringBoard 等进程。
//   2) 微信键盘改用「函数级」拦截：反查 KBBeautify.dylib(arm64e 切片) 后确认它的所有偏好
//      读取都汇聚到同一个函数（偏移 0x17dac，读内存字典缓存 -> 没有则走 CFPreferences，
//      domain = com.yourname.kbbeautify）。直接 hook 这个函数，在总开关关闭时统一返回
//      “无效果”的值（布尔 false / 数值 0 / 字符串空 / 字典空），完全绕开缓存、快照、
//      文件读取等任何路径 —— 相当于这个插件没装。
//   3) 门控状态：微信键盘额外写一份 /var/tmp/com.abgg332.driftisland.kbgate 纯文本文件
//      （"1" 开 / "0" 关），各沙盒进程可直接读文件，避开 cfprefsd 缓存/沙盒差异；读不到再回落
//      CFPreferences。状态每 300ms 最多重读一次，收到 Darwin 通知立即刷新。
//   4) 原生键盘总开关：未写入该键时视为“开启”（与 3.3.6 之前皮肤一直生效的行为一致），
//      只有用户明确把它关掉（存成 false）才拦截。
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <substrate.h>
#import <stdlib.h>
#import <stdarg.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <string.h>
#import <unistd.h>
#import <fcntl.h>
#import <sys/stat.h>
#import <time.h>

static CFPropertyListRef (*di_orig_copyValue)(CFStringRef, CFStringRef, CFStringRef, CFStringRef);
static CFPropertyListRef (*di_orig_copyAppValue)(CFStringRef, CFStringRef);
static CFDictionaryRef (*di_orig_copyMultiple)(CFArrayRef, CFStringRef, CFStringRef, CFStringRef);

static NSSet *diNKSBoolSet;
static NSSet *diKBBoolSet;
static NSSet *diKBStringSet;
static NSSet *diKBNumberSet;

static NSString *const kNKSDomain = @"com.charlie.nativekeyboardskin";
static NSString *const kNKSNotify = @"com.charlie.nativekeyboardskin/preferenceschanged";
static NSString *const kKBDomain  = @"com.yourname.kbbeautify";
static NSString *const kKBGateDomain = @"com.abgg332.driftisland.kbgate";
static NSString *const kKBGateChanged = @"com.abgg332.driftisland.kbgate/changed";
static NSString *const kKBNotify  = @"com.yourname.kbbeautify/reload";

// 总开关门控文件（设置页写入，纯文本 "1" 开 / "0" 关）
static const char *kKBGatePath = "/var/tmp/com.abgg332.driftisland.kbgate";
static const char *kKBGatePathAlt = "/var/mobile/Library/Preferences/com.abgg332.driftisland.kbgate.txt";

// 只有本进程加载了微信键盘插件时才写诊断日志，避免污染其他进程/系统日志
static volatile int gGateVerbose = 0;
static volatile int gGateLogBudget = 60;

static void diGateLog(NSString *fmt, ...) {
    if (!gGateVerbose || gGateLogBudget <= 0) return;
    gGateLogBudget--;
    va_list ap; va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSString *line = [NSString stringWithFormat:@"[%ld] [门控] %@\n", (long)time(NULL), msg];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    const char *paths[2] = { "/var/mobile/灵动岛/driftisland.log", "/var/tmp/diriftisland_gate.log" };
    for (int i = 0; i < 2; i++) {
        int fd = open(paths[i], O_WRONLY | O_APPEND | O_CREAT, 0644);
        if (fd >= 0) {
            ssize_t wr = write(fd, data.bytes, data.length);
            (void)wr;
            close(fd);
        }
    }
}

/* ---------------- 总开关状态 ---------------- */

// 0 = 不关心, 1 = 原生键盘域, 2 = 微信键盘域
static int diDomainKind(CFStringRef appID) {
    if (!appID) return 0;
    if (CFEqual(appID, (__bridge CFStringRef)kNKSDomain)) return 1;
    if (CFEqual(appID, (__bridge CFStringRef)kKBDomain)) return 2;
    return 0;
}

static BOOL diReadBool(CFStringRef domain, CFStringRef key, BOOL def) {
    if (!di_orig_copyAppValue) return def;
    CFPropertyListRef v = di_orig_copyAppValue(key, domain);
    BOOL r = def;
    if (v) {
        CFTypeID t = CFGetTypeID(v);
        if (t == CFBooleanGetTypeID()) {
            r = CFBooleanGetValue((CFBooleanRef)v);
        } else if (t == CFNumberGetTypeID()) {
            int iv = 0;
            if (CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, &iv)) r = (iv != 0);
        }
        CFRelease(v);
    }
    return r;
}

static int diReadSmallFile(const char *path, char *buf, size_t n) {
    int fd = open(path, O_RDONLY);
    if (fd < 0) return -1;
    ssize_t r = read(fd, buf, n - 1);
    close(fd);
    if (r <= 0) return -1;
    buf[r] = 0;
    return (int)r;
}

static BOOL diNKSDisabled(void) {
    // 3.4.0: 未写入时视为开启(保持皮肤默认生效); 用户显式关闭才拦截
    return !diReadBool((__bridge CFStringRef)kNKSDomain, CFSTR("NKSPluginEnabled"), YES);
}

static BOOL diKBDisabledRaw(void) {
    char buf[16];
    if (diReadSmallFile(kKBGatePath, buf, sizeof(buf)) > 0) {
        if (buf[0] == '0') return YES;
        if (buf[0] == '1') return NO;
    }
    if (diReadSmallFile(kKBGatePathAlt, buf, sizeof(buf)) > 0) {
        if (buf[0] == '0') return YES;
        if (buf[0] == '1') return NO;
    }
    // 回落 CFPreferences(独立域, 避免被原插件重写自己的偏好覆盖)
    if (di_orig_copyAppValue) {
        CFPreferencesAppSynchronize((__bridge CFStringRef)kKBGateDomain);
        return !diReadBool((__bridge CFStringRef)kKBGateDomain, CFSTR("KBPluginEnabled"), YES);
    }
    return NO;
}

static volatile int gKBDisabledCache = -1;
static volatile long long gKBDisabledTick = 0;

static BOOL diKBDisabled(void) {
    long long now = (long long)(CFAbsoluteTimeGetCurrent() * 1000.0);
    int c = __atomic_load_n(&gKBDisabledCache, __ATOMIC_ACQUIRE);
    long long last = __atomic_load_n(&gKBDisabledTick, __ATOMIC_ACQUIRE);
    if (c >= 0 && now - last >= 0 && now - last < 300) return c == 1;
    c = diKBDisabledRaw() ? 1 : 0;
    if (c != __atomic_load_n(&gKBDisabledCache, __ATOMIC_RELAXED)) {
        diGateLog(@"微信键盘总开关状态 = %@ (文件/偏好已读取)", c ? @"关闭(拦截)" : @"开启(放行)");
    }
    __atomic_store_n(&gKBDisabledCache, c, __ATOMIC_RELEASE);
    __atomic_store_n(&gKBDisabledTick, now, __ATOMIC_RELEASE);
    return c == 1;
}

static void diKBRefreshDisabled(void) {
    int c = diKBDisabledRaw() ? 1 : 0;
    __atomic_store_n(&gKBDisabledCache, c, __ATOMIC_RELEASE);
    __atomic_store_n(&gKBDisabledTick, (long long)(CFAbsoluteTimeGetCurrent() * 1000.0), __ATOMIC_RELEASE);
}

static CFNumberRef diZeroNumber(void) {
    static CFNumberRef z = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        int zero = 0;
        z = CFNumberCreate(NULL, kCFNumberIntType, &zero);
    });
    return z;
}

/* ---------------- 函数级拦截：KBBeautify 的偏好读取函数 ---------------- */

// KBBeautify.dylib (arm64e) 所有偏好读取都走这个函数：输入 key(NSString)，返回配置值(id)
static const uintptr_t kKBConfigGetterOffset = 0x17dac;

static uintptr_t gKBImageBase = 0;
static id (*di_orig_kbGetter)(id) = NULL;
static volatile int gKBHookHits = 0;

static id diSanitizeKBValue(id key, id orig) {
    if ([key isKindOfClass:[NSString class]]) {
        NSString *k = (NSString *)key;
        if ([diKBBoolSet containsObject:k]) return @NO;
        if ([diKBStringSet containsObject:k]) return @"";
        if ([diKBNumberSet containsObject:k]) return @0;
    }
    if (orig) {
        // 未知键按原值类型给出“无效果”的空值，避免原插件按默认值走开启分支
        if ([orig isKindOfClass:[NSNumber class]]) return @0;
        if ([orig isKindOfClass:[NSString class]]) return @"";
        if ([orig isKindOfClass:[NSDictionary class]]) return @{};
        if ([orig isKindOfClass:[NSArray class]]) return @[];
    }
    return nil;
}

static id diKBGetterHook(id key) {
    id r = di_orig_kbGetter ? di_orig_kbGetter(key) : nil;
    if (!diKBDisabled()) return r;
    int n = __atomic_fetch_add(&gKBHookHits, 1, __ATOMIC_RELAXED);
    if (n < 6) diGateLog(@"拦截 KB 配置读取 key=%@ 原值=%@", key, r);
    return diSanitizeKBValue(key, r);
}

static void diInstallKBGetterHook(uintptr_t base) {
    if (gKBImageBase) return;
    gKBImageBase = base;
    unsigned char *fn = (unsigned char *)(base + kKBConfigGetterOffset);
    // 校验 pacibsp 指令（7f 23 03 d5），防止版本不匹配时误钩
    if (!(fn[0] == 0x7f && fn[1] == 0x23 && fn[2] == 0x03 && fn[3] == 0xd5)) {
        gGateVerbose = 1;
        diGateLog(@"KBBeautify 配置读取函数校验失败(base=%p), 跳过函数级拦截", (void *)base);
        return;
    }
    MSHookFunction((void *)fn, (void *)diKBGetterHook, (void **)&di_orig_kbGetter);
    diGateLog(@"KBBeautify 配置读取函数已拦截 base=%p orig=%p", (void *)base, di_orig_kbGetter);
}

static void diImageAdded(const struct mach_header *mh, intptr_t slide) {
    (void)slide;
    const char *nm = NULL;
    uint32_t cnt = _dyld_image_count();
    for (uint32_t i = 0; i < cnt; i++) {
        if (_dyld_get_image_header(i) == mh) { nm = _dyld_get_image_name(i); break; }
    }
    if (!nm || !strstr(nm, "KBBeautify")) return;
    gGateVerbose = 1;
    diInstallKBGetterHook((uintptr_t)mh);
}

/* ---------------- CFPreferences 门控（兜底 + 原生键盘） ---------------- */

static CFPropertyListRef diSanitizeCF(CFStringRef key, CFPropertyListRef v, int kind) {
    BOOL off = (kind == 1) ? diNKSDisabled() : diKBDisabled();
    if (!off) return v;

    NSSet *bs = (kind == 1) ? diNKSBoolSet : diKBBoolSet;
    if (key && CFGetTypeID(key) == CFStringGetTypeID() &&
        bs && [bs containsObject:(__bridge NSString *)key]) {
        if (v) CFRelease(v);
        return CFRetain(kCFBooleanFalse);
    }
    if (!v) return NULL;
    CFTypeID t = CFGetTypeID(v);
    if (t == CFBooleanGetTypeID()) { CFRelease(v); return CFRetain(kCFBooleanFalse); }
    if (t == CFNumberGetTypeID()) { CFRelease(v); return CFRetain(diZeroNumber()); }
    if (t == CFStringGetTypeID()) { CFRelease(v); return CFRetain(CFSTR("")); }
    if (t == CFArrayGetTypeID()) { CFRelease(v); return CFArrayCreate(NULL, NULL, 0, &kCFTypeArrayCallBacks); }
    if (t == CFDictionaryGetTypeID()) {
        CFRelease(v);
        return CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    }
    return v;
}

static CFPropertyListRef diHookCopyValue(CFStringRef key, CFStringRef appID,
                                         CFStringRef userName, CFStringRef hostName) {
    CFPropertyListRef v = di_orig_copyValue(key, appID, userName, hostName);
    int kind = diDomainKind(appID);
    if (kind == 0) return v;
    if (kind == 2 && diKBDisabled()) {
        static volatile int logged = 0;
        if (__atomic_exchange_n(&logged, 1, __ATOMIC_RELAXED) == 0)
            diGateLog(@"CFPreferencesCopyValue 拦截 key=%@", (__bridge NSString *)key);
    }
    return diSanitizeCF(key, v, kind);
}

static CFPropertyListRef diHookCopyAppValue(CFStringRef key, CFStringRef appID) {
    CFPropertyListRef v = di_orig_copyAppValue(key, appID);
    int kind = diDomainKind(appID);
    if (kind == 0) return v;
    if (kind == 2 && diKBDisabled()) {
        static volatile int logged = 0;
        if (__atomic_exchange_n(&logged, 1, __ATOMIC_RELAXED) == 0)
            diGateLog(@"CFPreferencesCopyAppValue 拦截 key=%@", (__bridge NSString *)key);
    }
    return diSanitizeCF(key, v, kind);
}

static CFDictionaryRef diHookCopyMultiple(CFArrayRef keys, CFStringRef appID,
                                          CFStringRef userName, CFStringRef hostName) {
    CFDictionaryRef d = di_orig_copyMultiple(keys, appID, userName, hostName);
    int kind = diDomainKind(appID);
    if (kind == 0) return d;
    BOOL off = (kind == 1) ? diNKSDisabled() : diKBDisabled();
    if (!off) return d;

    CFMutableDictionaryRef m = CFDictionaryCreateMutable(NULL, 0,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    if (!m) return d;
    if (d) {
        CFIndex n = CFDictionaryGetCount(d);
        if (n > 0) {
            const void **kl = (const void **)malloc(sizeof(void *) * (size_t)n);
            const void **vl = (const void **)malloc(sizeof(void *) * (size_t)n);
            if (kl && vl) {
                CFDictionaryGetKeysAndValues(d, kl, vl);
                for (CFIndex i = 0; i < n; i++) {
                    CFTypeRef k = (CFTypeRef)kl[i];
                    CFPropertyListRef val = (CFPropertyListRef)vl[i];
                    CFPropertyListRef out = val;
                    if (val && CFGetTypeID(val) == CFBooleanGetTypeID()) out = kCFBooleanFalse;
                    else if (val && CFGetTypeID(val) == CFNumberGetTypeID()) out = diZeroNumber();
                    else if (val && CFGetTypeID(val) == CFStringGetTypeID()) out = CFSTR("");
                    CFDictionarySetValue(m, k, out);
                }
            }
            if (kl) free(kl);
            if (vl) free(vl);
        }
        CFRelease(d);
    }
    // keys==NULL 表示整域快照：补全布尔键 false，防止插件对缺失键回退到内置默认(true)
    if (keys == NULL) {
        NSSet *bs = (kind == 1) ? diNKSBoolSet : diKBBoolSet;
        for (NSString *k in bs) {
            CFStringRef cfk = (__bridge CFStringRef)k;
            if (!CFDictionaryContainsKey(m, cfk))
                CFDictionarySetValue(m, cfk, kCFBooleanFalse);
        }
    }
    return m;
}

static void diGateChangedCallback(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
    diKBRefreshDisabled();
    if (diKBDisabled()) {
        CFNotificationCenterRef c = CFNotificationCenterGetDarwinNotifyCenter();
        CFNotificationCenterPostNotification(c, (__bridge CFStringRef)kKBNotify, NULL, NULL,
                                             CFNotificationSuspensionBehaviorDeliverImmediately);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                (__bridge CFStringRef)kKBNotify, NULL, NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately);
        });
    }
}

__attribute__((constructor))
static void diMasterGateInit(void) {
    // 设置 App 里不拦截: 设置页仍按真实存储值显示各个开关
    NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
    if ([bid isEqualToString:@"com.apple.Preferences"]) return;

    diNKSBoolSet = [NSSet setWithArray:@[
        @"NKSWholeKeyboardCursorEnabled",
        @"NKSCandidateGradientEnabled",
        @"NKSCompactT9CandidateBarEnabled",
        @"NKSCandidateBarBackgroundColorEnabled",
        @"NKSCandidateArrowBackgroundColorEnabled",
        @"NKSHideCandidateSeparatorLine",
        @"NKSSkinOverlayEnabled",
        @"NKSHideOriginalSkinEnabled",
        @"NKSHideSystemKeyBackground",
        @"NKSKeyboardBackgroundColorEnabled",
        @"NKSTapGradientLayerEnabled",
        @"NKSTapGradientUseHostView",
        @"NKSHideOriginalTapPopup",
        @"NKSHideOriginalTapPopup26Key",
        @"NKSHideOriginalTapPopup9Key",
        @"NKSHideOrdinaryKeyPressPopup",
        @"NKSPressPopupDynamicGradientEnabled",
        @"NKSDebugBordersEnabled",
        @"NKSPerLetterSkinEnabled",
    ]];
    diKBBoolSet = [NSSet setWithArray:@[
        @"toolbarFillRow",
        @"hideToolbarIconBackground",
        @"isEnableCandidateGradient",
        @"candidateWordPopEnabled",
        @"candidateUsePresetGradient",
        @"candidateUseCustomGradient",
        @"candidateUseFixedColor",
        @"isEnableKeyShadow",
        @"isEnableKeyBorder",
        @"keyDashedBorderEnabled",
        @"isEnableTouchRipple",
        @"touchGlowColorBloom",
        @"keyFireworksEnabled",
        @"keyJellyBounceEnabled",
        @"keyPressScaleEnabled",
        @"keyGlowExpandEnabled",
        @"keyWiggleEnabled",
        @"touchGlowRandomized",
        @"touchGlowBubblesEnabled",
        @"touchGlowRisingBubblesEnabled",
        @"touchGlowBubbleSpreadEnabled",
        @"touchGlowBubbleRandomSize",
        @"touchGlowBubbleRandomColor",
        @"touchGlowFixedColorEnabled",
        @"deleteKeyImplodeEnabled",
        @"hideChineseEnglish",
        @"hideSeparatorLine",
        @"hideSystemKeyBackground",
        @"enableSkinReplace",
        @"isEnableBackgroundColor",
        @"isEnableGenerateCellColor",
        @"perKeyColorsEnabled",
        @"perKeyLabelsEnabled",
        @"lightBackgroundColorEnabled",
        @"darkBackgroundColorEnabled",
        @"keyColorLightNormalEnabled",
        @"keyColorLightPressedEnabled",
        @"keyColorDarkNormalEnabled",
        @"keyColorDarkPressedEnabled",
    ]];
    diKBStringSet = [NSSet setWithArray:@[
        @"skinName", @"skinPath", @"skinTemplateFolder",
        @"lightBackgroundColor", @"darkBackgroundColor",
        @"candidateFixedColor", @"candidateGradientStart", @"candidateGradientEnd",
        @"lightKeyShadowColor", @"darkKeyShadowColor",
        @"lightKeyBorderColor", @"darkKeyBorderColor",
        @"lightKeyDashedBorderColor", @"darkKeyDashedBorderColor",
        @"cellColor", @"touchGlowBubbleColor",
        @"lightKeyNormalColor", @"darkKeyNormalColor",
        @"lightKeyPressedColor", @"darkKeyPressedColor",
    ]];
    diKBNumberSet = [NSSet setWithArray:@[
        @"keyCornerRadius", @"keyboardOuterCornerRadius",
        @"keyShadowAlphaPct", @"keyShadowOpacity", @"keyShadowBlurPt", @"keyShadowRadius",
        @"keyShadowOffsetXPt", @"keyShadowOffsetYPt",
        @"keyShadowOffsetX", @"keyShadowOffsetY",
        @"keyShadowUp", @"keyShadowDown", @"keyShadowLeft", @"keyShadowRight",
        @"lightKeyBorderOpacityPct", @"lightKeyBorderWidth",
        @"darkKeyBorderOpacityPct", @"darkKeyBorderWidth",
        @"lightKeyBorderOpacity", @"darkKeyBorderOpacity",
        @"keyBorderOpacity", @"keyBorderWidth",
        @"keyDashedBorderWidth", @"keyDashedBorderInset",
        @"keyDashedBorderLength", @"keyDashedBorderGap",
        @"touchGlowBubbleSize", @"touchGlowBubbleOpacity", @"touchGlowSizePct",
        @"keyJellyBounceStrengthPct", @"keyPressScaleStrengthPct", @"keyWiggleStrengthPct",
    ]];

    MSHookFunction((void *)CFPreferencesCopyValue,
                   (void *)diHookCopyValue, (void **)&di_orig_copyValue);
    MSHookFunction((void *)CFPreferencesCopyAppValue,
                   (void *)diHookCopyAppValue, (void **)&di_orig_copyAppValue);
    MSHookFunction((void *)CFPreferencesCopyMultiple,
                   (void *)diHookCopyMultiple, (void **)&di_orig_copyMultiple);

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
        diGateChangedCallback, (__bridge CFStringRef)kKBGateChanged, NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);

    // 3.4.0: 找到已加载的 KBBeautify 就立刻挂钩；后续再加载的靠 add_image 回调
    uint32_t imgCount = _dyld_image_count();
    for (uint32_t i = 0; i < imgCount; i++) {
        const char *nm = _dyld_get_image_name(i);
        if (nm && strstr(nm, "KBBeautify")) {
            gGateVerbose = 1;
            const struct mach_header *mh = _dyld_get_image_header(i);
            diInstallKBGetterHook((uintptr_t)mh);
            diGateLog(@"本进程命中 KBBeautify 镜像: %s", nm);
            break;
        }
    }
    _dyld_register_func_for_add_image(diImageAdded);

    // 若总开关处于关闭状态，延迟补发一次重载通知，让原插件按全关重新渲染
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        CFNotificationCenterRef c = CFNotificationCenterGetDarwinNotifyCenter();
        if (diNKSDisabled())
            CFNotificationCenterPostNotification(c, (__bridge CFStringRef)kNKSNotify, NULL, NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        if (diKBDisabled()) {
            CFNotificationCenterPostNotification(c, (__bridge CFStringRef)kKBNotify, NULL, NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if (diKBDisabled())
                    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                        (__bridge CFStringRef)kKBNotify, NULL, NULL,
                        CFNotificationSuspensionBehaviorDeliverImmediately);
            });
        }
    });
}
