/* ===== 3.6.0: 灵动上岛 —— 所有通知上灵动岛显示(自有实现) =====
 *
 * 机制(借鉴公开的系统行为分析, 代码全部自写):
 *   - 通知拦截在呈现层: hook SBNotificationPresentableViewController 的
 *     viewWillAppear:/viewDidAppear:/viewWillDisappear:, 经
 *     notificationViewController.notificationRequest 读 sectionIdentifier /
 *     content.defaultHeader / content.message / defaultAction。
 *   - 原生横幅只做呈现抑制(hidden + alpha + 关闭交互), 不改系统状态机;
 *     横幅自己的自动消失计时照常走, viewWillDisappear 时还原视图状态,
 *     避免 VC 复用时把下一条横幅也弄没。另有 20 秒看门狗: 万一横幅是
 *     常驻型一直不消失, 到时还原可见, 绝不把系统横幅弄死。
 *   - 岛上显示不用 SystemAperture element 注册: 那套私有协议
 *     (SAUIElementAssertion / preferredLayoutMode 等)本仓库没有头文件、
 *     签名无法核实, 写错就是 SpringBoard 崩溃循环, 还会和音乐岛抢
 *     布局槽位。改用漂流岛既有思路的自绘卡: 定位系统岛宿主
 *     (SBSystemApertureContainerView / SAUIElementView)的真实位置,
 *     在其上方一层自建透传窗口里从胶囊形 spring 展开成通知卡。
 *     不塞进岛容器内部 —— 容器 bounds 只有胶囊大小且祖先层带裁剪,
 *     展开卡会被裁掉, 交互子视图还会干扰音乐岛布局。自绘层只在
 *     显示期间盖住岛面, 底层音乐岛/录屏岛/边框特效一概不动,
 *     收起后原样露出, 天然共存、不重复画。
 *   - 点击执行原生 defaultAction(运行时探测执行选择器), 不自己 openURL;
 *     探测不到执行方式时还原原生横幅让用户点原横幅, 不吞通知。
 *   - 锁屏/勿扰时系统不走横幅呈现, 本 hook 天然不触发, 通知照常进
 *     锁屏列表。私有类全部运行时解析, 找不到就放行原生横幅, 绝不崩。
 *
 * 偏好键(com.abgg332.driftisland, 与总开关 enabled 做 AND):
 *   notifyIslandOn(默认 NO) / notifyIslandDuration(秒, 默认 4, 1~10) /
 *   notifyIslandShowIcon(默认 YES) / notifyIslandShowBody(默认 YES) /
 *   notifyIslandHideBanner(默认 YES)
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

static BOOL   gDINIMasterOn   = NO;   /* 主页总开关 enabled */
static BOOL   gDINIOn         = NO;   /* notifyIslandOn */
static double gDINIDuration   = 4.0;  /* 秒, 1~10 */
static BOOL   gDINIShowIcon   = YES;
static BOOL   gDINIShowBody   = YES;
static BOOL   gDINIHideBanner = YES;

static id diNIPrefValue(NSString *key) {
    return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                       (__bridge CFStringRef)kDINIDomain));
}
static BOOL diNIPrefBool(NSString *key, BOOL def) {
    id v = diNIPrefValue(key);
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : def;
}
static void diNIRefreshPrefs(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDINIDomain);
    gDINIMasterOn   = diNIPrefBool(@"enabled", NO);
    gDINIOn         = diNIPrefBool(@"notifyIslandOn", NO);
    id dv = diNIPrefValue(@"notifyIslandDuration");
    double d = [dv respondsToSelector:@selector(doubleValue)] ? [dv doubleValue] : 4.0;
    if (!isfinite(d)) d = 4.0;
    gDINIDuration   = fmax(1.0, fmin(10.0, d));
    gDINIShowIcon   = diNIPrefBool(@"notifyIslandShowIcon", YES);
    gDINIShowBody   = diNIPrefBool(@"notifyIslandShowBody", YES);
    gDINIHideBanner = diNIPrefBool(@"notifyIslandHideBanner", YES);
}
static BOOL diNIEnabled(void) { return gDINIMasterOn && gDINIOn; }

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
    /* 属性不存在时再试 KVC(能读到 _key 形式的 ivar), 抛异常就当没有 */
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

