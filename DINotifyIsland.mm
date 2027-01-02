/* ===== 3.6.1: 灵动上岛 —— 通知上岛 + 自定义(自有实现) =====
 *
 * 3.6.0 已验证的拦截/抑制/自绘卡机制保持不变, 本版在其上加自定义:
 *   岛宽高/尺寸预设/方案槽(设置页侧保存快照)、标题/正文/时间位置微调、
 *   头像大小/圆形/应用角标、标题/正文/时间颜色字号行数、正文单行跑马灯、
 *   确切/相对时间、通知优先、竖屏/横屏开关、常驻副岛小胶囊(点按展开)、
 *   内外圈(跟随 App 图标主色或自定义色)、阴影、手势动作(点击/长按/下拉:
 *   打开应用/回复/无操作, 上滑固定收起)、应用排除、副岛提醒名单。
 * 全部自写代码, 只借鉴公开的系统行为与设置分组思路, 不含第三方素材/代码。
 * 未做: 粒子系统、分屏动作(依赖第三方插件)、禁止系统事件(本功能只拦截
 * 通知横幅, 录屏/充电/面容等系统事件本就不经此路径上岛)。
 *
 * 偏好域 com.abgg332.driftisland, 键前缀 notifyIsland, 与总开关 enabled 做 AND。
 * 每条通知现读偏好 + Darwin reload 通知刷新正在显示的卡, 设置即时生效。
 * 预览: Darwin 通知 com.abgg332.driftisland.notifyisland.preview
 */
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <substrate.h>
#include <math.h>
#include <initializer_list>

static NSString *const kDINIDomain  = @"com.abgg332.driftisland";
static NSString *const kDINIReload  = @"com.abgg332.driftisland.reload";
static NSString *const kDINIPreview = @"com.abgg332.driftisland.notifyisland.preview";

#pragma mark - 偏好缓存

static BOOL   gDINIMasterOn   = NO;
static BOOL   gDINIOn         = NO;
static double gDINIDuration   = 4.0;
static BOOL   gDINIShowIcon   = YES;
static BOOL   gDINIShowBody   = YES;
static BOOL   gDINIHideBanner = YES;
static double gDINIWidth      = 0;    /* 0=自动(屏宽-20, 上限396) */
static double gDINIHeight     = 0;    /* 0=自动(按内容) */
static double gDINIAvatarSize = 44;
static BOOL   gDINIAvatarCircular = NO;
static BOOL   gDINIShowBadge  = YES;
static NSString *gDINITitleHex = @"FFFFFF";
static double gDINITitleFont  = 15;
static NSInteger gDINITitleLines = 1;
static NSString *gDINIBodyHex = @"D9D9D9";
static double gDINIBodyFont   = 14;
static NSInteger gDINIBodyLines = 2;
static double gDINIScrollSpeed = 40;
static BOOL   gDINIShowTime   = YES;
static BOOL   gDINIExactTime  = NO;
static double gDINITimeFont   = 11;
static NSString *gDINITimeHex = @"ABABAB";
static double gDINITitleAdjX = 0, gDINITitleAdjY = 0;
static double gDINIBodyAdjX  = 0, gDINIBodyAdjY  = 0;
static double gDINITimeAdjX  = 0, gDINITimeAdjY  = 0;
static BOOL   gDINIPriority   = NO;
static BOOL   gDINIPortraitOn = YES;
static BOOL   gDINILandscapeOn = YES;
static BOOL   gDINIPortraitPersistent  = YES;
static BOOL   gDINILandscapePersistent = NO;
static BOOL   gDINIOuterOn = NO;
static double gDINIOuterWidth = 2.0;
static BOOL   gDINIOuterFollow = YES;
static NSString *gDINIOuterHex = @"0A84FF";
static BOOL   gDINIInnerOn = NO;
static double gDINIInnerWidth = 1.5;
static BOOL   gDINIInnerFollow = YES;
static NSString *gDINIInnerHex = @"FFFFFF";
static BOOL   gDINIShadowOn = YES;
static NSString *gDINIShadowHex = @"000000";
static double gDINIShadowOpacity = 0.35;
static double gDINIShadowRadius = 18;
static double gDINIShadowX = 0, gDINIShadowY = 6;
static NSInteger gDINITapAction = 0;       /* 0打开 1回复 2无操作 */
static NSInteger gDINILongAction = 1;
static NSInteger gDINIPullAction = 2;
static NSArray<NSString *> *gDINIExcludedApps = @[];
static NSArray<NSString *> *gDINIMiniPortraitApps = @[];
static NSArray<NSString *> *gDINIMiniLandscapeApps = @[];

static id diNIPrefValue(NSString *key) {
    return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                       (__bridge CFStringRef)kDINIDomain));
}
static BOOL diNIPrefBool(NSString *key, BOOL def) {
    id v = diNIPrefValue(key);
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : def;
}
static double diNIPrefDouble(NSString *key, double def, double mn, double mx) {
    id v = diNIPrefValue(key);
    double d = [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : def;
    if (!isfinite(d)) d = def;
    return fmax(mn, fmin(mx, d));
}
static NSString *diNIPrefHex(NSString *key, NSString *def) {
    id v = diNIPrefValue(key);
    if (![v isKindOfClass:NSString.class]) return def;
    NSString *s = [(NSString *)v stringByReplacingOccurrencesOfString:@"#" withString:@""];
    s = [s componentsSeparatedByString:@","].firstObject ?: @"";
    s = [s stringByTrimmingCharactersInSet:
         [NSCharacterSet whitespaceAndNewlineCharacterSet]].uppercaseString;
    return s.length == 6 ? s : def;
}
static NSArray<NSString *> *diNIPrefStringArray(NSString *key) {
    id v = diNIPrefValue(key);
    if (![v isKindOfClass:NSArray.class]) return @[];
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    for (id e in (NSArray *)v)
        if ([e isKindOfClass:NSString.class] && [(NSString *)e length]) [out addObject:e];
    return out;
}
static UIColor *diNIColorFromHex(NSString *hex, UIColor *def) {
    if (hex.length != 6) return def;
    unsigned int v = 0;
    if (![[NSScanner scannerWithString:hex] scanHexInt:&v]) return def;
    return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0
                           green:((v >> 8) & 0xFF) / 255.0
                            blue:(v & 0xFF) / 255.0 alpha:1.0];
}
static void diNIRefreshPrefs(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDINIDomain);
    gDINIMasterOn   = diNIPrefBool(@"enabled", NO);
    gDINIOn         = diNIPrefBool(@"notifyIslandOn", NO);
    gDINIDuration   = diNIPrefDouble(@"notifyIslandDuration", 4, 1, 10);
    gDINIShowIcon   = diNIPrefBool(@"notifyIslandShowIcon", YES);
    gDINIShowBody   = diNIPrefBool(@"notifyIslandShowBody", YES);
    gDINIHideBanner = diNIPrefBool(@"notifyIslandHideBanner", YES);
    gDINIWidth      = diNIPrefDouble(@"notifyIslandWidth", 0, 0, 430);
    gDINIHeight     = diNIPrefDouble(@"notifyIslandHeight", 0, 0, 180);
    gDINIAvatarSize = diNIPrefDouble(@"notifyIslandAvatarSize", 44, 24, 48);
    gDINIAvatarCircular = diNIPrefBool(@"notifyIslandAvatarCircular", NO);
    gDINIShowBadge  = diNIPrefBool(@"notifyIslandShowBadge", YES);
    gDINITitleHex   = diNIPrefHex(@"notifyIslandTitleColorHex", @"FFFFFF");
    gDINITitleFont  = diNIPrefDouble(@"notifyIslandTitleFontSize", 15, 10, 24);
    gDINITitleLines = (NSInteger)diNIPrefDouble(@"notifyIslandTitleLines", 1, 1, 2);
    gDINIBodyHex    = diNIPrefHex(@"notifyIslandBodyColorHex", @"D9D9D9");
    gDINIBodyFont   = diNIPrefDouble(@"notifyIslandBodyFontSize", 14, 10, 24);
    gDINIBodyLines  = (NSInteger)diNIPrefDouble(@"notifyIslandBodyLines", 2, 1, 3);
    gDINIScrollSpeed = diNIPrefDouble(@"notifyIslandScrollSpeed", 40, 10, 120);
    gDINIShowTime   = diNIPrefBool(@"notifyIslandShowTime", YES);
    gDINIExactTime  = diNIPrefBool(@"notifyIslandExactTime", NO);
    gDINITimeFont   = diNIPrefDouble(@"notifyIslandTimeFontSize", 11, 10, 24);
    gDINITimeHex    = diNIPrefHex(@"notifyIslandTimeColorHex", @"ABABAB");
    gDINITitleAdjX  = diNIPrefDouble(@"notifyIslandTitleAdjX", 0, -60, 60);
    gDINITitleAdjY  = diNIPrefDouble(@"notifyIslandTitleAdjY", 0, -40, 40);
    gDINIBodyAdjX   = diNIPrefDouble(@"notifyIslandBodyAdjX", 0, -60, 60);
    gDINIBodyAdjY   = diNIPrefDouble(@"notifyIslandBodyAdjY", 0, -40, 40);
    gDINITimeAdjX   = diNIPrefDouble(@"notifyIslandTimeAdjX", 0, -60, 60);
    gDINITimeAdjY   = diNIPrefDouble(@"notifyIslandTimeAdjY", 0, -40, 40);
    gDINIPriority   = diNIPrefBool(@"notifyIslandPriority", NO);
    gDINIPortraitOn = diNIPrefBool(@"notifyIslandPortraitOn", YES);
    gDINILandscapeOn = diNIPrefBool(@"notifyIslandLandscapeOn", YES);
    gDINIPortraitPersistent  = diNIPrefBool(@"notifyIslandPortraitPersistent", YES);
    gDINILandscapePersistent = diNIPrefBool(@"notifyIslandLandscapePersistent", NO);
    gDINIOuterOn    = diNIPrefBool(@"notifyIslandOuterOn", NO);
    gDINIOuterWidth = diNIPrefDouble(@"notifyIslandOuterWidth", 2, 0, 6);
    gDINIOuterFollow = diNIPrefBool(@"notifyIslandOuterFollowApp", YES);
    gDINIOuterHex   = diNIPrefHex(@"notifyIslandOuterColorHex", @"0A84FF");
    gDINIInnerOn    = diNIPrefBool(@"notifyIslandInnerOn", NO);
    gDINIInnerWidth = diNIPrefDouble(@"notifyIslandInnerWidth", 1.5, 0.5, 6);
    gDINIInnerFollow = diNIPrefBool(@"notifyIslandInnerFollowApp", YES);
    gDINIInnerHex   = diNIPrefHex(@"notifyIslandInnerColorHex", @"FFFFFF");
    gDINIShadowOn   = diNIPrefBool(@"notifyIslandShadowOn", YES);
    gDINIShadowHex  = diNIPrefHex(@"notifyIslandShadowColorHex", @"000000");
    gDINIShadowOpacity = diNIPrefDouble(@"notifyIslandShadowOpacity", 0.35, 0, 1);
    gDINIShadowRadius  = diNIPrefDouble(@"notifyIslandShadowRadius", 18, 0, 20);
    gDINIShadowX    = diNIPrefDouble(@"notifyIslandShadowX", 0, -12, 12);
    gDINIShadowY    = diNIPrefDouble(@"notifyIslandShadowY", 6, -12, 12);
    gDINITapAction  = (NSInteger)diNIPrefDouble(@"notifyIslandTapAction", 0, 0, 2);
    gDINILongAction = (NSInteger)diNIPrefDouble(@"notifyIslandLongPressAction", 1, 0, 2);
    gDINIPullAction = (NSInteger)diNIPrefDouble(@"notifyIslandPullDownAction", 2, 0, 2);
    gDINIExcludedApps = diNIPrefStringArray(@"notifyIslandExcludedApps");
    gDINIMiniPortraitApps  = diNIPrefStringArray(@"notifyIslandMiniPortraitApps");
    gDINIMiniLandscapeApps = diNIPrefStringArray(@"notifyIslandMiniLandscapeApps");
}
static BOOL diNIEnabled(void) { return gDINIMasterOn && gDINIOn; }
static BOOL diNIIsLandscape(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIInterfaceOrientation o = ((UIWindowScene *)scene).interfaceOrientation;
        if (o == UIInterfaceOrientationLandscapeLeft ||
            o == UIInterfaceOrientationLandscapeRight) return YES;
        if (o == UIInterfaceOrientationPortrait ||
            o == UIInterfaceOrientationPortraitUpsideDown) return NO;
    }
    CGSize s = [UIScreen mainScreen].bounds.size;
    return s.width > s.height;
}
static BOOL diNIPersistentForCurrentOrientation(void) {
    return diNIIsLandscape() ? gDINILandscapePersistent : gDINIPortraitPersistent;
}

