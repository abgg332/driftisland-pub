// 3.3.7: 原生键盘 / 微信键盘 的插件总开关彻底关闭门控
//
// 背景:
//   1) 原生键盘 (NativeKeyboardSkin) 的 dylib 里很多 hook 只在部分分支检查 NKSPluginEnabled,
//      NKSLayoutGuard.dylib 更是只认 NKSSkinOverlayEnabled / NKSHideOriginalSkinEnabled /
//      NKSHideSystemKeyBackground 三个功能键(默认 True), 完全不看总开关, 所以总开关关掉后
//      还会隐藏原始键帽/改布局, 表现为"关了还有残留效果"。
//   2) 微信键盘 (KBBeautify) 原本没有插件总开关。
//
// 做法:
//   两个插件都只通过 CFPreferences 读取 com.charlie.nativekeyboardskin / com.yourname.kbbeautify
//   域的偏好(KB 用 CFPreferencesCopyValue/CopyAppValue, 原生键盘用 CFPreferencesCopyMultiple)。
//   本 dylib 在进程内 hook 这三个读取函数:
//     - 总开关开着: 原样返回, 插件行为与原来完全一致;
//     - 总开关关着: 该域下所有布尔开关一律返回 false(缺失的 key 也补 false, 防止插件按
//       硬编码默认 True 走开启分支), 微信键盘的 skinName/skinPath 返回空串。
//   这样两个插件的所有功能开关同时熄灭, 包括 NKSLayoutGuard 依赖的三个键, 不需要改动原
//   版二进制, 也不存在代码签名/重签问题。设置 App 进程跳过, 设置页仍显示真实存储值。
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <substrate.h>
#import <stdlib.h>
#import <dispatch/dispatch.h>
#import <dlfcn.h>
#import <string.h>

static CFPropertyListRef (*di_orig_copyValue)(CFStringRef, CFStringRef, CFStringRef, CFStringRef);
static CFPropertyListRef (*di_orig_copyAppValue)(CFStringRef, CFStringRef);
static CFDictionaryRef (*di_orig_copyMultiple)(CFArrayRef, CFStringRef, CFStringRef, CFStringRef);

static NSSet *diNKSBoolSet;
static NSSet *diKBBoolSet;
static NSSet *diKBStringSet;
static NSSet *diKBOtherSet;

static NSString *const kNKSDomain = @"com.charlie.nativekeyboardskin";
static NSString *const kNKSNotify = @"com.charlie.nativekeyboardskin/preferenceschanged";
static NSString *const kKBDomain  = @"com.yourname.kbbeautify";
static NSString *const kKBGateDomain = @"com.abgg332.driftisland.kbgate";
static NSString *const kKBGateChanged = @"com.abgg332.driftisland.kbgate/changed";
static NSString *const kKBNotify  = @"com.yourname.kbbeautify/reload";

// 3.3.10: 微信键盘总开关状态缓存。原插件把偏好读进内存字典后就不再走 CFPreferences,
// 只压 CFPreferences 无法让"关闭"实时生效。缓存值由 Darwin 通知即时刷新, 供下方
// ObjC 字典读取 hook 使用。
static volatile int gKBDisabledCache = -1;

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

static BOOL diNKSDisabled(void) {
    // 原生键盘总开关默认关闭(与原版 Root.plist 一致)
    return !diReadBool((__bridge CFStringRef)kNKSDomain, CFSTR("NKSPluginEnabled"), NO);
}

static BOOL diKBDisabledRaw(void) {
    // 3.3.9: 总开关存独立域(避免被 KBBeautify 重写自己的偏好文件覆盖), 默认开启
    // 3.3.12: 先 Synchronize, 避免长驻进程内 cfprefsd 缓存拿不到设置页刚写的值
    if (di_orig_copyAppValue) CFPreferencesAppSynchronize((__bridge CFStringRef)kKBGateDomain);
    return !diReadBool((__bridge CFStringRef)kKBGateDomain, CFSTR("KBPluginEnabled"), YES);
}

static BOOL diKBDisabled(void) {
    int c = __atomic_load_n(&gKBDisabledCache, __ATOMIC_ACQUIRE);
    if (c < 0) {
        // 3.3.11: 延迟到首次真正用到时再读偏好, 不在构造器里任何进程都读,
        // 避免 SpringBoard 启动早期重入/卡死。
        c = diKBDisabledRaw() ? 1 : 0;
        __atomic_store_n(&gKBDisabledCache, c, __ATOMIC_RELEASE);
    }
    return c == 1;
}