/* App 图标: 与设置页 diwAppIcon 同一私有接口, 带进程内缓存。
   format 先试大图档(2), 拿不到退回设置页验证过的 0。 */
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

/* 按 bundleID 取 App 显示名(标题缺失时兜底), 私有类运行时解析 */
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

#pragma mark - 岛卡视图

@interface DINotifyIslandCardView : UIView
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *bodyLabel;
@property (nonatomic, strong) UILabel *badgeLabel;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, assign) BOOL showIcon;
@property (nonatomic, assign) BOOL showBody;
@end

@implementation DINotifyIslandCardView
- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        /* 灵动岛本体是黑底, 卡片与系统一致: 深色底 + 白字 */
        self.backgroundColor = [UIColor colorWithWhite:0.02 alpha:0.98];
        self.layer.cornerRadius = 30.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.clipsToBounds = YES;
        self.layer.shadowColor = UIColor.blackColor.CGColor;
        self.layer.shadowOpacity = 0.35;
        self.layer.shadowRadius = 18.0;
        self.layer.shadowOffset = CGSizeMake(0, 6);
        self.layer.masksToBounds = NO;

        _iconView = [[UIImageView alloc] init];
        _iconView.contentMode = UIViewContentModeScaleAspectFill;
        _iconView.clipsToBounds = YES;
        _iconView.layer.cornerRadius = 11.0;
        _iconView.layer.cornerCurve = kCACornerCurveContinuous;
        _iconView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.14];
        _iconView.tintColor = UIColor.whiteColor;
        [self addSubview:_iconView];

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        _titleLabel.textColor = UIColor.whiteColor;
        _titleLabel.numberOfLines = 1;
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_titleLabel];

        _bodyLabel = [[UILabel alloc] init];
        _bodyLabel.font = [UIFont systemFontOfSize:13.5];
        _bodyLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.85];
        _bodyLabel.numberOfLines = 2;
        _bodyLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_bodyLabel];

        _badgeLabel = [[UILabel alloc] init];
        _badgeLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
        _badgeLabel.textColor = UIColor.whiteColor;
        _badgeLabel.backgroundColor = [UIColor systemRedColor];
        _badgeLabel.textAlignment = NSTextAlignmentCenter;
        _badgeLabel.layer.cornerRadius = 9.0;
        _badgeLabel.layer.masksToBounds = YES;
        _badgeLabel.hidden = YES;
        [self addSubview:_badgeLabel];

        _closeButton = [UIButton buttonWithType:UIButtonTypeCustom];
        [_closeButton setTitle:@"✕" forState:UIControlStateNormal];
        [_closeButton setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.55]
                           forState:UIControlStateNormal];
        _closeButton.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        _closeButton.accessibilityLabel = @"收起通知";
        [self addSubview:_closeButton];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat W = self.bounds.size.width, H = self.bounds.size.height;
    CGFloat pad = 14.0;
    CGFloat textX = pad;
    if (_showIcon) {
        CGFloat side = 44.0;
        _iconView.hidden = NO;
        _iconView.frame = CGRectMake(pad, (H - side) / 2.0, side, side);
        textX = pad + side + 11.0;
    } else {
        _iconView.hidden = YES;
    }
    /* 右上角: 关闭按钮 30x30, 计数角标在它左侧 */
    _closeButton.frame = CGRectMake(W - 38.0, 5.0, 30.0, 30.0);
    CGFloat badgeW = _badgeLabel.hidden ? 0 : MAX(18.0, _badgeLabel.intrinsicContentSize.width + 10.0);
    if (!_badgeLabel.hidden)
        _badgeLabel.frame = CGRectMake(W - 40.0 - badgeW, 9.0, badgeW, 18.0);
    CGFloat textW = MAX(40.0, W - textX - 40.0 - (badgeW ? badgeW + 4.0 : 0));
    BOOL hasBody = _showBody && _bodyLabel.text.length > 0;
    _bodyLabel.hidden = !hasBody;
    if (hasBody) {
        _titleLabel.frame = CGRectMake(textX, 11.0, textW, 20.0);
        _bodyLabel.frame = CGRectMake(textX, 32.0, textW, MAX(17.0, H - 32.0 - 10.0));
    } else {
        _titleLabel.frame = CGRectMake(textX, (H - 21.0) / 2.0, textW, 21.0);
        _bodyLabel.frame = CGRectZero;
    }
}
@end