#pragma mark - 安全的私有对象读取(全部运行时解析 + @try)

static id diNIValue(id obj, NSString *key) {
    if (!obj || !key.length) return nil;
    SEL sel = NSSelectorFromString(key);
    id v = nil;
    if ([obj respondsToSelector:sel]) {
        @try { v = ((id (*)(id, SEL))objc_msgSend)(obj, sel); }
        @catch (__unused NSException *e) { v = nil; }
        if (v) return v;
    }
    @try { v = [obj valueForKey:key]; } @catch (__unused NSException *e) { v = nil; }
    return v;
}
static NSString *diNIString(id obj, NSString *key) {
    id v = diNIValue(obj, key);
    if (![v isKindOfClass:NSString.class]) return nil;
    NSString *s = [(NSString *)v stringByTrimmingCharactersInSet:
                   [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return s.length ? s : nil;
}
static NSString *diNIFirstString(id obj, NSArray<NSString *> *keys) {
    for (NSString *k in keys) {
        NSString *s = diNIString(obj, k);
        if (s) return s;
    }
    return nil;
}

static UIImage *diNIAppIcon(NSString *bid) {
    if (!bid.length) return nil;
    static NSMutableDictionary<NSString *, UIImage *> *cache;
    static SEL iconSel;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSMutableDictionary dictionary];
        iconSel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    });
    UIImage *hit = cache[bid];
    if (hit) return hit;
    UIImage *img = nil;
    if (iconSel && [UIImage respondsToSelector:iconSel]) {
        UIImage *(*fn)(id, SEL, NSString *, int, CGFloat) =
            (UIImage *(*)(id, SEL, NSString *, int, CGFloat))(void *)objc_msgSend;
        for (int fmt : {2, 0}) {
            @try { img = fn([UIImage class], iconSel, bid, fmt, [UIScreen mainScreen].scale); }
            @catch (__unused NSException *e) { img = nil; }
            if (img) break;
        }
    }
    if (img) {
        if (cache.count > 64) [cache removeAllObjects];
        cache[bid] = img;
    }
    return img;
}

static NSString *diNIAppName(NSString *bid) {
    if (!bid.length) return nil;
    Class proxyCls = NSClassFromString(@"LSApplicationProxy");
    SEL sel = NSSelectorFromString(@"applicationProxyForIdentifier:");
    if (!proxyCls || ![proxyCls respondsToSelector:sel]) return nil;
    id proxy = nil;
    @try { proxy = ((id (*)(id, SEL, id))objc_msgSend)((id)proxyCls, sel, bid); }
    @catch (__unused NSException *e) { proxy = nil; }
    return diNIFirstString(proxy, @[@"localizedName", @"localizedShortName", @"itemName"]);
}

/* 图标主色近似: 缩到 12x12 后取饱和度加权的平均色, 供内外圈「跟随软件」用 */
static UIColor *diNIDominantColor(UIImage *img) {
    if (!img || !img.CGImage) return nil;
    static NSMutableDictionary<NSString *, UIColor *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    NSString *cacheKey = [NSString stringWithFormat:@"%p", img.CGImage];
    UIColor *hit = cache[cacheKey];
    if (hit) return hit;
    const int S = 12;
    unsigned char px[S * S * 4] = {0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, S, S, 8, S * 4, cs,
                                             kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;
    CGContextDrawImage(ctx, CGRectMake(0, 0, S, S), img.CGImage);
    CGContextRelease(ctx);
    double r = 0, g = 0, b = 0, wsum = 0;
    for (int i = 0; i < S * S; i++) {
        double a = px[i * 4 + 3] / 255.0;
        if (a < 0.5) continue;
        double pr = px[i * 4] / 255.0, pg = px[i * 4 + 1] / 255.0, pb = px[i * 4 + 2] / 255.0;
        double mx = fmax(pr, fmax(pg, pb)), mn = fmin(pr, fmin(pg, pb));
        double w = 0.25 + (mx - mn) * 2.0;
        r += pr * w; g += pg * w; b += pb * w; wsum += w;
    }
    if (wsum <= 0) return nil;
    UIColor *c = [UIColor colorWithRed:r / wsum green:g / wsum blue:b / wsum alpha:1.0];
    if (cache.count > 64) [cache removeAllObjects];
    cache[cacheKey] = c;
    return c;
}

static NSString *diNITimeString(NSDate *date) {
    if (!date) date = [NSDate date];
    if (gDINIExactTime) {
        static NSDateFormatter *df;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            df = [NSDateFormatter new];
            df.dateFormat = @"HH:mm";
            df.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        });
        return [df stringFromDate:date];
    }
    NSTimeInterval dt = [[NSDate date] timeIntervalSinceDate:date];
    if (dt < 60) return @"现在";
    if (dt < 3600) return [NSString stringWithFormat:@"%ld分钟前", (long)(dt / 60)];
    if (dt < 86400) return [NSString stringWithFormat:@"%ld小时前", (long)(dt / 3600)];
    return [NSString stringWithFormat:@"%ld天前", (long)(dt / 86400)];
}

/* 前台 App bundleID(副岛提醒名单用, 尽力而为, 探测不到返回 nil) */
static NSString *diNIForegroundBundleID(void) {
    @try {
        Class cls = NSClassFromString(@"SBApplicationController");
        id ctrl = nil;
        for (NSString *m in @[@"sharedInstance", @"sharedController"]) {
            SEL s = NSSelectorFromString(m);
            if (cls && [cls respondsToSelector:s]) {
                ctrl = ((id (*)(id, SEL))objc_msgSend)((id)cls, s);
                if (ctrl) break;
            }
        }
        id app = nil;
        for (NSString *k in @[@"frontmostApplication", @"_frontmostApplication",
                              @"activeApplication"]) {
            app = diNIValue(ctrl, k);
            if (app) break;
        }
        if (!app) {
            SEL s = NSSelectorFromString(@"_accessibilityFrontMostApplication");
            id sbApp = UIApplication.sharedApplication;
            if ([sbApp respondsToSelector:s])
                app = ((id (*)(id, SEL))objc_msgSend)(sbApp, s);
        }
        if ([app isKindOfClass:NSString.class]) return app;
        return diNIFirstString(app, @[@"bundleIdentifier", @"bundleID"]);
    } @catch (__unused NSException *e) { return nil; }
}

