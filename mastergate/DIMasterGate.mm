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
#import <signal.h>
#import <ctype.h>
#import <sys/sysctl.h>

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
static const char *kKBGatePaths[] = {
    "/var/mobile/灵动岛/kbgate",
    "/var/tmp/com.abgg332.driftisland.kbgate",
    "/var/mobile/Library/Preferences/com.abgg332.driftisland.kbgate.txt",
};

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
    for (unsigned i = 0; i < sizeof(kKBGatePaths)/sizeof(kKBGatePaths[0]); i++) {
        if (diReadSmallFile(kKBGatePaths[i], buf, sizeof(buf)) > 0) {
            if (buf[0] == '0') return YES;
            if (buf[0] == '1') return NO;
        }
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

/* ---------------- 微信键盘载荷按总开关动态加载 ---------------- */

// 3.4.1: 「关闭 = 等同于没装这个插件」。
// 不再去拦截 KBBeautify 的偏好读取（它会绕过拦截直接读 kbskin 文件/缓存，导致皮肤仍生效），
// 而是把 KBBeautify 本体改名为 KBBeautifyPayload.dylib（不再带注入 Filter 让 Substrate 自动加载），
// 由本门控在进程内按总开关状态决定是否 dlopen：
//   - 开：dlopen 载荷，原插件全部 hook/皮肤照常生效（100% 原版行为）。
//   - 关：完全不加载，进程里根本没有这个插件，等于没安装。
// 总开关在设置页切换时发 Darwin 通知：
//   - 切到开：已存活进程内立即 dlopen 载荷并触发重载通知，立即生效。
//   - 切到关：若当前是微信键盘扩展进程且已加载载荷，则主动退出该扩展进程，系统下次弹出键盘时
//     会重新拉起一个不加载载荷的新进程；效果立刻消失。

static const char *kKBPayloadName = "KBBeautifyPayload.dylib";

static void *gKBPayloadHandle = NULL;
static volatile int gKBPayloadLoadAttempted = 0;

static BOOL diIsAppExtension(void) {
    NSBundle *mb = [NSBundle mainBundle];
    NSString *path = mb.bundlePath.lowercaseString ?: @"";
    if ([path containsString:@".appex"]) return YES;
    id ext = mb.infoDictionary[@"NSExtension"];
    if (ext) return YES;
    return NO;
}

static BOOL diIsKeyboardHost(void) {
    NSBundle *mb = [NSBundle mainBundle];
    NSDictionary *info = mb.infoDictionary;
    id ext = info[@"NSExtension"];
    if ([ext isKindOfClass:[NSDictionary class]]) {
        id pt = ((NSDictionary *)ext)[@"NSExtensionPointIdentifier"];
        if ([pt isKindOfClass:[NSString class]] &&
            [(NSString *)pt rangeOfString:@"keyboard" options:NSCaseInsensitiveSearch].location != NSNotFound)
            return YES;
    }
    NSString *bid = mb.bundleIdentifier.lowercaseString ?: @"";
    if ([bid containsString:@"keyboard"] || [bid containsString:@"wxkb"] || [bid containsString:@"kbskin"]) return YES;
    const char *pn = getprogname();
    if (pn) {
        NSString *pr = [[NSString stringWithUTF8String:pn] lowercaseString] ?: @"";
        if ([pr containsString:@"keyboard"] || [pr containsString:@"wxkb"]) return YES;
    }
    return NO;
}

static BOOL diShouldHostKBPayload(void) {
    return diIsKeyboardHost() || diIsAppExtension();
}

static BOOL diIsSpringBoardProc(void) {
    NSString *bid = [NSBundle mainBundle].bundleIdentifier.lowercaseString ?: @"";
    if ([bid containsString:@"springboard"]) return YES;
    const char *pn = getprogname();
    if (pn && strcasecmp(pn, "SpringBoard") == 0) return YES;
    return NO;
}

// 3.4.3: 通知接口不可靠/旧进程还在跑旧代码时, 直接从进程表结束所有键盘扩展进程,
// 下次弹出键盘必然是新进程: 开=加载载荷, 关=不加载, 彻底解决"旧进程残留导致开关无效"。
static int diKillKeyboardExtensionProcesses(void) {
    int killed = 0;
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t len = 0;
    if (sysctl(mib, 4, NULL, &len, NULL, 0) < 0 || len == 0) return 0;
    struct kinfo_proc *procs = (struct kinfo_proc *)malloc(len + sizeof(struct kinfo_proc));
    if (!procs) return 0;
    if (sysctl(mib, 4, procs, &len, NULL, 0) == 0) {
        int (*pidpath)(int, char *, uint32_t) =
            (int (*)(int, char *, uint32_t))dlsym(RTLD_DEFAULT, "proc_pidpath");
        pid_t self = getpid();
        int n = (int)(len / sizeof(struct kinfo_proc));
        for (int i = 0; i < n; i++) {
            pid_t pid = procs[i].kp_proc.p_pid;
            if (pid <= 1 || pid == self) continue;
            char comm[32] = {0};
            strncpy(comm, procs[i].kp_proc.p_comm, sizeof(comm) - 1);
            for (char *q = comm; *q; q++) *q = (char)tolower((unsigned char)*q);
            BOOL hit = (strstr(comm, "keyboard") || strstr(comm, "wxkb") ||
                        strstr(comm, "wetype") || strstr(comm, "kbext") ||
                        strstr(comm, "kbskin") || strstr(comm, "input"));
            if (!hit && pidpath) {
                char path[1024] = {0};
                if (pidpath(pid, path, sizeof(path)) > 0) {
                    char low[1024] = {0};
                    size_t pl = strlen(path);
                    if (pl >= sizeof(low)) pl = sizeof(low) - 1;
                    for (size_t k = 0; k < pl; k++) low[k] = (char)tolower((unsigned char)path[k]);
                    if (strstr(low, ".appex") && !strstr(low, "/system/") &&
                        (strstr(low, "keyboard") || strstr(low, "wxkb") || strstr(low, "wetype") ||
                         strstr(low, "weixin") || strstr(low, "wechat") || strstr(low, "tencent") ||
                         strstr(low, "input")))
                        hit = YES;
                }
            }
            if (hit) { kill(pid, SIGKILL); killed++; }
        }
    }
    free(procs);
    return killed;
}

// 3.4.2: 清理旧版由 Substrate 按 Filter 自动注入的 KBBeautify(只删旧文件, 不碰我们的 Payload)
static void diCleanupLegacyKBInject(void) {
    static volatile int done = 0;
    if (__atomic_exchange_n(&done, 1, __ATOMIC_ACQ_REL) != 0) return;
    NSArray<NSString *> *dirs = @[
        @"/usr/lib/TweakInject",
        @"/var/jb/usr/lib/TweakInject",
        @"/Library/MobileSubstrate/DynamicLibraries",
        @"/var/jb/Library/MobileSubstrate/DynamicLibraries",
    ];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *d in dirs) {
        for (NSString *f in @[@"KBBeautify.plist", @"KBBeautify.dylib"]) {
            NSString *p = [d stringByAppendingPathComponent:f];
            if ([fm fileExistsAtPath:p]) {
                NSError *err = nil;
                if ([fm removeItemAtPath:p error:&err]) {
                    gGateVerbose = 1;
                    diGateLog(@"已清理旧版自动注入文件 %@", p);
                }
            }
        }
    }
}