/* 透传窗口: 只有卡片区域吃触摸, 其余全部放行给下面的 App/桌面 */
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
static NSInteger gDINICount = 0;          /* 本轮连续上岛条数(角标) */
static NSUInteger gDINIGeneration = 0;    /* 计时器代次, 防旧计时收掉新卡 */
static id gDINICurrentAction;             /* 当前通知的 defaultAction(强持有) */
static NSString *gDINICurrentReqID;
static CFAbsoluteTime gDINILastShowAt = 0;
static __weak UIViewController *gDINIBannerVC;  /* 当前被抑制的横幅 VC */
static CGRect gDINIPillRect;              /* 展开起点/收起终点(胶囊形) */
static CGRect gDINICardRect;

static void diNIHideCard(BOOL animated);
static void diNIRestoreBanner(UIViewController *vc);
static BOOL diNIExecuteAction(id action);
static void diNIDismissBannerIfSafe(UIViewController *vc);

@interface DINotifyIslandHandler : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
- (void)diTap:(UITapGestureRecognizer *)g;
- (void)diSwipeUp:(UISwipeGestureRecognizer *)g;
- (void)diClose:(id)sender;
@end
@implementation DINotifyIslandHandler
+ (instancetype)shared {
    static DINotifyIslandHandler *h;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ h = [DINotifyIslandHandler new]; });
    return h;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    /* 点关闭按钮时不触发整卡点按 */
    return ![touch.view isKindOfClass:UIButton.class];
}
- (void)diTap:(UITapGestureRecognizer *)g {
    if (!gDINIShowing) return;
    if (gDINIIsPreview || !gDINICurrentAction) { diNIHideCard(YES); return; }
    id action = gDINICurrentAction;
    UIViewController *bannerVC = gDINIBannerVC;
    /* 先执行原生动作再收卡/收横幅, 免得横幅先被 dismiss 影响动作执行 */
    BOOL executed = diNIExecuteAction(action);
    diNIHideCard(YES);
    if (!executed) {
        /* 执行方式探测不到: 还原原生横幅, 让用户点原横幅, 不吞通知 */
        NSLog(@"[灵动上岛] defaultAction 无可探测的执行方式, 还原原生横幅");
        diNIRestoreBanner(bannerVC);
    }
}
- (void)diSwipeUp:(UISwipeGestureRecognizer *)g { diNIHideCard(YES); }
- (void)diClose:(id)sender { diNIHideCard(YES); }
@end

#pragma mark - 岛宿主定位

/* 扫描各窗口找系统岛宿主, 返回其在屏幕坐标系的 rect, 并带回所在 scene
   与窗口层级。找不到返回 CGRectZero(调用方用默认胶囊位置)。 */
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
    /* 系统岛窗口层级最高, 按层级从高到低扫, 找到后低层级窗口直接跳过,
       避免每条通知都遍历整个桌面图标树。 */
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
                /* 岛在屏幕顶部居中; 展开态音乐岛更宽更高也接受 */
                if (w >= 50 && w <= screenW && h >= 24 && h <= 260 &&
                    r.origin.y >= -10 && r.origin.y < 120 &&
                    fabs(CGRectGetMidX(r) - screenW / 2.0) < screenW * 0.30) {
                    CGFloat score = 1000.0 - fabs(CGRectGetMidX(r) - screenW / 2.0)
                                  - r.origin.y;
                    if (containerCls && [v isKindOfClass:containerCls]) score += 50;
                    if (w >= 100 && w <= 230 && h <= 60) score += 100; /* 胶囊形优先 */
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
        UISwipeGestureRecognizer *swipe =
            [[UISwipeGestureRecognizer alloc] initWithTarget:handler
                                                      action:@selector(diSwipeUp:)];
        swipe.direction = UISwipeGestureRecognizerDirectionUp;
        [gDINICard addGestureRecognizer:swipe];
        [gDINICard.closeButton addTarget:handler action:@selector(diClose:)
                        forControlEvents:UIControlEventTouchUpInside];
    } else if (scene && gDINIWindow.windowScene != scene) {
        @try { gDINIWindow.windowScene = scene; } @catch (__unused NSException *e) {}
    }
    /* 盖在系统岛窗口之上(展开卡完整露出), 找不到岛时用足够高的层级
       保证在 App 之上; 只 hidden=NO, 永不 makeKey, 不抢焦点。 */
    gDINIWindow.windowLevel = MAX(islandLevel + 1.0, 10000.0);
    gDINIWindow.hidden = NO;
}