#pragma mark - 岛卡视图

@interface DINotifyIslandCardView : UIView
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UIImageView *appBadgeView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIView *bodyClip;
@property (nonatomic, strong) UILabel *bodyLabel;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) UILabel *countBadge;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, strong) UIView *innerRing;
@property (nonatomic, assign) BOOL miniMode;
@property (nonatomic, strong) UIColor *appColor;
- (void)diApplyStyle;
- (void)diStartMarqueeIfNeeded;
- (void)diStopMarquee;
@end

@implementation DINotifyIslandCardView {
    BOOL _marqueeRunning;
}
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0.02 alpha:0.98];
        self.layer.cornerRadius = 30.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.masksToBounds = NO;   /* 阴影要露出来, 子视图靠自身裁剪 */

        _innerRing = [[UIView alloc] init];
        _innerRing.backgroundColor = UIColor.clearColor;
        _innerRing.userInteractionEnabled = NO;
        _innerRing.hidden = YES;
        [self addSubview:_innerRing];

        _iconView = [[UIImageView alloc] init];
        _iconView.contentMode = UIViewContentModeScaleAspectFill;
        _iconView.clipsToBounds = YES;
        _iconView.layer.cornerCurve = kCACornerCurveContinuous;
        _iconView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
        _iconView.tintColor = UIColor.whiteColor;
        [self addSubview:_iconView];

        _appBadgeView = [[UIImageView alloc] init];
        _appBadgeView.contentMode = UIViewContentModeScaleAspectFill;
        _appBadgeView.clipsToBounds = YES;
        _appBadgeView.layer.cornerCurve = kCACornerCurveContinuous;
        _appBadgeView.layer.borderWidth = 1.5;
        _appBadgeView.layer.borderColor = [UIColor colorWithWhite:0.02 alpha:1].CGColor;
        _appBadgeView.hidden = YES;
        [self addSubview:_appBadgeView];

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_titleLabel];

        _bodyClip = [[UIView alloc] init];
        _bodyClip.clipsToBounds = YES;
        _bodyClip.backgroundColor = UIColor.clearColor;
        [self addSubview:_bodyClip];
        _bodyLabel = [[UILabel alloc] init];
        _bodyLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [_bodyClip addSubview:_bodyLabel];

        _timeLabel = [[UILabel alloc] init];
        _timeLabel.textAlignment = NSTextAlignmentRight;
        _timeLabel.lineBreakMode = NSLineBreakByClipping;
        [self addSubview:_timeLabel];

        _countBadge = [[UILabel alloc] init];
        _countBadge.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
        _countBadge.textColor = UIColor.whiteColor;
        _countBadge.backgroundColor = [UIColor systemRedColor];
        _countBadge.textAlignment = NSTextAlignmentCenter;
        _countBadge.layer.cornerRadius = 9.0;
        _countBadge.layer.masksToBounds = YES;
        _countBadge.hidden = YES;
        [self addSubview:_countBadge];

        _closeButton = [UIButton buttonWithType:UIButtonTypeCustom];
        [_closeButton setTitle:@"✕" forState:UIControlStateNormal];
        [_closeButton setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.55]
                           forState:UIControlStateNormal];
        _closeButton.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        _closeButton.accessibilityLabel = @"收起通知";
        [self addSubview:_closeButton];
        [self diApplyStyle];
    }
    return self;
}

/* 按当前偏好刷新字体/颜色/圈/阴影(布局在 layoutSubviews) */
- (void)diApplyStyle {
    _titleLabel.font = [UIFont systemFontOfSize:gDINITitleFont weight:UIFontWeightSemibold];
    _titleLabel.textColor = diNIColorFromHex(gDINITitleHex, UIColor.whiteColor);
    _titleLabel.numberOfLines = gDINITitleLines;
    _bodyLabel.font = [UIFont systemFontOfSize:gDINIBodyFont];
    _bodyLabel.textColor = diNIColorFromHex(gDINIBodyHex,
                                            [UIColor colorWithWhite:1 alpha:0.85]);
    _bodyLabel.numberOfLines = gDINIBodyLines;
    _bodyLabel.lineBreakMode = (gDINIBodyLines == 1)
        ? NSLineBreakByClipping : NSLineBreakByTruncatingTail;
    _timeLabel.font = [UIFont systemFontOfSize:gDINITimeFont];
    _timeLabel.textColor = diNIColorFromHex(gDINITimeHex,
                                            [UIColor colorWithWhite:0.67 alpha:1]);
    /* 外圈: 卡片自身描边; 宽度 0 时保留一根细线(原生粗细近似) */
    if (gDINIOuterOn) {
        UIColor *c = (gDINIOuterFollow && _appColor) ? _appColor
                   : diNIColorFromHex(gDINIOuterHex, [UIColor systemBlueColor]);
        self.layer.borderWidth = gDINIOuterWidth > 0 ? gDINIOuterWidth : 1.0;
        self.layer.borderColor = c.CGColor;
    } else {
        self.layer.borderWidth = 0;
        self.layer.borderColor = nil;
    }
    /* 内圈: 内嵌一圈描边视图 */
    _innerRing.hidden = !gDINIInnerOn;
    if (gDINIInnerOn) {
        UIColor *c = (gDINIInnerFollow && _appColor) ? _appColor
                   : diNIColorFromHex(gDINIInnerHex, UIColor.whiteColor);
        _innerRing.layer.borderWidth = gDINIInnerWidth;
        _innerRing.layer.borderColor = c.CGColor;
        _innerRing.layer.cornerCurve = kCACornerCurveContinuous;
    }
    if (gDINIShadowOn) {
        self.layer.shadowColor = diNIColorFromHex(gDINIShadowHex, UIColor.blackColor).CGColor;
        self.layer.shadowOpacity = (float)gDINIShadowOpacity;
        self.layer.shadowRadius = gDINIShadowRadius;
        self.layer.shadowOffset = CGSizeMake(gDINIShadowX, gDINIShadowY);
    } else {
        self.layer.shadowOpacity = 0;
    }
    [self setNeedsLayout];
}