/* ---------------- 3.4.5: 跨沙盒诊断 (写 CFPreferences, SpringBoard 汇总进 driftisland.log) ------- */
static const NSString *kKBDiagDomain = @"com.abgg332.driftisland.kbdiag";
static void diCFDiag(NSString *msg) {
    static int seq = 0;
    NSString *key = [NSString stringWithFormat:@"d_%ld_%d", (long)getpid(), seq++];
    NSString *val = [NSString stringWithFormat:@"[%ld] p=%s %@", (long)time(NULL), getprogname() ?: "?", msg];
    CFPreferencesSetValue((__bridge CFStringRef)key, (__bridge CFStringRef)val,
                          (__bridge CFStringRef)kKBDiagDomain,
                          kCFPreferencesAnyUser, kCFPreferencesAnyHost);
    CFPreferencesSetValue((__bridge CFStringRef)key, (__bridge CFStringRef)val,
                          (__bridge CFStringRef)kKBDiagDomain,
                          kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSynchronize((__bridge CFStringRef)kKBDiagDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
}

static void diCFDiagDrain(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kKBDiagDomain);
    CFArrayRef keys = CFPreferencesCopyKeyList((__bridge CFStringRef)kKBDiagDomain,
                                               kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (!keys) return;
    NSMutableArray *lines = [NSMutableArray array];
    CFIndex n = CFArrayGetCount(keys);
    for (CFIndex i = 0; i < n; i++) {
        CFStringRef k = (CFStringRef)CFArrayGetValueAtIndex(keys, i);
        CFPropertyListRef v = CFPreferencesCopyAppValue(k, (__bridge CFStringRef)kKBDiagDomain);
        if (v && CFGetTypeID(v) == CFStringGetTypeID()) [lines addObject:(__bridge NSString *)v];
        if (v) CFRelease(v);
        CFPreferencesSetValue(k, NULL, (__bridge CFStringRef)kKBDiagDomain,
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    }
    CFRelease(keys);
    if (!lines.count) return;
    NSMutableString *out = [NSMutableString string];
    for (NSString *l in lines) [out appendFormat:@"[门控诊断] %@\n", l];
    NSData *d = [out dataUsingEncoding:NSUTF8StringEncoding];
    int fd = open("/var/mobile/灵动岛/driftisland.log", O_WRONLY | O_APPEND | O_CREAT, 0644);
    if (fd >= 0) { ssize_t wr = write(fd, d.bytes, d.length); (void)wr; close(fd); }
    int fd2 = open("/var/tmp/diriftisland_gate.log", O_WRONLY | O_APPEND | O_CREAT, 0644);
    if (fd2 >= 0) { ssize_t wr = write(fd2, d.bytes, d.length); (void)wr; close(fd2); }
}

/* 3.4.5: 把「微信键盘载荷 dylib」从磁盘上改名来硬禁用:
   开关关 -> KBBeautifyPayload.dylib 改名为 .off, 任何进程 dlopen 都必然失败(不受沙盒读不到状态影响);
   开关开 -> 改回来。由 SpringBoard / 设置页执行(以 mobile 身份, 对 jbroot 下的 TweakInject 目录一般可写)。 */
static NSArray<NSString *> *diKBTweakDirs(void) {
    NSMutableArray *dirs = [NSMutableArray array];
    Dl_info info;
    if (dladdr((void *)&diKBTweakDirs, &info) && info.dli_fname && info.dli_fname[0]) {
        NSString *dir = [[NSString stringWithUTF8String:info.dli_fname] stringByDeletingLastPathComponent];
        if (dir.length) [dirs addObject:dir];
    }
    NSArray *extra = @[
        @"/var/jb/usr/lib/TweakInject",
        @"/usr/lib/TweakInject",
        @"/var/jb/Library/MobileSubstrate/DynamicLibraries",
        @"/Library/MobileSubstrate/DynamicLibraries",
    ];
    for (NSString *e in extra) if (![dirs containsObject:e]) [dirs addObject:e];
    // jbroot 通配
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *base = @"/var/containers/Bundle/Application";
    for (NSString *sub in [fm contentsOfDirectoryAtPath:base error:NULL]) {
        if (![sub hasPrefix:@".jbroot"]) continue;
        NSArray *tail = @[@"usr/lib/TweakInject", @"Library/MobileSubstrate/DynamicLibraries"];
        for (NSString *t in tail) {
            NSString *d = [[base stringByAppendingPathComponent:sub] stringByAppendingPathComponent:t];
            if (![dirs containsObject:d]) [dirs addObject:d];
        }
    }
    return dirs;
}

static void diKBSetPayloadAvailable(BOOL available) {
    NSFileManager *fm = [NSFileManager defaultManager];
    const char *onName = "KBBeautifyPayload.dylib";
    const char *offName = "KBBeautifyPayload.dylib.off";
    for (NSString *dir in diKBTweakDirs()) {
        NSString *onPath = [dir stringByAppendingPathComponent:[NSString stringWithUTF8String:onName]];
        NSString *offPath = [dir stringByAppendingPathComponent:[NSString stringWithUTF8String:offName]];
        BOOL onExists = [fm fileExistsAtPath:onPath];
        BOOL offExists = [fm fileExistsAtPath:offPath];
        NSError *err = nil;
        if (available) {
            if (onExists && offExists) [fm removeItemAtPath:offPath error:NULL];
            if (!onExists && offExists) {
                if (![fm moveItemAtPath:offPath toPath:onPath error:&err]) {
                    gGateVerbose = 1;
                    diGateLog(@"恢复载荷失败 %@ err=%@", onPath, err.localizedDescription);
                } else {
                    gGateVerbose = 1;
                    diGateLog(@"总开关=开, 已恢复微信键盘载荷 %@", onPath);
                }
            }
        } else {
            if (onExists) {
                if (offExists) [fm removeItemAtPath:offPath error:NULL];
                if (![fm moveItemAtPath:onPath toPath:offPath error:&err]) {
                    gGateVerbose = 1;
                    diGateLog(@"禁用载荷(改名)失败 %@ err=%@", onPath, err.localizedDescription);
                } else {
                    gGateVerbose = 1;
                    diGateLog(@"总开关=关, 已改名禁用微信键盘载荷 %@", onPath);
                }
            }
        }
    }
}

static void diKBLoadPayloadIfEnabled(void);

static NSString *diKBPayloadPath(void) {
    Dl_info info;
    if (dladdr((void *)&diKBLoadPayloadIfEnabled, &info) && info.dli_fname && info.dli_fname[0]) {
        NSString *selfPath = [NSString stringWithUTF8String:info.dli_fname];
        NSString *dir = selfPath.stringByDeletingLastPathComponent;
        if (dir.length) {
            // 不先做 fileExists 检查: 键盘扩展沙盒可能限制 stat, 直接交给 dlopen 判断
            return [dir stringByAppendingPathComponent:[NSString stringWithUTF8String:kKBPayloadName]];
        }
    }
    NSArray<NSString *> *cands = @[
        [@"/var/jb/Library/MobileSubstrate/DynamicLibraries" stringByAppendingPathComponent:[NSString stringWithUTF8String:kKBPayloadName]],
        [@"/Library/MobileSubstrate/DynamicLibraries" stringByAppendingPathComponent:[NSString stringWithUTF8String:kKBPayloadName]],
    ];
    for (NSString *p in cands) {
        if ([[NSFileManager defaultManager] fileExistsAtPath:p]) return p;
    }
    return nil;
}

static void diKBLoadPayloadIfEnabled(void) {
    if (gKBPayloadHandle) return;
    if (diIsSpringBoardProc()) return;   // SpringBoard 不需要这个插件
    if (diKBDisabled()) return;
    __atomic_store_n(&gKBPayloadLoadAttempted, 1, __ATOMIC_RELEASE);
    NSString *path = diKBPayloadPath();
    if (!path) {
        gGateVerbose = 1;
        diGateLog(@"找不到微信键盘载荷 %s", kKBPayloadName);
        return;
    }
    void *h = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
    if (!h) {
        const char *err = dlerror();
        h = dlopen(path.fileSystemRepresentation, RTLD_LAZY | RTLD_GLOBAL);
        if (!h) {
            gGateVerbose = 1;
            diGateLog(@"微信键盘载荷加载失败 %@ err=%s", path, err ? err : "?");
            return;
        }
    }
    gKBPayloadHandle = h;
    gGateVerbose = 1;
    diGateLog(@"微信键盘载荷已加载 %@ (总开关=开)", path);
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
    dispatch_async(dispatch_get_main_queue(), ^{
        diKBRefreshDisabled();
        if (diIsSpringBoardProc()) {
            diKBSetPayloadAvailable(!diKBDisabled());
            int k = diKillKeyboardExtensionProcesses();
            diGateLog(@"总开关=%@, SpringBoard 结束键盘扩展进程 %d 个", diKBDisabled() ? @"关" : @"开", k);
        }
        if (!diKBDisabled()) {
            // 切到开: 若本进程还没加载载荷, 立即加载 → 插件马上生效
            if (!gKBPayloadHandle) {
                diKBLoadPayloadIfEnabled();
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    if (!diKBDisabled())
                        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                            (__bridge CFStringRef)kKBNotify, NULL, NULL,
                            CFNotificationSuspensionBehaviorDeliverImmediately);
                });
            }
        } else {
            // 切到关: 键盘扩展进程里若已加载载荷, 直接退出进程; 下次弹出键盘会重新拉起
            // 一个不加载载荷的干净进程 → 等价于没装这个插件。
            if (gKBPayloadHandle) {
                diGateLog(@"总开关已关闭, 本进程已加载载荷, 退出进程以彻底停用微信键盘插件 (prog=%s)", getprogname() ?: "?");
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    _exit(0);
                });
            }
        }
    });
}