#pragma mark - 显示 / 收起

static CGFloat diNICardHeight(NSString *body) {
    if (!gDINIShowBody || !body.length) return 64.0;
    CGFloat screenW = [UIScreen mainScreen].bounds.size.width;
    CGFloat cardW = MIN(screenW - 20.0, 396.0);
    CGFloat textW = cardW - 14.0 - (gDINIShowIcon ? 55.0 : 0) - 40.0;
    UIFont *font = [UIFont systemFontOfSize:13.5];
    CGRect r = [body boundingRectWithSize:CGSizeMake(MAX(60.0, textW), 40.0)
                                  options:NSStringDrawingUsesLineFragmentOrigin
                               attributes:@{NSFontAttributeName: font}
                                  context:nil];
    CGFloat bodyH = MIN(36.0, ceil(r.size.height));
    return MAX(64.0, MIN(96.0, 32.0 + bodyH + 11.0));
}

static void diNIScheduleAutoHide(void) {
    NSUInteger gen = ++gDINIGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(gDINIDuration * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (gen == gDINIGeneration && gDINIShowing) diNIHideCard(YES);
    });
}

static void diNIShowCard(NSString *title, NSString *body, NSString *bid,
                         id action, NSString *reqID, BOOL isPreview) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            diNIShowCard(title, body, bid, action, reqID, isPreview);
        });
        return;
    }
    @try {
        UIWindowScene *scene = nil;
        CGFloat islandLevel = 0;
        CGRect anchor = diNIIslandAnchor(&scene, &islandLevel);
        diNIEnsureWindow(scene, islandLevel);
        if (!gDINICard) return;

        CGSize screen = [UIScreen mainScreen].bounds.size;
        CGFloat cardW = MIN(screen.width - 20.0, 396.0);
        CGFloat cardH = diNICardHeight(body);
        CGFloat topY = 11.0;
        CGFloat pillW = 126.0, pillH = 37.0, centerX = screen.width / 2.0;
        if (!CGRectIsEmpty(anchor)) {
            topY = MAX(6.0, anchor.origin.y);
            centerX = CGRectGetMidX(anchor);
            pillW = MAX(110.0, MIN(190.0, anchor.size.width));
            pillH = MAX(34.0, MIN(44.0, anchor.size.height));
        }
        gDINIPillRect = CGRectMake(centerX - pillW / 2.0, topY, pillW, pillH);
        gDINICardRect = CGRectMake(centerX - cardW / 2.0, topY, cardW, cardH);

        BOOL replacing = gDINIShowing;
        gDINICount = replacing ? gDINICount + 1 : 1;
        gDINIShowing = YES;
        gDINIIsPreview = isPreview;
        gDINICurrentAction = action;
        gDINICurrentReqID = reqID;
        gDINILastShowAt = CFAbsoluteTimeGetCurrent();

        gDINICard.showIcon = gDINIShowIcon;
        gDINICard.showBody = gDINIShowBody;
        gDINICard.titleLabel.text = title ?: @"通知";
        gDINICard.bodyLabel.text = body;
        UIImage *icon = gDINIShowIcon ? diNIAppIcon(bid) : nil;
        if (icon) {
            gDINICard.iconView.image = icon;
            gDINICard.iconView.contentMode = UIViewContentModeScaleAspectFill;
        } else {
            UIImageSymbolConfiguration *cfg =
                [UIImageSymbolConfiguration configurationWithPointSize:20
                                                                weight:UIImageSymbolWeightSemibold];
            gDINICard.iconView.image =
                [UIImage systemImageNamed:@"bell.fill" withConfiguration:cfg];
            gDINICard.iconView.contentMode = UIViewContentModeCenter;
        }
        gDINICard.badgeLabel.hidden = gDINICount < 2;
        gDINICard.badgeLabel.text = [NSString stringWithFormat:@"%ld", (long)gDINICount];
        [gDINICard setNeedsLayout];

        if (replacing) {
            [gDINICard.layer removeAllAnimations];
            gDINIAnimating = NO;
            for (UIView *sub in gDINICard.subviews) sub.alpha = 1.0;
            /* 多条不排队: 直接替换内容 + 角标计数, 轻微脉冲提示已更新 */
            gDINICard.frame = gDINICardRect;
            gDINICard.alpha = 1.0;
            gDINICard.hidden = NO;
            [gDINICard layoutIfNeeded];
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
            gDINICard.layer.cornerRadius = pillH / 2.0;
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
                gDINICard.layer.cornerRadius = 30.0;
            } completion:^(__unused BOOL fin) { gDINIAnimating = NO; }];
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
        if (gDINICard) gDINICard.hidden = YES;
        if (gDINIWindow) gDINIWindow.hidden = YES;
    }
}