- (void)diStopMarquee {
    _marqueeRunning = NO;
    [_bodyLabel.layer removeAllAnimations];
    CGRect f = _bodyLabel.frame;
    f.origin.x = 0;
    _bodyLabel.frame = f;
}
/* 正文单行且超宽: 按滚动速度横向往返滚动; 多行不滚(换行显示) */
- (void)diStartMarqueeIfNeeded {
    [self diStopMarquee];
    if (_miniMode || gDINIBodyLines != 1 || _bodyClip.hidden) return;
    CGFloat clipW = _bodyClip.bounds.size.width;
    CGFloat textW = _bodyLabel.frame.size.width;
    if (clipW < 10 || textW <= clipW + 2) return;
    CGFloat dist = textW - clipW;
    NSTimeInterval dur = dist / MAX(10.0, gDINIScrollSpeed);
    _marqueeRunning = YES;
    CGRect f = _bodyLabel.frame;
    [UIView animateWithDuration:dur delay:1.0
                        options:UIViewAnimationOptionCurveLinear |
                                UIViewAnimationOptionRepeat |
                                UIViewAnimationOptionAutoreverse |
                                UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        CGRect nf = f; nf.origin.x = -dist;
        self->_bodyLabel.frame = nf;
    } completion:nil];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat W = self.bounds.size.width, H = self.bounds.size.height;
    if (W < 10 || H < 10) return;
    CGFloat corner = self.layer.cornerRadius;
    if (!_innerRing.hidden) {
        CGFloat inset = (gDINIOuterOn ? MAX(1.0, gDINIOuterWidth) : 0) + 3.0;
        _innerRing.frame = CGRectInset(self.bounds, inset, inset);
        _innerRing.layer.cornerRadius = MAX(8.0, corner - inset);
    }
    if (_miniMode) {
        /* 副岛小胶囊: 图标 + 标题 + 计数, 点按展开 */
        CGFloat side = MIN(26.0, H - 12.0);
        _iconView.hidden = !gDINIShowIcon;
        _appBadgeView.hidden = YES;
        _bodyClip.hidden = YES;
        _timeLabel.hidden = YES;
        _closeButton.hidden = YES;
        CGFloat x = 10.0;
        if (gDINIShowIcon) {
            _iconView.frame = CGRectMake(x, (H - side) / 2.0, side, side);
            _iconView.layer.cornerRadius = gDINIAvatarCircular ? side / 2.0 : side * 0.25;
            x += side + 8.0;
        }
        CGFloat badgeW = _countBadge.hidden ? 0
            : MAX(18.0, _countBadge.intrinsicContentSize.width + 10.0);
        if (!_countBadge.hidden)
            _countBadge.frame = CGRectMake(W - 10.0 - badgeW, (H - 18.0) / 2.0, badgeW, 18.0);
        _titleLabel.frame = CGRectMake(x, (H - 20.0) / 2.0,
                                       MAX(20.0, W - x - 10.0 - (badgeW ? badgeW + 6 : 0)),
                                       20.0);
        return;
    }
    _closeButton.hidden = NO;
    CGFloat pad = 14.0;
    CGFloat textX = pad;
    if (gDINIShowIcon) {
        CGFloat side = MIN(gDINIAvatarSize, MAX(24.0, H - 16.0));
        _iconView.hidden = NO;
        _iconView.frame = CGRectMake(pad, (H - side) / 2.0, side, side);
        _iconView.layer.cornerRadius = gDINIAvatarCircular ? side / 2.0 : side * 0.25;
        textX = pad + side + 11.0;
        if (gDINIShowBadge && _appBadgeView.image) {
            CGFloat bs = MAX(15.0, side * 0.42);
            _appBadgeView.hidden = NO;
            _appBadgeView.frame = CGRectMake(pad + side - bs + 3.0,
                                             (H + side) / 2.0 - bs + 3.0, bs, bs);
            _appBadgeView.layer.cornerRadius = gDINIAvatarCircular ? bs / 2.0 : bs * 0.28;
        } else {
            _appBadgeView.hidden = YES;
        }
    } else {
        _iconView.hidden = YES;
        _appBadgeView.hidden = YES;
    }
    _closeButton.frame = CGRectMake(W - 38.0, 5.0, 30.0, 30.0);
    /* 时间: 右上, 关闭按钮左侧 */
    CGFloat timeW = 0;
    _timeLabel.hidden = !gDINIShowTime || !_timeLabel.text.length;
    if (!_timeLabel.hidden) {
        timeW = ceil([_timeLabel sizeThatFits:CGSizeMake(120, 30)].width) + 2.0;
        CGFloat tx = W - 40.0 - timeW + gDINITimeAdjX;
        CGFloat ty = 9.0 + gDINITimeAdjY;
        tx = MAX(textX, MIN(tx, W - timeW - 4.0));
        ty = MAX(2.0, MIN(ty, H - gDINITimeFont - 8.0));
        _timeLabel.frame = CGRectMake(tx, ty, timeW, gDINITimeFont + 6.0);
    }
    /* 计数角标: 右下 */
    CGFloat badgeW = _countBadge.hidden ? 0
        : MAX(18.0, _countBadge.intrinsicContentSize.width + 10.0);
    if (!_countBadge.hidden)
        _countBadge.frame = CGRectMake(W - 12.0 - badgeW, H - 26.0, badgeW, 18.0);
    CGFloat textW = MAX(40.0, W - textX - 40.0 - (timeW ? timeW + 6.0 : 0));
    BOOL hasBody = gDINIShowBody && _bodyLabel.text.length > 0;
    _bodyClip.hidden = !hasBody;
    CGFloat titleH = ceil(gDINITitleFont * 1.3) * gDINITitleLines;
    CGFloat bodyH = hasBody ? ceil(gDINIBodyFont * 1.3) * gDINIBodyLines : 0;
    CGFloat blockH = titleH + (hasBody ? 3.0 + bodyH : 0);
    CGFloat startY = MAX(8.0, (H - blockH) / 2.0);
    CGFloat titleX = MAX(4.0, MIN(textX + gDINITitleAdjX, W - 44.0));
    CGFloat titleY = MAX(2.0, MIN(startY + gDINITitleAdjY, H - titleH - 2.0));
    _titleLabel.frame = CGRectMake(titleX, titleY, textW, titleH);
    if (hasBody) {
        CGFloat bodyX = MAX(4.0, MIN(textX + gDINIBodyAdjX, W - 44.0));
        CGFloat bodyY = MAX(2.0, MIN(startY + titleH + 3.0 + gDINIBodyAdjY,
                                     H - bodyH - 2.0));
        _bodyClip.frame = CGRectMake(bodyX, bodyY, textW, bodyH);
        CGFloat labelW = textW;
        if (gDINIBodyLines == 1) {
            CGFloat tw = ceil([_bodyLabel sizeThatFits:CGSizeMake(10000, bodyH)].width);
            labelW = MAX(textW, tw);
        }
        if (!_marqueeRunning)
            _bodyLabel.frame = CGRectMake(0, 0, labelW, bodyH);
        else {
            CGRect f = _bodyLabel.frame;
            f.size = CGSizeMake(labelW, bodyH);
            _bodyLabel.frame = f;
        }
    } else {
        _bodyClip.frame = CGRectZero;
        _bodyLabel.frame = CGRectZero;
    }
}
@end

/* 透传窗口: 只有卡片区域吃触摸, 其余全部放行 */
@interface DINotifyIslandWindow : UIWindow
@property (nonatomic, weak) UIView *cardView;
@end
@implementation DINotifyIslandWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *card = self.cardView;
    if (!card || card.hidden || card.alpha < 0.05) return nil;
    CGPoint p = [self convertPoint:point toView:card];
    if (!CGRectContainsPoint(card.bounds, p)) return nil;
    return [super hitTest:point withEvent:event];
}
@end

@interface DINotifyIslandRootVC : UIViewController
@end
@implementation DINotifyIslandRootVC
- (BOOL)shouldAutorotate { return YES; }
@end

#pragma mark - 显示状态

static DINotifyIslandWindow *gDINIWindow;
static DINotifyIslandCardView *gDINICard;
static BOOL gDINIShowing = NO;
static BOOL gDINIAnimating = NO;
static BOOL gDINIIsPreview = NO;
static BOOL gDINIIsMini = NO;
static NSInteger gDINICount = 0;
static NSUInteger gDINIGeneration = 0;
static id gDINICurrentAction;
static id gDINICurrentRequest;
static NSString *gDINICurrentReqID;
static NSString *gDINICurrentTitle;
static NSString *gDINICurrentBody;
static NSString *gDINICurrentBid;
static NSDate *gDINICurrentDate;
static CFAbsoluteTime gDINILastShowAt = 0;
static __weak UIViewController *gDINIBannerVC;
static CGRect gDINIPillRect;
static CGRect gDINICardRect;
static CGRect gDINIMiniRect;

static void diNIHideCard(BOOL animated);
static void diNIEnterMini(BOOL animated);
static void diNIExpandMini(void);
static void diNIScheduleAutoHide(void);
static void diNIRestoreBanner(UIViewController *vc);
static BOOL diNIExecuteAction(id action);
static void diNIDismissBannerIfSafe(UIViewController *vc);
static void diNIPerformAction(NSInteger actionKind);
static void diNIShowCard(NSString *title, NSString *body, NSString *bid, NSDate *date,
                         id action, id request, NSString *reqID, BOOL isPreview,
                         BOOL startMini);

@interface DINotifyIslandHandler : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
- (void)diTap:(UITapGestureRecognizer *)g;
- (void)diLong:(UILongPressGestureRecognizer *)g;
- (void)diPan:(UIPanGestureRecognizer *)g;
- (void)diClose:(id)sender;
@end
@implementation DINotifyIslandHandler {
    BOOL _panFired;
}
+ (instancetype)shared {
    static DINotifyIslandHandler *h;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ h = [DINotifyIslandHandler new]; });
    return h;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    return ![touch.view isKindOfClass:UIButton.class];
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}
- (void)diTap:(UITapGestureRecognizer *)g {
    if (!gDINIShowing) return;
    if (gDINIIsMini) { diNIExpandMini(); return; }
    diNIPerformAction(gDINITapAction);
}
- (void)diLong:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || !gDINIShowing) return;
    if (gDINIIsMini) { diNIExpandMini(); return; }
    diNIPerformAction(gDINILongAction);
}
- (void)diPan:(UIPanGestureRecognizer *)g {
    if (!gDINIShowing) return;
    if (g.state == UIGestureRecognizerStateBegan) _panFired = NO;
    if (_panFired || g.state != UIGestureRecognizerStateChanged) return;
    CGFloat dy = [g translationInView:gDINICard].y;
    if (dy < -45.0) {          /* 上滑: 固定收起(副岛也直接关) */
        _panFired = YES;
        diNIHideCard(YES);
    } else if (dy > 45.0 && !gDINIIsMini) {   /* 下拉: 配置动作 */
        _panFired = YES;
        diNIPerformAction(gDINIPullAction);
    }
}
- (void)diClose:(id)sender { diNIHideCard(YES); }
@end

#pragma mark - 岛宿主定位(3.6.0 原样)

static CGRect diNIIslandAnchor(UIWindowScene **outScene, CGFloat *outLevel) {
    if (outScene) *outScene = nil;
    if (outLevel) *outLevel = 0;
    Class containerCls = NSClassFromString(@"SBSystemApertureContainerView");
    Class elementCls = NSClassFromString(@"SAUIElementView");
    if (!containerCls && !elementCls) return CGRectZero;
    CGFloat screenW = [UIScreen mainScreen].bounds.size.width;
    CGRect best = CGRectZero;
    CGFloat bestScore = -1;
    UIWindowScene *bestScene = nil;
    CGFloat bestLevel = 0;
    int budget = 8000;
    NSMutableArray<UIWindow *> *wins = [NSMutableArray array];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *win in ((UIWindowScene *)scene).windows) {
            if (!win.hidden && ![win isKindOfClass:DINotifyIslandWindow.class])
                [wins addObject:win];
        }
    }
    [wins sortUsingComparator:^NSComparisonResult(id a, id b) {
        CGFloat la = [(UIWindow *)a windowLevel], lb = [(UIWindow *)b windowLevel];
        return la > lb ? NSOrderedAscending
             : la < lb ? NSOrderedDescending : NSOrderedSame;
    }];
    for (UIWindow *win in wins) {
        if (bestScore > 0 && win.windowLevel < bestLevel) break;
        NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:win];
        NSUInteger head = 0;
        while (head < queue.count && budget-- > 0) {
            UIView *v = queue[head++];
            BOOL isHost = (containerCls && [v isKindOfClass:containerCls]) ||
                          (elementCls && [v isKindOfClass:elementCls]);
            if (isHost && !v.hidden && v.alpha > 0.05 && v.window) {
                CGRect r = [v convertRect:v.bounds toView:nil];
                CGFloat w = r.size.width, h = r.size.height;
                if (w >= 50 && w <= screenW && h >= 24 && h <= 260 &&
                    r.origin.y >= -10 && r.origin.y < 120 &&
                    fabs(CGRectGetMidX(r) - screenW / 2.0) < screenW * 0.30) {
                    CGFloat score = 1000.0 - fabs(CGRectGetMidX(r) - screenW / 2.0)
                                  - r.origin.y;
                    if (containerCls && [v isKindOfClass:containerCls]) score += 50;
                    if (w >= 100 && w <= 230 && h <= 60) score += 100;
                    if (score > bestScore) {
                        bestScore = score; best = r;
                        bestScene = win.windowScene;
                        bestLevel = win.windowLevel;
                    }
                }
            }
            if (v.subviews.count) [queue addObjectsFromArray:v.subviews];
        }
        if (budget <= 0) break;
    }
    if (outScene) *outScene = bestScene;
    if (outLevel) *outLevel = bestLevel;
    return best;
}