static void diKBRefreshDisabled(void) {
    int c = diKBDisabledRaw() ? 1 : 0;
    __atomic_store_n(&gKBDisabledCache, c, __ATOMIC_RELEASE);
}

static inline BOOL diKeyIn(CFStringRef key, NSSet *set) {
    return key && set && [set containsObject:(__bridge NSString *)key];
}

static CFPropertyListRef diApplySingle(int kind, CFStringRef key, CFPropertyListRef v) {
    BOOL off = NO;
    if (kind == 1) off = diNKSDisabled();
    else if (kind == 2) off = diKBDisabled();
    if (!off) return v;

    if (diKeyIn(key, kind == 1 ? diNKSBoolSet : diKBBoolSet)) {
        if (v) CFRelease(v);
        return CFRetain(kCFBooleanFalse);
    }
    if (kind == 2 && diKeyIn(key, diKBStringSet)) {
        if (v) CFRelease(v);
        return CFRetain(CFSTR(""));
    }
    // 列表之外未知的布尔键也统一压成 false(总开关关闭=所有功能关闭)
    if (v && CFGetTypeID(v) == CFBooleanGetTypeID()) {
        CFRelease(v);
        return CFRetain(kCFBooleanFalse);
    }
    return v;
}

static CFPropertyListRef diHookCopyValue(CFStringRef key, CFStringRef appID,
                                         CFStringRef userName, CFStringRef hostName) {
    CFPropertyListRef v = di_orig_copyValue(key, appID, userName, hostName);
    int kind = diDomainKind(appID);
    if (kind == 0) return v;
    return diApplySingle(kind, key, v);
}

static CFPropertyListRef diHookCopyAppValue(CFStringRef key, CFStringRef appID) {
    CFPropertyListRef v = di_orig_copyAppValue(key, appID);
    int kind = diDomainKind(appID);
    if (kind == 0) return v;
    return diApplySingle(kind, key, v);
}