__attribute__((constructor))
static void diMasterGateInit(void) {
    // 设置 App 里不拦截: 设置页仍按真实存储值显示各个开关
    diCleanupLegacyKBInject();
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

    // 3.4.3: 按总开关状态决定是否加载微信键盘载荷(除 SpringBoard/设置外所有进程)
    BOOL kbHost = diShouldHostKBPayload();
    if (diIsSpringBoardProc()) {
        gGateVerbose = 1;
        BOOL off = diKBDisabled();
        diKBSetPayloadAvailable(!off);
        if (off) {
            int k = diKillKeyboardExtensionProcesses();
            diGateLog(@"SpringBoard 启动时总开关=关, 结束键盘扩展进程 %d 个", k);
        }
    }
    // 3.4.4: 除 SpringBoard/设置外, 每个进程都记录一次身份与读取到的门控状态,
    // 便于确认键盘扩展进程到底是谁、读到的是开还是关(此前因 host 判定失败导致这些日志全丢失)。
    if (!diIsSpringBoardProc()) {
        gGateVerbose = 1;
        NSBundle *mb = [NSBundle mainBundle];
        id ext = mb.infoDictionary[@"NSExtension"];
        id pt = [ext isKindOfClass:[NSDictionary class]] ? ((NSDictionary *)ext)[@"NSExtensionPointIdentifier"] : nil;
        diGateLog(@"门控初始化: 状态=%@ prog=%s bid=%@ ext=%@ path=%@",
                  diKBDisabled() ? @"关(不加载插件)" : @"开",
                  getprogname() ?: "?", mb.bundleIdentifier ?: @"?", pt ?: @"-", mb.bundlePath ?: @"-");
        if (kbHost) {
            // 检查是否还有旧版自动注入的 KBBeautify 残留在本进程
            uint32_t imgCount = _dyld_image_count();
            for (uint32_t i = 0; i < imgCount; i++) {
                const char *nm = _dyld_get_image_name(i);
                if (nm && strstr(nm, "KBBeautify") && !strstr(nm, "Payload")) {
                    diGateLog(@"警告: 检测到旧版自动注入的 KBBeautify 仍在加载: %s", nm);
                    break;
                }
            }
        }
        if (diKBDisabled())
            diGateLog(@"总开关=关, 本进程不加载微信键盘载荷");
        diCFDiag([NSString stringWithFormat:@"init state=%@ prog=%s bid=%@ path=%@",
                  diKBDisabled() ? @"OFF" : @"ON", getprogname() ?: "?",
                  mb.bundleIdentifier ?: @"?", mb.bundlePath ?: @"?"]);
    }
    diKBLoadPayloadIfEnabled();

    // 3.4.4: 轮询兜底。Darwin 通知在 RootHide 沙盒下可能丢失; 已加载载荷的进程
    // 一旦发现总开关变为关闭就立即退出自己(不再依赖不可靠的 host 判定),
    // 下次弹出键盘必然是干净的新进程(不加载载荷)。
    if (!diIsSpringBoardProc()) {
        dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        if (t) {
            dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                                      (uint64_t)(0.4 * NSEC_PER_SEC), (uint64_t)(0.1 * NSEC_PER_SEC));
            dispatch_source_set_event_handler(t, ^{
                if (gKBPayloadHandle && diKBDisabled()) {
                    diGateLog(@"轮询: 总开关=关, 本进程已加载载荷, 退出进程以停用微信键盘插件 (prog=%s)", getprogname() ?: "?");
                    diCFDiag(@"poll-off exit self (payload was loaded)");
                    _exit(0);
                }
                // 检测本进程是否被old版/残留 KBBeautify 自动注入: 只记一次
                static volatile int residualLogged = 0;
                if (__atomic_exchange_n(&residualLogged, 1, __ATOMIC_ACQ_REL) == 0) {
                    uint32_t n = _dyld_image_count();
                    for (uint32_t i = 0; i < n; i++) {
                        const char *nm = _dyld_get_image_name(i);
                        if (nm && strstr(nm, "KBBeautify") && !strstr(nm, "Payload")) {
                            diCFDiag([NSString stringWithFormat:@"RESIDUAL IMAGE %s", nm]);
                            break;
                        }
                    }
                }
            });
            dispatch_resume(t);
        }
    } else {
        // SpringBoard: 总开关关闭期间持续清理键盘扩展进程, 防止旧进程残留
        dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        if (t) {
            dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                                      (uint64_t)(2.0 * NSEC_PER_SEC), (uint64_t)(0.2 * NSEC_PER_SEC));
            dispatch_source_set_event_handler(t, ^{
                diCFDiagDrain();
                if (diKBDisabled()) {
                    diKBSetPayloadAvailable(NO);
                    int k = diKillKeyboardExtensionProcesses();
                    if (k > 0) diGateLog(@"轮询: 总开关=关, 再次结束键盘扩展进程 %d 个", k);
                } else {
                    diKBSetPayloadAvailable(YES);
                }
            });
            dispatch_resume(t);
        }
    }

    // 原生键盘: 若总开关处于关闭状态, 延迟补发一次重载通知
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        CFNotificationCenterRef c = CFNotificationCenterGetDarwinNotifyCenter();
        if (diNKSDisabled())
            CFNotificationCenterPostNotification(c, (__bridge CFStringRef)kNKSNotify, NULL, NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    });
}