static UIWindowScene *diNIFallbackScene(void) {
    UIWindowScene *any = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        if (!any) any = (UIWindowScene *)scene;
        if (scene.activationState == UISceneActivationStateForegroundActive)
            return (UIWindowScene *)scene;
    }
    return any;
}

static void diNIEnsureWindow(UIWindowScene *scene, CGFloat islandLevel) {
    if (!scene) scene = diNIFallbackScene();
    if (!gDINIWindow) {
        CGRect frame = scene ? scene.coordinateSpace.bounds
                             : [UIScreen mainScreen].bounds;
        gDINIWindow = [[DINotifyIslandWindow alloc] initWithFrame:frame];
        if (scene) {
            @try { gDINIWindow.windowScene = scene; } @catch (__unused NSException *e) {}
        }
        gDINIWindow.backgroundColor = UIColor.clearColor;
        gDINIWindow.opaque = NO;
        DINotifyIslandRootVC *root = [DINotifyIslandRootVC new];
        root.view.backgroundColor = UIColor.clearColor;
        root.view.opaque = NO;
        root.view.userInteractionEnabled = YES;
        gDINIWindow.rootViewController = root;

        gDINICard = [[DINotifyIslandCardView alloc] initWithFrame:CGRectZero];
        gDINICard.hidden = YES;
        [root.view addSubview:gDINICard];
        gDINIWindow.cardView = gDINICard;

        DINotifyIslandHandler *handler = [DINotifyIslandHandler shared];
        UITapGestureRecognizer *tap =
            [[UITapGestureRecognizer alloc] initWithTarget:handler
                                                    action:@selector(diTap:)];
        tap.delegate = handler;
        [gDINICard addGestureRecognizer:tap];
        UILongPressGestureRecognizer *lng =
            [[UILongPressGestureRecognizer alloc] initWithTarget:handler
                                                          action:@selector(diLong:)];
        lng.minimumPressDuration = 0.45;
        lng.delegate = handler;
        [gDINICard addGestureRecognizer:lng];
        UIPanGestureRecognizer *pan =
            [[UIPanGestureRecognizer alloc] initWithTarget:handler
                                                    action:@selector(diPan:)];
        pan.delegate = handler;
        [gDINICard addGestureRecognizer:pan];
        [gDINICard.closeButton addTarget:handler action:@selector(diClose:)
                        forControlEvents:UIControlEventTouchUpInside];
    } else if (scene && gDINIWindow.windowScene != scene) {
        @try { gDINIWindow.windowScene = scene; } @catch (__unused NSException *e) {}
    }
    gDINIWindow.windowLevel = MAX(islandLevel + 1.0, 10000.0);
    gDINIWindow.hidden = NO;
}

#pragma mark - 尺寸计算

static CGFloat diNICardWidth(void) {
    CGFloat screenW = [UIScreen mainScreen].bounds.size.width;
    CGFloat maxW = MAX(200.0, screenW - 16.0);
    if (gDINIWidth > 0) return MAX(220.0, MIN(gDINIWidth, maxW));
    return MIN(screenW - 20.0, 396.0);
}
static CGFloat diNICardHeight(NSString *body) {
    if (gDINIHeight > 0) return MAX(48.0, MIN(gDINIHeight, 180.0));
    CGFloat titleH = ceil(gDINITitleFont * 1.3) * gDINITitleLines;
    BOOL hasBody = gDINIShowBody && body.length > 0;
    CGFloat bodyH = hasBody ? ceil(gDINIBodyFont * 1.3) * gDINIBodyLines : 0;
    CGFloat need = titleH + (hasBody ? 3.0 + bodyH : 0) + 22.0;
    if (gDINIShowIcon) need = MAX(need, gDINIAvatarSize + 18.0);
    return MAX(58.0, MIN(170.0, need));
}

static void diNIScheduleAutoHide(void) {
    NSUInteger gen = ++gDINIGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(gDINIDuration * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (gen != gDINIGeneration || !gDINIShowing || gDINIIsMini) return;
        if (diNIPersistentForCurrentOrientation()) diNIEnterMini(YES);
        else diNIHideCard(YES);
    });
}

/* 把当前内容/样式灌进卡片(显示、替换、设置变更刷新共用) */
static void diNIApplyContentToCard(void) {
    gDINICard.titleLabel.text = gDINICurrentTitle ?: @"通知";
    gDINICard.bodyLabel.text = gDINICurrentBody;
    gDINICard.timeLabel.text = diNITimeString(gDINICurrentDate);
    UIImage *icon = gDINIShowIcon ? diNIAppIcon(gDINICurrentBid) : nil;
    if (icon) {
        gDINICard.iconView.image = icon;
        gDINICard.iconView.contentMode = UIViewContentModeScaleAspectFill;
        gDINICard.appBadgeView.image = icon;
        gDINICard.appColor = diNIDominantColor(icon);
    } else {
        UIImageSymbolConfiguration *cfg =
            [UIImageSymbolConfiguration configurationWithPointSize:20
                                                            weight:UIImageSymbolWeightSemibold];
        gDINICard.iconView.image =
            [UIImage systemImageNamed:@"bell.fill" withConfiguration:cfg];
        gDINICard.iconView.contentMode = UIViewContentModeCenter;
        gDINICard.appBadgeView.image = nil;
        gDINICard.appColor = nil;
    }
    gDINICard.countBadge.hidden = gDINICount < 2;
    gDINICard.countBadge.text = [NSString stringWithFormat:@"%ld", (long)gDINICount];
    [gDINICard diApplyStyle];
    [gDINICard setNeedsLayout];
}

static void diNIComputeRects(void) {
    UIWindowScene *scene = nil;
    CGFloat islandLevel = 0;
    CGRect anchor = diNIIslandAnchor(&scene, &islandLevel);
    diNIEnsureWindow(scene, islandLevel);
    CGSize screen = [UIScreen mainScreen].bounds.size;
    CGFloat cardW = diNICardWidth();
    CGFloat cardH = diNICardHeight(gDINICurrentBody);
    CGFloat topY = 11.0;
    CGFloat pillW = 126.0, pillH = 37.0, centerX = screen.width / 2.0;
    if (!CGRectIsEmpty(anchor)) {
        topY = MAX(6.0, anchor.origin.y);
        centerX = CGRectGetMidX(anchor);
        pillW = MAX(110.0, MIN(190.0, anchor.size.width));
        pillH = MAX(34.0, MIN(44.0, anchor.size.height));
    }
    /* 卡片不超出屏幕左右 */
    CGFloat cardX = MAX(8.0, MIN(centerX - cardW / 2.0, screen.width - cardW - 8.0));
    gDINIPillRect = CGRectMake(centerX - pillW / 2.0, topY, pillW, pillH);
    gDINICardRect = CGRectMake(cardX, topY, cardW, cardH);
    CGFloat miniW = MAX(150.0, MIN(200.0, pillW + 44.0));
    miniW = MIN(miniW, screen.width - 16.0);
    gDINIMiniRect = CGRectMake(centerX - miniW / 2.0, topY, miniW, MAX(38.0, pillH));
}

