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
    return !diReadBool((__bridge CFStringRef)kKBGateDomain, CFSTR("KBPluginEnabled"), YES);
}

static BOOL diKBDisabled(void) {
    int c = __atomic_load_n(&gKBDisabledCache, __ATOMIC_ACQUIRE);
    if (c < 0) {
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


/* ===== 3.3.10: 微信键盘内存配置字典门控 =====
   KBBeautify 启动时把 com.yourname.kbbeautify 的偏好读进自己的 NSMutableDictionary 缓存,
   之后绘制/按键都走 -objectForKey:。只 hook CFPreferences 只能拦住首次读取, 开关关闭后
   内存里仍是旧的 true, 表现为"关了还有特效/功能仍生效"。
   这里在总开关关闭时, 直接拦截 NSDictionary / NSMutableDictionary(含类簇子类) 的
   objectForKey: / objectForKeyedSubscript:, 对微信键盘自己的配置键返回 false/空串,
   相当于插件没读到任何开启项; 总开关打开时原样放行, 不影响任何其他代码。 */
typedef struct {
    Class cls;
    SEL sel;
    IMP orig;
} DIHookEntry;

static DIHookEntry gDictHookEntries[96];
static int gDictHookCount = 0;

static IMP diFindDictOrig(Class cls, SEL sel) {
    for (Class c = cls; c; c = class_getSuperclass(c)) {
        for (int i = 0; i < gDictHookCount; i++) {
            if (gDictHookEntries[i].cls == c && sel_isEqual(gDictHookEntries[i].sel, sel))
                return gDictHookEntries[i].orig;
        }
    }
    return NULL;
}

typedef struct { void *retAddr; int isKB; } DICallerCache;
static DICallerCache gCallerCache[32];

static BOOL diCallerIsKB(void *retAddr) {
    if (!retAddr) return NO;
    for (int i = 0; i < 32; i++) {
        if (gCallerCache[i].retAddr == retAddr) return gCallerCache[i].isKB == 1;
    }
    int isKB = 0;
    Dl_info info;
    if (dladdr(retAddr, &info) && info.dli_fname && strstr(info.dli_fname, "KBBeautify")) isKB = 1;
    for (int i = 0; i < 32; i++) {
        if (!gCallerCache[i].retAddr) {
            gCallerCache[i].retAddr = retAddr;
            gCallerCache[i].isKB = isKB;
            break;
        }
    }
    return isKB == 1;
}

static id diDictSanitize(id key, id origResult, void *retAddr) {
    if (!key || ![key isKindOfClass:[NSString class]]) return origResult;
    CFStringRef cfk = (__bridge CFStringRef)key;
    if (diKeyIn(cfk, diKBBoolSet)) {
        return (id)kCFBooleanFalse;
    }
    if (diKeyIn(cfk, diKBStringSet)) return @"";
    /* 数值/颜色等外观参数: 仅对 KBBeautify 自己的配置键生效, 当作没有偏好(返回 nil),
       等价于全新安装, 圆角/阴影/描边等不依赖布尔开关的参数也一并失效。 */
    if (diKeyIn(cfk, diKBOtherSet) && diCallerIsKB(retAddr)) return nil;
    return origResult;
}

static id diHookObjectForKey(id self, SEL _cmd, id key) {
    IMP orig = diFindDictOrig(object_getClass(self), _cmd);
    id r = orig ? ((id (*)(id, SEL, id))orig)(self, _cmd, key) : nil;
    if (diKBDisabled()) return diDictSanitize(key, r, __builtin_return_address(0));
    return r;
}

static id diHookObjectForKeyedSubscript(id self, SEL _cmd, id key) {
    IMP orig = diFindDictOrig(object_getClass(self), _cmd);
    id r = orig ? ((id (*)(id, SEL, id))orig)(self, _cmd, key) : nil;
    if (diKBDisabled()) return diDictSanitize(key, r, __builtin_return_address(0));
    return r;
}

static void diInstallDictHooks(void) {
    static SEL sels[2];
    sels[0] = @selector(objectForKey:);
    sels[1] = @selector(objectForKeyedSubscript:);

    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return;
    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
    if (!classes) return;
    count = objc_getClassList(classes, count);

    Class root1 = [NSDictionary class];
    Class root2 = [NSMutableDictionary class];
    for (int i = 0; i < count; i++) {
        Class cls = classes[i];
        BOOL isDict = NO;
        for (Class c = cls; c; c = class_getSuperclass(c)) {
            if (c == root1 || c == root2) { isDict = YES; break; }
        }
        if (!isDict) continue;
        for (int s = 0; s < 2; s++) {
            unsigned int mcount = 0;
            Method *list = class_copyMethodList(cls, &mcount);
            Method target = NULL;
            for (unsigned int m = 0; m < mcount; m++) {
                if (sel_isEqual(method_getName(list[m]), sels[s])) { target = list[m]; break; }
            }
            if (list) free(list);
            if (!target) continue;
            IMP orig = method_getImplementation(target);
            // 跳过已经是我们自己 hook 的情况
            if (s == 0 && orig == (IMP)diHookObjectForKey) continue;
            if (s == 1 && orig == (IMP)diHookObjectForKeyedSubscript) continue;
            if (gDictHookCount >= 96) break;
            gDictHookEntries[gDictHookCount].cls = cls;
            gDictHookEntries[gDictHookCount].sel = sels[s];
            gDictHookEntries[gDictHookCount].orig = orig;
            gDictHookCount++;
            method_setImplementation(target,
                s == 0 ? (IMP)diHookObjectForKey : (IMP)diHookObjectForKeyedSubscript);
        }
    }
    free(classes);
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

    // 3.3.10: 订阅总开关变化 + 拦截微信键盘内存配置字典, 让关闭实时生效
    diKBRefreshDisabled();
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
        diGateChangedCallback, (__bridge CFStringRef)kKBGateChanged, NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
    diInstallDictHooks();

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