static void diNIHideCard(BOOL animated) {
    if (!gDINIShowing && (!gDINICard || gDINICard.hidden)) return;
    gDINIShowing = NO;
    gDINIIsPreview = NO;
    gDINICount = 0;
    gDINICurrentAction = nil;
    gDINICurrentReqID = nil;
    ++gDINIGeneration;   /* 作废待触发的自动收起计时 */
    if (!gDINICard) return;
    void (^finish)(void) = ^{
        gDINIAnimating = NO;
        gDINICard.hidden = YES;
        gDINICard.transform = CGAffineTransformIdentity;
        for (UIView *sub in gDINICard.subviews) sub.alpha = 1.0;
        if (gDINIWindow) gDINIWindow.hidden = YES;
    };
    if (!animated || gDINICard.hidden) { finish(); return; }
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
    /* 注意: 这里不还原原生横幅 —— 它仍在系统呈现中, 还原会闪现一条
       迟到的横幅。能安全请系统收掉就收掉(仅限已被抑制的横幅),
       否则横幅按自己的计时消失, viewWillDisappear 时还原状态。 */
    diNIDismissBannerIfSafe(gDINIBannerVC);
}

#pragma mark - 原生横幅抑制 / 还原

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
    /* 看门狗: 常驻型横幅若一直不走 viewWillDisappear, 20 秒后还原可见,
       宁可迟到闪现也不能把系统横幅弄死。 */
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

/* 卡片收起/点按后尝试请系统收掉横幅: 只在呈现链明确是横幅容器时才
   走标准 dismiss, 其余情况交给横幅自己的自动消失计时。 */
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

#pragma mark - defaultAction 执行(运行时探测, 不自己 openURL)

static BOOL diNIExecuteAction(id action) {
    if (!action) return NO;
    void (^done)(BOOL) = ^(__unused BOOL ok) {};
    @try {
        SEL s1 = NSSelectorFromString(@"executeWithCompletionHandler:");
        if ([action respondsToSelector:s1]) {
            ((void (*)(id, SEL, id))objc_msgSend)(action, s1, done);
            NSLog(@"[灵动上岛] defaultAction 经 executeWithCompletionHandler: 执行");
            return YES;
        }
        SEL s2 = NSSelectorFromString(@"executeWithContext:completionHandler:");
        if ([action respondsToSelector:s2]) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(action, s2, nil, done);
            NSLog(@"[灵动上岛] defaultAction 经 executeWithContext:completionHandler: 执行");
            return YES;
        }
        for (NSString *name in @[@"execute", @"perform", @"activate", @"invoke"]) {
            SEL s = NSSelectorFromString(name);
            if ([action respondsToSelector:s]) {
                ((void (*)(id, SEL))objc_msgSend)(action, s);
                NSLog(@"[灵动上岛] defaultAction 经 %@ 执行", name);
                return YES;
            }
        }
    } @catch (NSException *e) {
        NSLog(@"[灵动上岛] defaultAction 执行异常: %@ — %@", e.name, e.reason);
        return NO;
    }
    return NO;
}