static void diNIShowCard(NSString *title, NSString *body, NSString *bid, NSDate *date,
                         id action, id request, NSString *reqID, BOOL isPreview,
                         BOOL startMini) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            diNIShowCard(title, body, bid, date, action, request, reqID, isPreview, startMini);
        });
        return;
    }
    @try {
        BOOL wasShowing = gDINIShowing;
        BOOL wasMini = gDINIIsMini;
        /* 通知优先关闭 + 副岛常驻中: 新通知只更新副岛内容/计数, 不打断展开;
           通知优先开启或副岛名单直达时按各自规则走。 */
        BOOL stayMini = wasShowing && wasMini && !isPreview && !gDINIPriority;
        gDINICount = wasShowing ? gDINICount + 1 : 1;
        gDINIShowing = YES;
        gDINIIsPreview = isPreview;
        gDINICurrentAction = action;
        gDINICurrentRequest = request;
        gDINICurrentReqID = reqID;
        gDINICurrentTitle = title;
        gDINICurrentBody = body;
        gDINICurrentBid = bid;
        gDINICurrentDate = date ?: [NSDate date];
        gDINILastShowAt = CFAbsoluteTimeGetCurrent();
        diNIComputeRects();
        if (!gDINICard) return;
        diNIApplyContentToCard();

        if (stayMini || startMini) {
            gDINIIsMini = YES;
            gDINICard.miniMode = YES;
            [gDINICard diStopMarquee];
            [gDINICard.layer removeAllAnimations];
            gDINICard.transform = CGAffineTransformIdentity;
            gDINICard.alpha = 1.0;
            gDINICard.hidden = NO;
            for (UIView *sub in gDINICard.subviews) sub.alpha = 1.0;
            if (wasShowing) {
                [UIView animateWithDuration:0.35 delay:0
                     usingSpringWithDamping:0.85 initialSpringVelocity:0.4
                                    options:UIViewAnimationOptionCurveEaseOut |
                                            UIViewAnimationOptionAllowUserInteraction
                                 animations:^{
                    gDINICard.frame = gDINIMiniRect;
                    gDINICard.layer.cornerRadius = gDINIMiniRect.size.height / 2.0;
                } completion:nil];
            } else {
                gDINICard.frame = gDINIPillRect;
                gDINICard.layer.cornerRadius = gDINIPillRect.size.height / 2.0;
                [gDINICard layoutIfNeeded];
                [UIView animateWithDuration:0.45 delay:0
                     usingSpringWithDamping:0.82 initialSpringVelocity:0.6
                                    options:UIViewAnimationOptionCurveEaseOut |
                                            UIViewAnimationOptionAllowUserInteraction
                                 animations:^{
                    gDINICard.frame = gDINIMiniRect;
                    gDINICard.layer.cornerRadius = gDINIMiniRect.size.height / 2.0;
                } completion:nil];
            }
            ++gDINIGeneration;   /* 副岛常驻不自动消失 */
            NSLog(@"[灵动上岛] 副岛 bid=%@ count=%ld", bid ?: @"(无)", (long)gDINICount);
            return;
        }

        gDINIIsMini = NO;
        gDINICard.miniMode = NO;
        if (wasShowing) {
            [gDINICard.layer removeAllAnimations];
            gDINIAnimating = NO;
            for (UIView *sub in gDINICard.subviews) sub.alpha = 1.0;
            gDINICard.frame = gDINICardRect;
            gDINICard.layer.cornerRadius = MIN(30.0, gDINICardRect.size.height / 2.0);
            gDINICard.alpha = 1.0;
            gDINICard.hidden = NO;
            [gDINICard layoutIfNeeded];
            [gDINICard diStartMarqueeIfNeeded];
            [UIView animateWithDuration:0.18 animations:^{
                gDINICard.transform = CGAffineTransformMakeScale(1.015, 1.015);
            } completion:^(__unused BOOL fin) {
                [UIView animateWithDuration:0.22 animations:^{
                    gDINICard.transform = CGAffineTransformIdentity;
                }];
            }];
        } else {
            gDINIAnimating = YES;
            gDINICard.transform = CGAffineTransformIdentity;
            gDINICard.frame = gDINIPillRect;
            gDINICard.layer.cornerRadius = gDINIPillRect.size.height / 2.0;
            gDINICard.alpha = 1.0;
            gDINICard.hidden = NO;
            for (UIView *sub in gDINICard.subviews) sub.alpha = 0.0;
            [gDINICard layoutIfNeeded];
            [UIView animateWithDuration:0.55 delay:0
                 usingSpringWithDamping:0.82 initialSpringVelocity:0.6
                                options:UIViewAnimationOptionCurveEaseOut |
                                        UIViewAnimationOptionAllowUserInteraction
                             animations:^{
                gDINICard.frame = gDINICardRect;
                gDINICard.layer.cornerRadius = MIN(30.0, gDINICardRect.size.height / 2.0);
            } completion:^(__unused BOOL fin) {
                gDINIAnimating = NO;
                if (gDINIShowing && !gDINIIsMini) [gDINICard diStartMarqueeIfNeeded];
            }];
            [UIView animateWithDuration:0.30 delay:0.10
                                options:UIViewAnimationOptionCurveEaseOut
                             animations:^{
                for (UIView *sub in gDINICard.subviews) sub.alpha = 1.0;
            } completion:nil];
        }
        diNIScheduleAutoHide();
        NSLog(@"[灵动上岛] 上岛 bid=%@ titleLen=%lu bodyLen=%lu count=%ld preview=%d",
              bid ?: @"(无)", (unsigned long)title.length,
              (unsigned long)body.length, (long)gDINICount, isPreview);
    } @catch (NSException *e) {
        NSLog(@"[灵动上岛] 显示异常: %@ — %@", e.name, e.reason);
        gDINIShowing = NO;
        gDINIIsMini = NO;
        if (gDINICard) gDINICard.hidden = YES;
        if (gDINIWindow) gDINIWindow.hidden = YES;
    }
}

static void diNIEnterMini(BOOL animated) {
    if (!gDINIShowing || gDINIIsMini || !gDINICard) return;
    gDINIIsMini = YES;
    ++gDINIGeneration;
    [gDINICard diStopMarquee];
    gDINICard.miniMode = YES;
    [gDINICard setNeedsLayout];
    if (!animated) {
        gDINICard.frame = gDINIMiniRect;
        gDINICard.layer.cornerRadius = gDINIMiniRect.size.height / 2.0;
        [gDINICard layoutIfNeeded];
        return;
    }
    [UIView animateWithDuration:0.45 delay:0
         usingSpringWithDamping:0.86 initialSpringVelocity:0.4
                        options:UIViewAnimationOptionCurveEaseInOut |
                                UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        gDINICard.frame = gDINIMiniRect;
        gDINICard.layer.cornerRadius = gDINIMiniRect.size.height / 2.0;
        [gDINICard layoutIfNeeded];
    } completion:nil];
}

static void diNIExpandMini(void) {
    if (!gDINIShowing || !gDINIIsMini || !gDINICard) return;
    gDINIIsMini = NO;
    gDINICard.miniMode = NO;
    diNIComputeRects();
    diNIApplyContentToCard();
    for (UIView *sub in gDINICard.subviews) sub.alpha = 1.0;
    [UIView animateWithDuration:0.5 delay:0
         usingSpringWithDamping:0.82 initialSpringVelocity:0.6
                        options:UIViewAnimationOptionCurveEaseOut |
                                UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        gDINICard.frame = gDINICardRect;
        gDINICard.layer.cornerRadius = MIN(30.0, gDINICardRect.size.height / 2.0);
        [gDINICard layoutIfNeeded];
    } completion:^(__unused BOOL fin) {
        if (gDINIShowing && !gDINIIsMini) [gDINICard diStartMarqueeIfNeeded];
    }];
    diNIScheduleAutoHide();
}

static void diNIHideCard(BOOL animated) {
    if (!gDINIShowing && (!gDINICard || gDINICard.hidden)) return;
    gDINIShowing = NO;
    gDINIIsPreview = NO;
    gDINIIsMini = NO;
    gDINICount = 0;
    gDINICurrentAction = nil;
    gDINICurrentRequest = nil;
    gDINICurrentReqID = nil;
    gDINICurrentTitle = nil;
    gDINICurrentBody = nil;
    gDINICurrentBid = nil;
    gDINICurrentDate = nil;
    ++gDINIGeneration;
    if (!gDINICard) return;
    [gDINICard diStopMarquee];
    void (^finish)(void) = ^{
        gDINIAnimating = NO;
        gDINICard.hidden = YES;
        gDINICard.miniMode = NO;
        gDINICard.transform = CGAffineTransformIdentity;
        for (UIView *sub in gDINICard.subviews) sub.alpha = 1.0;
        if (gDINIWindow) gDINIWindow.hidden = YES;
    };
    if (!animated || gDINICard.hidden) { finish(); diNIDismissBannerIfSafe(gDINIBannerVC); return; }
    gDINIAnimating = YES;
    [UIView animateWithDuration:0.25 animations:^{
        for (UIView *sub in gDINICard.subviews) sub.alpha = 0.0;
    }];
    [UIView animateWithDuration:0.45 delay:0
         usingSpringWithDamping:0.88 initialSpringVelocity:0.4
                        options:UIViewAnimationOptionCurveEaseIn |
                                UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        gDINICard.frame = gDINIPillRect;
        gDINICard.layer.cornerRadius = gDINIPillRect.size.height / 2.0;
    } completion:^(__unused BOOL fin) {
        if (!gDINIShowing) finish();
    }];
    diNIDismissBannerIfSafe(gDINIBannerVC);
}

#pragma mark - 原生横幅抑制 / 还原(3.6.0 原样)

static char kDINIBannerStateKey;
static NSUInteger gDINIBannerToken = 0;

static void diNISuppressBanner(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    UIView *v = vc.view;
    NSMutableDictionary *state = objc_getAssociatedObject(v, &kDINIBannerStateKey);
    if (!state) {
        state = [@{
            @"hidden": @(v.hidden),
            @"alpha": @(v.alpha),
            @"interaction": @(v.userInteractionEnabled),
        } mutableCopy];
        objc_setAssociatedObject(v, &kDINIBannerStateKey, state,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    state[@"token"] = @(++gDINIBannerToken);
    v.hidden = YES;
    v.alpha = 0.0;
    v.userInteractionEnabled = NO;
    NSUInteger token = gDINIBannerToken;
    __weak UIViewController *weakVC = vc;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        UIViewController *svc = weakVC;
        if (!svc || !svc.isViewLoaded) return;
        NSDictionary *st = objc_getAssociatedObject(svc.view, &kDINIBannerStateKey);
        if (st && [st[@"token"] unsignedIntegerValue] == token) {
            NSLog(@"[灵动上岛] 横幅 20 秒未消失, 看门狗还原可见");
            diNIRestoreBanner(svc);
        }
    });
}

