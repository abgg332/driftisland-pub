// 3.5.0 起：DIMasterGate 只负责「原生键盘」总开关门控。
// 微信键盘已从 3.5.0 起 100% 保真移植作者源码编译的「键盘美化 1.34 隐根」完整版：
//   - KBBeautify.dylib + KBBeautify.plist 按原版 Filter(com.apple.UIKit) 正常注入
//   - 总开关 kbMasterEnabled 由插件自身实现（关闭后皮肤与全部美化即时失效）
//   - 本文件不再 hook 微信键盘域、不再 dlopen/改名载荷、不再结束键盘进程。
// 原生键盘：未写入 NKSPluginEnabled 时视为开启，显式关闭才拦截其偏好读取。
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <substrate.h>
#import <stdlib.h>
#import <stdarg.h>
#import <dispatch/dispatch.h>
#import <string.h>
#import <unistd.h>
#import <fcntl.h>
#import <time.h>

static CFPropertyListRef (*di_orig_copyValue)(CFStringRef, CFStringRef, CFStringRef, CFStringRef);
static CFPropertyListRef (*di_orig_copyAppValue)(CFStringRef, CFStringRef);
static CFDictionaryRef (*di_orig_copyMultiple)(CFArrayRef, CFStringRef, CFStringRef, CFStringRef);

static NSSet *diNKSBoolSet;

static NSString *const kNKSDomain = @"com.charlie.nativekeyboardskin";
static NSString *const kNKSNotify = @"com.charlie.nativekeyboardskin/preferenceschanged";

static void diGateLog(NSString *fmt, ...) {
    static volatile int budget = 40;
    if (budget-- <= 0) return;
    va_list ap; va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSString *line = [NSString stringWithFormat:@"[%ld] [原生键盘门控] %@\n", (long)time(NULL), msg];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    int fd = open("/var/mobile/灵动岛/driftisland.log", O_WRONLY | O_APPEND | O_CREAT, 0644);
    if (fd >= 0) {
        ssize_t wr = write(fd, data.bytes, data.length);
        (void)wr;
        close(fd);
    }
}

static BOOL diNKSDisabled(void) {
    if (!di_orig_copyAppValue) return NO;
    CFPropertyListRef v = di_orig_copyAppValue(CFSTR("NKSPluginEnabled"),
                                                (__bridge CFStringRef)kNKSDomain);
    BOOL r = YES; /* 未写入视为开启 */
    if (v) {
        CFTypeID t = CFGetTypeID(v);
        if (t == CFBooleanGetTypeID()) r = CFBooleanGetValue((CFBooleanRef)v);
        else if (t == CFNumberGetTypeID()) {
            int iv = 0;
            if (CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, &iv)) r = (iv != 0);
        }
        CFRelease(v);
    }
    return !r;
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

static BOOL diIsNKSDomain(CFStringRef appID) {
    return appID && CFEqual(appID, (__bridge CFStringRef)kNKSDomain);
}

static CFPropertyListRef diSanitizeNKValue(CFStringRef key, CFPropertyListRef v) {
    if (key && CFGetTypeID(key) == CFStringGetTypeID() &&
        diNKSBoolSet && [diNKSBoolSet containsObject:(__bridge NSString *)key]) {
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
    if (!diIsNKSDomain(appID) || !diNKSDisabled()) return v;
    return diSanitizeNKValue(key, v);
}

static CFPropertyListRef diHookCopyAppValue(CFStringRef key, CFStringRef appID) {
    CFPropertyListRef v = di_orig_copyAppValue(key, appID);
    if (!diIsNKSDomain(appID) || !diNKSDisabled()) return v;
    return diSanitizeNKValue(key, v);
}

static CFDictionaryRef diHookCopyMultiple(CFArrayRef keys, CFStringRef appID,
                                          CFStringRef userName, CFStringRef hostName) {
    CFDictionaryRef d = di_orig_copyMultiple(keys, appID, userName, hostName);
    if (!diIsNKSDomain(appID) || !diNKSDisabled()) return d;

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
    if (keys == NULL) {
        for (NSString *k in diNKSBoolSet) {
            CFStringRef cfk = (__bridge CFStringRef)k;
            if (!CFDictionaryContainsKey(m, cfk))
                CFDictionarySetValue(m, cfk, kCFBooleanFalse);
        }
    }
    return m;
}

__attribute__((constructor))
static void diMasterGateInit(void) {
    // 设置 App 里不拦截: 设置页按真实存储值显示开关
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

    MSHookFunction((void *)CFPreferencesCopyValue,
                   (void *)diHookCopyValue, (void **)&di_orig_copyValue);
    MSHookFunction((void *)CFPreferencesCopyAppValue,
                   (void *)diHookCopyAppValue, (void **)&di_orig_copyAppValue);
    MSHookFunction((void *)CFPreferencesCopyMultiple,
                   (void *)diHookCopyMultiple, (void **)&di_orig_copyMultiple);

    // 原生键盘: 若总开关处于关闭状态, 延迟补发一次重载通知
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (diNKSDisabled()) {
            diGateLog(@"原生键盘总开关=关, 补发重载通知");
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                (__bridge CFStringRef)kNKSNotify, NULL, NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately);
        }
    });
}