#pragma mark - 通知内容提取

/* 在呈现 VC 及其子 VC 里找 notificationRequest */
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

/* 决定这条横幅是否上岛; ok=NO 时调用方原样放行原生横幅 */
static DINIDecision diNIDecide(UIViewController *vc) {
    DINIDecision dec = {NO, NO};
    diNIRefreshPrefs();   /* 每条通知现读, 开关即时生效不依赖通知送达 */
    if (!diNIEnabled()) return dec;
    id request = diNIFindRequest(vc, 3);
    if (!request) {
        NSLog(@"[灵动上岛] 未找到 notificationRequest, 放行原生横幅");
        return dec;
    }
    id content = diNIValue(request, @"content");
    NSString *bid = diNIFirstString(request, @[@"sectionIdentifier", @"bundleIdentifier",
                                               @"sectionID", @"appBundleIdentifier"])
                 ?: diNIFirstString(content, @[@"sectionIdentifier", @"bundleIdentifier"]);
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
    /* 同一条通知短时间内重复 viewWillAppear(旋转/重呈现)不重复计数 */
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    BOOL duplicate = gDINIShowing && [reqID isEqualToString:gDINICurrentReqID] &&
                     (now - gDINILastShowAt) < 1.5;
    dec.ok = YES;
    dec.suppress = gDINIHideBanner;
    if (!duplicate) {
        gDINIBannerVC = vc;
        diNIShowCard(title, body, bid, action, reqID, NO);
    }
    return dec;
}

#pragma mark - Hook: SBNotificationPresentableViewController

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
        /* 呈现动画期间系统可能把 hidden/alpha 改回去, 补压两次 */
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
        /* 放行: 若这个 VC 上次被我们抑制过(复用), 先还原再呈现 */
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
    /* 消失动画结束后再还原状态, 避免横幅在滑出时闪现;
       若 VC 已被复用呈现下一条(token 变了)则不还原。 */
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
    if (!cls) return;   /* 私有类晚加载时由重试链补装 */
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
    NSLog(@"[灵动上岛] hook 已安装: SBNotificationPresentableViewController "
          @"viewWillAppear/viewDidAppear/viewWillDisappear");
}

#pragma mark - Darwin 通知: 偏好刷新 / 预览

static void diNIReloadCallback(CFNotificationCenterRef center, void *observer,
                               CFStringRef name, const void *object,
                               CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        diNIRefreshPrefs();
        if (!diNIEnabled() && gDINIShowing && !gDINIIsPreview) {
            /* 功能被关掉时正在显示: 收卡并还原横幅, 通知不丢 */
            UIViewController *bannerVC = gDINIBannerVC;
            diNIHideCard(YES);
            diNIRestoreBanner(bannerVC);
        }
    });
}

static void diNIPreviewCallback(CFNotificationCenterRef center, void *observer,
                                CFStringRef name, const void *object,
                                CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        diNIRefreshPrefs();   /* 预览用当前时长/图标/正文设置演示 */
        diNIShowCard(@"灵动上岛",
                     @"这是一条预览通知，点按或上滑可以收起。",
                     @"com.apple.Preferences", nil,
                     [NSString stringWithFormat:@"preview-%f",
                      CFAbsoluteTimeGetCurrent()], YES);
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
            /* 照 installKnownHosts 的分阶段重试节奏补装晚加载的私有类 */
            for (int sec : {2, 5, 15, 30, 60}) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                             (int64_t)sec * NSEC_PER_SEC),
                               dispatch_get_main_queue(), ^{ diNIInstall(); });
            }
            NSLog(@"[灵动上岛] 3.6.0 已加载 enabled=%d notifyIslandOn=%d 时长=%.0fs",
                  gDINIMasterOn, gDINIOn, gDINIDuration);
        });
    }
}