static void diNIRestoreBanner(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    UIView *v = vc.view;
    NSDictionary *state = objc_getAssociatedObject(v, &kDINIBannerStateKey);
    if (!state) return;
    objc_setAssociatedObject(v, &kDINIBannerStateKey, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    v.hidden = [state[@"hidden"] boolValue];
    v.alpha = [state[@"alpha"] doubleValue];
    v.userInteractionEnabled = [state[@"interaction"] boolValue];
    if (gDINIBannerVC == vc) gDINIBannerVC = nil;
}

static void diNIDismissBannerIfSafe(UIViewController *vc) {
    if (!vc || !vc.isViewLoaded) return;
    if (!objc_getAssociatedObject(vc.view, &kDINIBannerStateKey)) return;
    @try {
        UIViewController *presenting = vc.presentingViewController;
        if (!presenting) return;
        NSString *chain = [NSString stringWithFormat:@"%@ %@ %@",
                           NSStringFromClass(vc.class),
                           NSStringFromClass(vc.parentViewController.class),
                           NSStringFromClass(presenting.class)];
        if ([chain containsString:@"Banner"] ||
            [chain containsString:@"NotificationPresentable"] ||
            [chain containsString:@"BNContent"]) {
            [vc dismissViewControllerAnimated:NO completion:nil];
        }
    } @catch (__unused NSException *e) {}
}

#pragma mark - 动作执行: 打开 / 回复(原生, 运行时探测)

static BOOL diNIExecuteAction(id action) {
    if (!action) return NO;
    void (^done)(BOOL) = ^(__unused BOOL ok) {};
    @try {
        SEL s1 = NSSelectorFromString(@"executeWithCompletionHandler:");
        if ([action respondsToSelector:s1]) {
            ((void (*)(id, SEL, id))objc_msgSend)(action, s1, done);
            NSLog(@"[灵动上岛] action 经 executeWithCompletionHandler: 执行");
            return YES;
        }
        SEL s2 = NSSelectorFromString(@"executeWithContext:completionHandler:");
        if ([action respondsToSelector:s2]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(action, s2, nil, done);
            NSLog(@"[灵动上岛] action 经 executeWithContext:completionHandler: 执行");
            return YES;
        }
        for (NSString *name in @[@"execute", @"perform", @"activate", @"invoke"]) {
            SEL s = NSSelectorFromString(name);
            if ([action respondsToSelector:s]) {
                ((void (*)(id, SEL))objc_msgSend)(action, s);
                NSLog(@"[灵动上岛] action 经 %@ 执行", name);
                return YES;
            }
        }
    } @catch (NSException *e) {
        NSLog(@"[灵动上岛] action 执行异常: %@ — %@", e.name, e.reason);
        return NO;
    }
    return NO;
}

/* 在 request/content 的动作数组里找回复动作(identifier/title/behavior 含 reply) */
static id diNIFindReplyAction(id request) {
    if (!request) return nil;
    NSMutableArray *pools = [NSMutableArray array];
    for (NSString *k in @[@"supplementaryActions", @"actions", @"additionalActions"]) {
        id v = diNIValue(request, k);
        if ([v isKindOfClass:NSArray.class]) [pools addObjectsFromArray:v];
    }
    id content = diNIValue(request, @"content");
    for (NSString *k in @[@"actions", @"supplementaryActions"]) {
        id v = diNIValue(content, k);
        if ([v isKindOfClass:NSArray.class]) [pools addObjectsFromArray:v];
    }
    for (id a in pools) {
        NSString *ident = diNIFirstString(a, @[@"identifier", @"actionIdentifier"]) ?: @"";
        NSString *title = diNIFirstString(a, @[@"title", @"label"]) ?: @"";
        NSString *joined = [[ident stringByAppendingString:@" "]
                            stringByAppendingString:title].lowercaseString;
        if ([joined containsString:@"reply"] || [title containsString:@"回复"])
            return a;
        /* 带文本输入的动作基本就是回复 */
        id ti = diNIValue(a, @"textInput");
        if (ti) return a;
        id behavior = diNIValue(a, @"behavior");
        if ([behavior respondsToSelector:@selector(integerValue)] &&
            [behavior integerValue] == 1 /* NCNotificationActionBehaviorTextInput 近似 */ &&
            pools.count == 1)
            return a;
    }
    return nil;
}

/* 回复降级: 还原横幅并请系统展开 LongLook(原生回复界面) */
static BOOL diNIPresentLongLook(UIViewController *bannerVC) {
    if (!bannerVC) return NO;
    diNIRestoreBanner(bannerVC);
    NSMutableArray<UIViewController *> *candidates = [NSMutableArray arrayWithObject:bannerVC];
    id ncvc = diNIValue(bannerVC, @"notificationViewController");
    if ([ncvc isKindOfClass:UIViewController.class]) [candidates addObject:ncvc];
    for (UIViewController *child in bannerVC.childViewControllers)
        [candidates addObject:child];
    for (UIViewController *vc in candidates) {
        SEL s = NSSelectorFromString(@"_presentLongLookForScrollAnimated:completion:");
        if ([vc respondsToSelector:s]) {
            @try {
                ((void (*)(id, SEL, BOOL, id))objc_msgSend)(vc, s, YES, nil);
                NSLog(@"[灵动上岛] 回复走原生 LongLook");
                return YES;
            } @catch (__unused NSException *e) {}
        }
        SEL s2 = NSSelectorFromString(@"presentLongLookAnimated:completion:");
        if ([vc respondsToSelector:s2]) {
            @try {
                ((void (*)(id, SEL, BOOL, id))objc_msgSend)(vc, s2, YES, nil);
                NSLog(@"[灵动上岛] 回复走原生 LongLook(presentLongLookAnimated:)");
                return YES;
            } @catch (__unused NSException *e) {}
        }
    }
    return NO;
}

static void diNIPerformAction(NSInteger actionKind) {
    if (!gDINIShowing) return;
    if (actionKind == 2) return;               /* 无操作 */
    if (gDINIIsPreview || !gDINICurrentAction) { diNIHideCard(YES); return; }
    UIViewController *bannerVC = gDINIBannerVC;
    if (actionKind == 1) {                     /* 回复 */
        id reply = diNIFindReplyAction(gDINICurrentRequest);
        if (reply && diNIExecuteAction(reply)) {
            diNIHideCard(YES);
            return;
        }
        /* 没找到可直接执行的回复动作: 收卡后展开原生 LongLook 回复界面;
           LongLook 也探测不到就还原横幅让用户在原横幅上回复, 不吞通知。 */
        BOOL presented = diNIPresentLongLook(bannerVC);
        diNIHideCard(YES);
        if (!presented) {
            NSLog(@"[灵动上岛] 回复动作/LongLook 均不可用, 还原原生横幅");
            diNIRestoreBanner(bannerVC);
        }
        return;
    }
    /* 打开应用: 执行原生 defaultAction */
    id action = gDINICurrentAction;
    BOOL executed = diNIExecuteAction(action);
    diNIHideCard(YES);
    if (!executed) {
        NSLog(@"[灵动上岛] defaultAction 无可探测的执行方式, 还原原生横幅");
        diNIRestoreBanner(bannerVC);
    }
}

#pragma mark - 通知内容提取与判定

static id diNIFindRequest(UIViewController *vc, int depth) {
    if (!vc || depth < 0) return nil;
    id req = diNIValue(vc, @"notificationRequest");
    if (req) return req;
    id ncvc = diNIValue(vc, @"notificationViewController");
    if ([ncvc isKindOfClass:UIViewController.class] && ncvc != vc) {
        req = diNIFindRequest((UIViewController *)ncvc, depth - 1);
        if (req) return req;
    }
    id contentVC = diNIValue(vc, @"contentViewController");
    if ([contentVC isKindOfClass:UIViewController.class] && contentVC != vc) {
        req = diNIFindRequest((UIViewController *)contentVC, depth - 1);
        if (req) return req;
    }
    for (UIViewController *child in vc.childViewControllers) {
        req = diNIFindRequest(child, depth - 1);
        if (req) return req;
    }
    return nil;
}

typedef struct {
    BOOL ok;
    BOOL suppress;
} DINIDecision;

static DINIDecision diNIDecide(UIViewController *vc) {
    DINIDecision dec = {NO, NO};
    diNIRefreshPrefs();
    if (!diNIEnabled()) return dec;
    BOOL landscape = diNIIsLandscape();
    if (landscape && !gDINILandscapeOn) return dec;
    if (!landscape && !gDINIPortraitOn) return dec;
    id request = diNIFindRequest(vc, 3);
    if (!request) {
        NSLog(@"[灵动上岛] 未找到 notificationRequest, 放行原生横幅");
        return dec;
    }
    id content = diNIValue(request, @"content");
    NSString *bid = diNIFirstString(request, @[@"sectionIdentifier", @"bundleIdentifier",
                                               @"sectionID", @"appBundleIdentifier"])
                 ?: diNIFirstString(content, @[@"sectionIdentifier", @"bundleIdentifier"]);
    if (bid.length && [gDINIExcludedApps containsObject:bid]) {
        NSLog(@"[灵动上岛] 应用已排除 bid=%@, 放行原生横幅", bid);
        return dec;
    }
    NSString *title = diNIFirstString(content, @[@"defaultHeader", @"header", @"title"])
                   ?: diNIFirstString(request, @[@"title", @"header"]);
    NSString *subtitle = diNIString(content, @"subtitle");
    NSString *body = diNIFirstString(content, @[@"message", @"body", @"defaultMessage",
                                                @"summary"])
                  ?: diNIFirstString(request, @[@"message", @"body"]);
    if (subtitle && body && ![subtitle isEqualToString:title] &&
        ![body hasPrefix:subtitle]) {
        body = [NSString stringWithFormat:@"%@\n%@", subtitle, body];
    } else if (!body) {
        body = subtitle;
    }
    if (!title.length) title = diNIAppName(bid);
    if (!title.length && body.length) { title = body; body = nil; }
    if (!title.length) {
        NSLog(@"[灵动上岛] 通知无标题/正文 bid=%@, 放行原生横幅", bid ?: @"(无)");
        return dec;
    }
    id action = diNIValue(request, @"defaultAction");
    NSString *reqID = diNIFirstString(request, @[@"identifier", @"notificationIdentifier",
                                                 @"requestIdentifier"])
                   ?: [NSString stringWithFormat:@"%p", request];
    NSDate *date = nil;
    id dv = diNIValue(content, @"date") ?: diNIValue(request, @"date");
    if ([dv isKindOfClass:NSDate.class]) date = dv;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    BOOL duplicate = gDINIShowing && [reqID isEqualToString:gDINICurrentReqID] &&
                     (now - gDINILastShowAt) < 1.5;
    /* 副岛提醒名单: 名单应用在前台时(探测不到前台时按通知来源应用)直接进副岛 */
    NSArray<NSString *> *miniList = landscape ? gDINIMiniLandscapeApps
                                              : gDINIMiniPortraitApps;
    BOOL startMini = NO;
    if (miniList.count) {
        NSString *fg = diNIForegroundBundleID();
        if ((fg.length && [miniList containsObject:fg]) ||
            (bid.length && [miniList containsObject:bid]))
            startMini = YES;
    }
    dec.ok = YES;
    dec.suppress = gDINIHideBanner;
    if (!duplicate) {
        gDINIBannerVC = vc;
        diNIShowCard(title, body, bid, date, action, request, reqID, NO, startMini);
    }
    return dec;
}

#pragma mark - Hook: SBNotificationPresentableViewController(3.6.0 原样)

static void (*gDINIOrigWillAppear)(UIViewController *, SEL, BOOL);
static void (*gDINIOrigDidAppear)(UIViewController *, SEL, BOOL);
static void (*gDINIOrigWillDisappear)(UIViewController *, SEL, BOOL);

static void diNIWillAppear(UIViewController *self, SEL _cmd, BOOL animated) {
    DINIDecision dec = {NO, NO};
    @try { dec = diNIDecide(self); }
    @catch (NSException *e) {
        NSLog(@"[灵动上岛] viewWillAppear 处理异常: %@ — %@, 放行原生横幅",
              e.name, e.reason);
        dec.ok = NO; dec.suppress = NO;
    }
    if (gDINIOrigWillAppear) gDINIOrigWillAppear(self, _cmd, animated);
    if (dec.ok && dec.suppress) {
        diNISuppressBanner(self);
        __weak UIViewController *weakSelf = self;
        for (double delay : {0.06, 0.25}) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(delay * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                UIViewController *svc = weakSelf;
                if (svc && svc.isViewLoaded &&
                    objc_getAssociatedObject(svc.view, &kDINIBannerStateKey)) {
                    svc.view.hidden = YES;
                    svc.view.alpha = 0.0;
                    svc.view.userInteractionEnabled = NO;
                }
            });
        }
    } else if (!dec.ok) {
        diNIRestoreBanner(self);
    }
}