static CFDictionaryRef diHookCopyMultiple(CFArrayRef keys, CFStringRef appID,
                                          CFStringRef userName, CFStringRef hostName) {
    CFDictionaryRef d = di_orig_copyMultiple(keys, appID, userName, hostName);
    int kind = diDomainKind(appID);
    if (kind == 0) return d;
    BOOL off = (kind == 1) ? diNKSDisabled() : diKBDisabled();
    if (!off) return d;

    NSSet *boolSet = (kind == 1) ? diNKSBoolSet : diKBBoolSet;
    NSSet *strSet = (kind == 2) ? diKBStringSet : nil;

    CFMutableDictionaryRef m = CFDictionaryCreateMutable(NULL, 0,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    if (!m) return d;

    if (d) {
        CFIndex n = CFDictionaryGetCount(d);
        if (n > 0) {
            const void **klist = (const void **)malloc(sizeof(void *) * (size_t)n);
            const void **vlist = (const void **)malloc(sizeof(void *) * (size_t)n);
            if (klist && vlist) {
                CFDictionaryGetKeysAndValues(d, klist, vlist);
                for (CFIndex i = 0; i < n; i++) {
                    CFStringRef k = (CFStringRef)klist[i];
                    CFPropertyListRef val = (CFPropertyListRef)vlist[i];
                    CFPropertyListRef out = val;
                    if (diKeyIn(k, boolSet)) {
                        out = kCFBooleanFalse;
                    } else if (strSet && diKeyIn(k, strSet)) {
                        out = CFSTR("");
                    } else if (val && CFGetTypeID(val) == CFBooleanGetTypeID()) {
                        out = kCFBooleanFalse;
                    }
                    CFDictionarySetValue(m, klist[i], out);
                }
            }
            if (klist) free(klist);
            if (vlist) free(vlist);
        }
        CFRelease(d);
    }

    // keysToFetch == NULL 时调用方拿的是整个域的快照: 缺失的布尔键补 false,
    // 防止插件对缺失键回退到硬编码默认 True。
    if (keys == NULL) {
        for (NSString *k in boolSet) {
            CFStringRef cfk = (__bridge CFStringRef)k;
            if (!CFDictionaryContainsKey(m, cfk))
                CFDictionarySetValue(m, cfk, kCFBooleanFalse);
        }
        if (strSet) {
            for (NSString *k in strSet) {
                CFStringRef cfk = (__bridge CFStringRef)k;
                if (!CFDictionaryContainsKey(m, cfk))
                    CFDictionarySetValue(m, cfk, CFSTR(""));
            }
        }
    }
    return m;
}


/* ===== 3.3.12: 微信键盘配置读取门控 =====
   3.3.10 的全局 NSDictionary hook 会进入 SpringBoard 且可能递归, 导致安全模式, 已彻底移除。
   3.3.11 只拦 dictionaryWithContentsOfFile:, 实测仍无效 —— 反查 KBBeautify 二进制的 arm64e
   切片后确认: 它并不用 dictionaryWithContentsOfFile:, 而是 dlsym 拿 CFPropertyListCreateWithData /
   CFPropertyListCreateFromXMLData, 先 [NSData dataWithContentsOfFile:] 读
   /var/mobile(或 /var/jb、/var/tmp、插件容器)/.../com.yourname.kbbeautify.plist 再自己解析。
   因此这里只拦「NSData / NSDictionary 读 com.yourname.kbbeautify(.plist) 或 com.yourname.kbskin(.txt)」,
   总开关关闭时返回空数据/空字典 -> 原插件解析不到任何开启项, 回落到默认(全关)。
   只重定向少量类方法, 不枚举类、不触碰全局字典, 不影响其他进程与系统代码。 */
static inline BOOL diIsKBConfigPath(id path) {
    if (!path || ![path isKindOfClass:[NSString class]]) return NO;
    NSString *p = [(NSString *)path lowercaseString];
    if ([p rangeOfString:@"com.yourname.kbbeautify"].location == NSNotFound &&
        [p rangeOfString:@"com.yourname.kbskin"].location == NSNotFound) return NO;
    return [p rangeOfString:@".plist"].location != NSNotFound ||
           [p rangeOfString:@".txt"].location != NSNotFound;
}

static IMP di_prev_dictWithContentsOfFile = NULL;
static IMP di_prev_dictInitWithContentsOfFile = NULL;
static IMP di_prev_dataWithContentsOfFile = NULL;
static IMP di_prev_dataWithContentsOfFileOpts = NULL;
static IMP di_prev_dataInitWithContentsOfFile = NULL;
static IMP di_prev_dataInitWithContentsOfFileOpts = NULL;
static IMP di_prev_fmContentsAtPath = NULL;

static id diHookDictWithContentsOfFile(id self, SEL _cmd, NSString *path) {
    if (diIsKBConfigPath(path) && diKBDisabled()) return @{};
    return ((id (*)(id, SEL, NSString *))di_prev_dictWithContentsOfFile)(self, _cmd, path);
}

static id diHookDictInitWithContentsOfFile(id self, SEL _cmd, NSString *path) {
    if (diIsKBConfigPath(path) && diKBDisabled()) return nil;
    return ((id (*)(id, SEL, NSString *))di_prev_dictInitWithContentsOfFile)(self, _cmd, path);
}

static id diHookDataWithContentsOfFile(id self, SEL _cmd, NSString *path) {
    if (diIsKBConfigPath(path) && diKBDisabled()) return [NSData data];
    return ((id (*)(id, SEL, NSString *))di_prev_dataWithContentsOfFile)(self, _cmd, path);
}

static id diHookDataWithContentsOfFileOpts(id self, SEL _cmd, NSString *path, NSUInteger mask, NSError **err) {
    if (diIsKBConfigPath(path) && diKBDisabled()) return [NSData data];
    return ((id (*)(id, SEL, NSString *, NSUInteger, NSError **))di_prev_dataWithContentsOfFileOpts)(self, _cmd, path, mask, err);
}

static id diHookDataInitWithContentsOfFile(id self, SEL _cmd, NSString *path) {
    if (diIsKBConfigPath(path) && diKBDisabled()) return [[NSData alloc] init];
    return ((id (*)(id, SEL, NSString *))di_prev_dataInitWithContentsOfFile)(self, _cmd, path);
}

static id diHookDataInitWithContentsOfFileOpts(id self, SEL _cmd, NSString *path, NSUInteger mask, NSError **err) {
    if (diIsKBConfigPath(path) && diKBDisabled()) return [[NSData alloc] init];
    return ((id (*)(id, SEL, NSString *, NSUInteger, NSError **))di_prev_dataInitWithContentsOfFileOpts)(self, _cmd, path, mask, err);
}

static id diHookFMContentsAtPath(id self, SEL _cmd, NSString *path) {
    if (diIsKBConfigPath(path) && diKBDisabled()) return [NSData data];
    return ((id (*)(id, SEL, NSString *))di_prev_fmContentsAtPath)(self, _cmd, path);
}

static void diInstallSnapshotHooks(void) {
    Method m;
    m = class_getClassMethod([NSDictionary class], @selector(dictionaryWithContentsOfFile:));
    if (m) di_prev_dictWithContentsOfFile = method_setImplementation(m, (IMP)diHookDictWithContentsOfFile);
    m = class_getInstanceMethod([NSDictionary class], @selector(initWithContentsOfFile:));
    if (m) di_prev_dictInitWithContentsOfFile = method_setImplementation(m, (IMP)diHookDictInitWithContentsOfFile);

    m = class_getClassMethod([NSData class], @selector(dataWithContentsOfFile:));
    if (m) di_prev_dataWithContentsOfFile = method_setImplementation(m, (IMP)diHookDataWithContentsOfFile);
    m = class_getClassMethod([NSData class], @selector(dataWithContentsOfFile:options:error:));
    if (m) di_prev_dataWithContentsOfFileOpts = method_setImplementation(m, (IMP)diHookDataWithContentsOfFileOpts);
    m = class_getInstanceMethod([NSData class], @selector(initWithContentsOfFile:));
    if (m) di_prev_dataInitWithContentsOfFile = method_setImplementation(m, (IMP)diHookDataInitWithContentsOfFile);
    m = class_getInstanceMethod([NSData class], @selector(initWithContentsOfFile:options:error:));
    if (m) di_prev_dataInitWithContentsOfFileOpts = method_setImplementation(m, (IMP)diHookDataInitWithContentsOfFileOpts);
    m = class_getInstanceMethod([NSFileManager class], @selector(contentsAtPath:));
    if (m) di_prev_fmContentsAtPath = method_setImplementation(m, (IMP)diHookFMContentsAtPath);
}

static void diGateChangedCallback(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    diKBRefreshDisabled();
    // 关闭瞬间补发原插件的重载通知(延迟两次), 让已渲染的键盘立即按"全关"重刷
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
    diKBOtherSet = [NSSet setWithArray:@[
        @"keyCornerRadius",
        @"keyboardOuterCornerRadius",
        @"lightBackgroundColor",
        @"darkBackgroundColor",
        @"candidateFixedColor",
        @"candidateGradientStart",
        @"candidateGradientEnd",
        @"lightKeyShadowColor",
        @"darkKeyShadowColor",
        @"keyShadowAlphaPct",
        @"keyShadowBlurPt",
        @"keyShadowOffsetXPt",
        @"keyShadowOffsetYPt",
        @"keyShadowRadius",
        @"keyShadowOpacity",
        @"keyShadowOffsetX",
        @"keyShadowOffsetY",
        @"keyShadowUp",
        @"keyShadowDown",
        @"keyShadowLeft",
        @"keyShadowRight",
        @"lightKeyBorderColor",
        @"darkKeyBorderColor",
        @"lightKeyBorderOpacityPct",
        @"lightKeyBorderWidth",
        @"darkKeyBorderOpacityPct",
        @"darkKeyBorderWidth",
        @"keyDashedBorderWidth",
        @"keyDashedBorderInset",
        @"keyDashedBorderLength",
        @"keyDashedBorderGap",
        @"lightKeyDashedBorderColor",
        @"darkKeyDashedBorderColor",
        @"cellColor",
        @"touchGlowBubbleSize",
        @"touchGlowBubbleOpacity",
        @"touchGlowBubbleColor",
        @"touchGlowSizePct",
        @"touchGlowBubbleOpacity",
        @"perKeyColors",
        @"perKeyLabels",
        @"kbShadowSlidersV2",
    ]];
    diKBStringSet = [NSSet setWithArray:@[ @"skinName", @"skinPath" ]];

    MSHookFunction((void *)CFPreferencesCopyValue,
                   (void *)diHookCopyValue, (void **)&di_orig_copyValue);
    MSHookFunction((void *)CFPreferencesCopyAppValue,
                   (void *)diHookCopyAppValue, (void **)&di_orig_copyAppValue);
    MSHookFunction((void *)CFPreferencesCopyMultiple,
                   (void *)diHookCopyMultiple, (void **)&di_orig_copyMultiple);
    if (!di_orig_copyValue || !di_orig_copyAppValue || !di_orig_copyMultiple) return;

    // 3.3.11: 订阅总开关变化 + 仅拦截原插件偏好快照文件读取
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
        diGateChangedCallback, (__bridge CFStringRef)kKBGateChanged, NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
    diInstallSnapshotHooks();

    // 总开关处于关闭状态时: 本插件的 hook 可能比原插件构造器晚一行执行(首帧可能已读到旧值),
    // 延迟补发一次重载通知, 让原插件再按"全 false"的配置刷新一遍。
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