static void diNIDidAppear(UIViewController *self, SEL _cmd, BOOL animated) {
    if (gDINIOrigDidAppear) gDINIOrigDidAppear(self, _cmd, animated);
    if (self.isViewLoaded &&
        objc_getAssociatedObject(self.view, &kDINIBannerStateKey)) {
        self.view.hidden = YES;
        self.view.alpha = 0.0;
        self.view.userInteractionEnabled = NO;
    }
}

static void diNIWillDisappear(UIViewController *self, SEL _cmd, BOOL animated) {
    if (gDINIOrigWillDisappear) gDINIOrigWillDisappear(self, _cmd, animated);
    if (self.isViewLoaded) {
        NSDictionary *state = objc_getAssociatedObject(self.view, &kDINIBannerStateKey);
        if (state) {
            NSUInteger token = [state[@"token"] unsignedIntegerValue];
            __weak UIViewController *weakSelf = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                         (int64_t)(0.45 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                UIViewController *svc = weakSelf;
                if (!svc || !svc.isViewLoaded) return;
                NSDictionary *st = objc_getAssociatedObject(svc.view,
                                                            &kDINIBannerStateKey);
                if (st && [st[@"token"] unsignedIntegerValue] == token &&
                    svc.view.window == nil) {
                    diNIRestoreBanner(svc);
                }
            });
        }
    }
    if (gDINIBannerVC == self) gDINIBannerVC = nil;
}

static BOOL gDINIHooked = NO;
static void diNIInstall(void) {
    if (gDINIHooked) return;
    Class cls = NSClassFromString(@"SBNotificationPresentableViewController");
    if (!cls) return;
    Method mWill = class_getInstanceMethod(cls, @selector(viewWillAppear:));
    Method mDid = class_getInstanceMethod(cls, @selector(viewDidAppear:));
    Method mGone = class_getInstanceMethod(cls, @selector(viewWillDisappear:));
    if (!mWill || !mGone) {
        NSLog(@"[灵动上岛] SBNotificationPresentableViewController 方法不全, 不装 hook");
        return;
    }
    gDINIHooked = YES;
    MSHookMessageEx(cls, @selector(viewWillAppear:),
                    (IMP)diNIWillAppear, (IMP *)&gDINIOrigWillAppear);
    if (mDid) MSHookMessageEx(cls, @selector(viewDidAppear:),
                              (IMP)diNIDidAppear, (IMP *)&gDINIOrigDidAppear);
    MSHookMessageEx(cls, @selector(viewWillDisappear:),
                    (IMP)diNIWillDisappear, (IMP *)&gDINIOrigWillDisappear);
    NSLog(@"[灵动上岛] hook 已安装: SBNotificationPresentableViewController");
}

#pragma mark - Darwin 通知: 偏好刷新 / 预览

static void diNIReloadCallback(CFNotificationCenterRef center, void *observer,
                               CFStringRef name, const void *object,
                               CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        diNIRefreshPrefs();
        if (!diNIEnabled() && gDINIShowing && !gDINIIsPreview) {
            UIViewController *bannerVC = gDINIBannerVC;
            diNIHideCard(YES);
            diNIRestoreBanner(bannerVC);
            return;
        }
        /* 设置变更时正在显示的卡即时按新参数重排(预览调参能直接看到) */
        if (gDINIShowing && gDINICard && !gDINIAnimating) {
            diNIComputeRects();
            diNIApplyContentToCard();
            [UIView animateWithDuration:0.25 animations:^{
                gDINICard.frame = gDINIIsMini ? gDINIMiniRect : gDINICardRect;
                gDINICard.layer.cornerRadius = gDINIIsMini
                    ? gDINIMiniRect.size.height / 2.0
                    : MIN(30.0, gDINICardRect.size.height / 2.0);
                [gDINICard layoutIfNeeded];
            } completion:^(__unused BOOL fin) {
                if (gDINIShowing && !gDINIIsMini) [gDINICard diStartMarqueeIfNeeded];
            }];
        }
    });
}

static void diNIPreviewCallback(CFNotificationCenterRef center, void *observer,
                                CFStringRef name, const void *object,
                                CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        diNIRefreshPrefs();
        diNIShowCard(@"灵动上岛 · 标题示例",
                     @"这是一条预览通知，正文单行超长时会按滚动速度横向滚动；点按、上滑或等它收成副岛小胶囊都可以。",
                     @"com.apple.Preferences", [NSDate date], nil, nil,
                     [NSString stringWithFormat:@"preview-%f",
                      CFAbsoluteTimeGetCurrent()], YES, NO);
    });
}

#pragma mark - 入口(SpringBoard 门控)

__attribute__((constructor)) static void diNIStart(void) {
    @autoreleasepool {
        NSString *process = [NSProcessInfo processInfo].processName;
        NSString *bundle = NSBundle.mainBundle.bundleIdentifier.lowercaseString;
        BOOL springboard = [process isEqualToString:@"SpringBoard"] ||
                           [bundle isEqualToString:@"com.apple.springboard"];
        if (!springboard) return;
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            NULL, diNIReloadCallback, (__bridge CFStringRef)kDINIReload, NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            NULL, diNIPreviewCallback, (__bridge CFStringRef)kDINIPreview, NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        dispatch_async(dispatch_get_main_queue(), ^{
            diNIRefreshPrefs();
            diNIInstall();
            for (int sec : {2, 5, 15, 30, 60}) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                             (int64_t)sec * NSEC_PER_SEC),
                               dispatch_get_main_queue(), ^{ diNIInstall(); });
            }
            NSLog(@"[灵动上岛] 3.6.1 已加载 enabled=%d notifyIslandOn=%d 时长=%.0fs",
                  gDINIMasterOn, gDINIOn, gDINIDuration);
        });
    }
}
