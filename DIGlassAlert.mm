/* ============================================================
   全局弹窗 —— 液态玻璃卡片 (3.1.93 重写)
   参考 全局居中弹窗(GlassAlertX) 的工作原理:
     · 注入过滤用 Bundles = com.apple.UIKit（与参考包一致，随 UIKit 进入各 App 进程）
     · hook UIAlertController 的生命周期 / 内容变更方法
     · 直接改造系统 alert 的主材质层（UIVisualEffectView）而不是重建内容：
         - effect 换成 UIBlurEffectStyleSystemUltraThinMaterial（更通透的实时材质模糊）
         - 连续大圆角 + 细高光描边 + 外层投影
         - 在材质内容层里加一层玻璃高光/渐变 tint（不拦截点击）
     · 原生标题 / 正文 / 输入框 / 按钮 / 点击逻辑全部保留
     · 开关: com.abgg332.driftisland / glassAlertOn，每次弹窗实时读取
   ============================================================ */
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <substrate.h>

static NSString *const kGAXDomain = @"com.abgg332.driftisland";
static const CGFloat kGAXRadius = 30.0;

/* ---------- 偏好读取（App 进程里 CFPreferences 读不到时直接读 plist 兜底） ---------- */
static BOOL gaxEnabled(void) {
    CFPreferencesSynchronize((__bridge CFStringRef)kGAXDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    id v = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("glassAlertOn"), (__bridge CFStringRef)kGAXDomain));
    if (v) return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : NO;
    NSArray *paths = @[
        @"/var/mobile/Library/Preferences/com.abgg332.driftisland.plist",
        @"/var/jb/var/mobile/Library/Preferences/com.abgg332.driftisland.plist"
    ];
    for (NSString *p in paths) {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p];
        if ([d isKindOfClass:NSDictionary.class] && d[@"glassAlertOn"]) {
            return [d[@"glassAlertOn"] boolValue];
        }
    }
    return NO;
}

static UIColor *gaxDyn(UIColor *light, UIColor *dark) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return tc.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light;
    }];
}

/* ---------- 玻璃高光层（渐变 sheen，只做视觉，不拦事件） ---------- */
@interface GAXGlassTintView : UIView
@end
@implementation GAXGlassTintView {
    CAGradientLayer *_sheen;
    CAGradientLayer *_rim;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];
        _sheen = [CAGradientLayer layer];
        _sheen.colors = @[(id)[[UIColor whiteColor] colorWithAlphaComponent:0.30].CGColor,
                          (id)[[UIColor whiteColor] colorWithAlphaComponent:0.07].CGColor,
                          (id)[[UIColor whiteColor] colorWithAlphaComponent:0.00].CGColor];
        _sheen.locations = @[@0.0, @0.32, @1.0];
        _sheen.startPoint = CGPointMake(0.1, 0.0);
        _sheen.endPoint = CGPointMake(0.9, 1.0);
        [self.layer addSublayer:_sheen];
        _rim = [CAGradientLayer layer];
        _rim.colors = @[(id)[[UIColor whiteColor] colorWithAlphaComponent:0.55].CGColor,
                        (id)[[UIColor whiteColor] colorWithAlphaComponent:0.05].CGColor,
                        (id)[[UIColor whiteColor] colorWithAlphaComponent:0.30].CGColor];
        _rim.startPoint = CGPointMake(0, 0);
        _rim.endPoint = CGPointMake(1, 1);
        _rim.cornerRadius = kGAXRadius;
        _rim.cornerCurve = kCACornerCurveContinuous;
        _rim.masksToBounds = YES;
        [self.layer addSublayer:_rim];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _sheen.frame = self.bounds;
    _rim.frame = self.bounds;
}
@end

/* ---------- 工具 ---------- */
static void gaxCollectViews(UIView *v, NSMutableArray<UIView *> *out) {
    if (!v) return;
    [out addObject:v];
    for (UIView *s in v.subviews) gaxCollectViews(s, out);
}

static BOOL gaxHasContent(UIView *v) {
    if (!v) return NO;
    if ([v isKindOfClass:UILabel.class] || [v isKindOfClass:UIControl.class] ||
        [v isKindOfClass:UITextField.class] || [v isKindOfClass:UITextView.class]) return YES;
    for (UIView *s in v.subviews) if (gaxHasContent(s)) return YES;
    return NO;
}

/* 主卡片容器（_UIAlertControllerInterfaceActionGroupView / 旧版 ContentView） */
static UIView *gaxFindCard(UIAlertController *ac, NSArray<UIView *> *all) {
    UIView *best = nil; NSInteger bestPrio = -1; CGFloat bestArea = 0;
    UIView *fallback = nil; CGFloat fbArea = 0;
    for (UIView *v in all) {
        if (v == ac.view || v.isHidden || v.alpha < 0.05) continue;
        CGRect b = v.bounds;
        CGFloat w = b.size.width, h = b.size.height;
        if (w < 140 || h < 36 || w > 540) continue;
        NSString *cn = NSStringFromClass(v.class) ?: @"";
        BOOL hasC = gaxHasContent(v);
        NSInteger prio = -1;
        if ([cn containsString:@"InterfaceActionGroupView"]) prio = 3;
        else if ([cn containsString:@"AlertControllerContentView"]) prio = 2;
        else if ([cn containsString:@"AlertController"] && hasC) prio = 1;
        if (prio >= 0) {
            CGFloat area = w * h;
            if (prio > bestPrio || (prio == bestPrio && area > bestArea)) {
                best = v; bestPrio = prio; bestArea = area;
            }
        } else if (hasC) {
            /* 兜底：含文字/按钮、面积适中、最外层的容器 */
            if (w >= 160 && h >= 50 && w * h > fbArea) { fallback = v; fbArea = w * h; }
        }
    }
    return best ?: fallback;
}

/* 主材质层：面积最大的、尺寸合理的 UIVisualEffectView */
static UIVisualEffectView *gaxFindBackdrop(UIAlertController *ac, NSArray<UIView *> *all, UIView *card) {
    UIVisualEffectView *best = nil; CGFloat bestArea = 0;
    CGFloat screenW = [UIScreen mainScreen].bounds.size.width;
    CGFloat maxW = MIN(screenW - 24.0, 560.0);
    for (UIView *v in all) {
        if (![v isKindOfClass:UIVisualEffectView.class]) continue;
        if (v.isHidden || v.alpha < 0.05) continue;
        CGRect b = v.bounds;
        if (b.size.width < 120 || b.size.height < 36 || b.size.width > maxW) continue;
        CGFloat area = b.size.width * b.size.height;
        if (card) {
            /* 优先取与主卡片尺寸接近的材质层（排除细小的分隔线/高亮材质） */
            CGRect cb = [v convertRect:v.bounds toView:card];
            if (cb.size.width < card.bounds.size.width * 0.72 ||
                cb.size.height < card.bounds.size.height * 0.55) continue;
        }
        if (area > bestArea) { best = (UIVisualEffectView *)v; bestArea = area; }
    }
    return best;
}

static BOOL gaxShouldSkip(UIAlertController *ac) {
    NSString *bid = [NSBundle mainBundle].bundleIdentifier ?: @"";
    /* 涉及通话/密码验证的系统弹窗保持原生最稳，其余全局生效（含 SpringBoard） */
    if ([bid isEqualToString:@"com.apple.InCallService"]) return YES;
    if ([bid containsString:@"Passcode"]) return YES;
    NSString *cn = NSStringFromClass(ac.class) ?: @"";
    if ([cn containsString:@"Passcode"]) return YES;
    return NO;
}

static void gaxRestore(UIAlertController *ac) {
    UIView *card = objc_getAssociatedObject(ac, "gaxCard");
    UIVisualEffectView *backdrop = objc_getAssociatedObject(ac, "gaxBackdrop");
    if (backdrop) {
        UIVisualEffect *oe = objc_getAssociatedObject(backdrop, "gaxOrigEffect");
        if (oe) backdrop.effect = oe;
        UIView *tint = objc_getAssociatedObject(backdrop, "gaxTint");
        [tint removeFromSuperview];
        objc_setAssociatedObject(backdrop, "gaxTint", nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        backdrop.layer.cornerRadius = [objc_getAssociatedObject(backdrop, "gaxOrigRadius") floatValue];
        backdrop.layer.borderWidth = 0;
        backdrop.layer.masksToBounds = [objc_getAssociatedObject(backdrop, "gaxOrigMasks") boolValue];
    }
    if (card) {
        card.layer.shadowOpacity = 0;
        card.layer.shadowRadius = 0;
    }
    objc_setAssociatedObject(ac, "gaxCard", nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(ac, "gaxBackdrop", nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(ac, "gaxApplied", nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void gaxApply(UIAlertController *ac) {
    if (![ac isKindOfClass:UIAlertController.class]) return;
    if (objc_getAssociatedObject(ac, "gaxApplying")) return;
    if (!gaxEnabled()) { gaxRestore(ac); return; }
    if (ac.preferredStyle != UIAlertControllerStyleAlert) return;
    if (gaxShouldSkip(ac)) return;
    UIView *root = ac.view;
    if (!root || root.bounds.size.width < 10) return;
    objc_setAssociatedObject(ac, "gaxApplying", @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @try {
        NSMutableArray<UIView *> *all = [NSMutableArray arrayWithCapacity:64];
        gaxCollectViews(root, all);
        UIView *card = gaxFindCard(ac, all);
        UIVisualEffectView *backdrop = gaxFindBackdrop(ac, all, card);
        if (!backdrop) {
            objc_setAssociatedObject(ac, "gaxApplying", nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
        BOOL first = !objc_getAssociatedObject(ac, "gaxApplied");
        if (first) {
            objc_setAssociatedObject(backdrop, "gaxOrigEffect", backdrop.effect, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(backdrop, "gaxOrigRadius", @(backdrop.layer.cornerRadius), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(backdrop, "gaxOrigMasks", @(backdrop.layer.masksToBounds), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(ac, "gaxApplied", @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        objc_setAssociatedObject(ac, "gaxCard", card, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(ac, "gaxBackdrop", backdrop, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        /* 1) 主材质层：超薄实时模糊 + 连续大圆角 + 高光描边 + 裁剪 */
        if (![objc_getAssociatedObject(backdrop, "gaxEffectDone") boolValue]) {
            UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
            backdrop.effect = blur;
            objc_setAssociatedObject(backdrop, "gaxEffectDone", @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        backdrop.opaque = NO;
        backdrop.layer.cornerRadius = kGAXRadius;
        backdrop.layer.cornerCurve = kCACornerCurveContinuous;
        backdrop.layer.masksToBounds = YES;
        backdrop.layer.borderWidth = 0.8;
        backdrop.layer.borderColor = [gaxDyn([UIColor colorWithWhite:1.0 alpha:0.80],
                                             [UIColor colorWithWhite:1.0 alpha:0.20])
                                       resolvedColorWithTraitCollection:backdrop.traitCollection].CGColor;

        /* 2) 玻璃内高光渐变层（放在材质内容层最底下，不挡文字/按钮/输入框） */
        GAXGlassTintView *tint = objc_getAssociatedObject(backdrop, "gaxTint");
        if (!tint || tint.superview != backdrop.contentView) {
            [tint removeFromSuperview];
            tint = [[GAXGlassTintView alloc] initWithFrame:backdrop.contentView.bounds];
            tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [backdrop.contentView insertSubview:tint atIndex:0];
            objc_setAssociatedObject(backdrop, "gaxTint", tint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } else {
            tint.frame = backdrop.contentView.bounds;
        }
        /* 内层浅色玻璃 tint：浅色模式略提亮，深色模式略压暗，让卡片与背景分离 */
        UIColor *innerTint = gaxDyn([UIColor colorWithWhite:1.0 alpha:0.10],
                                    [UIColor colorWithWhite:0.0 alpha:0.16]);
        CGFloat cwB = backdrop.contentView.bounds.size.width, chB = backdrop.contentView.bounds.size.height;
        for (UIView *v in backdrop.contentView.subviews) {
            if (v == tint) continue;
            if ([v isKindOfClass:UIControl.class] || [v isKindOfClass:UILabel.class]) continue;
            if (fabs(v.frame.size.width - cwB) < 2.0 && fabs(v.frame.size.height - chB) < 2.0) {
                v.backgroundColor = innerTint;
            }
        }

        /* 3) 主卡片：透明底 + 投影（外层阴影不裁剪） */
        UIView *shadowHost = card;
        if (shadowHost) {
            shadowHost.backgroundColor = [UIColor clearColor];
        } else {
            UIView *sup = backdrop.superview;
            if (sup && sup.bounds.size.width <= 560 && sup.bounds.size.height <= 900) shadowHost = sup;
        }
        if (shadowHost) {
            shadowHost.layer.masksToBounds = NO;
            shadowHost.layer.shadowColor = [UIColor blackColor].CGColor;
            shadowHost.layer.shadowOffset = CGSizeMake(0, 14);
            shadowHost.layer.shadowRadius = 26;
            shadowHost.layer.shadowOpacity = (shadowHost.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark) ? 0.42 : 0.18;
        }

        /* 4) 输入框（有文本框的 alert）也做成玻璃胶囊 */
        for (UIView *v in all) {
            if (![v isKindOfClass:UITextField.class]) continue;
            UITextField *tf = (UITextField *)v;
            if (tf.isHidden || tf.alpha < 0.05) continue;
            tf.backgroundColor = gaxDyn([UIColor colorWithWhite:1.0 alpha:0.42],
                                        [UIColor colorWithWhite:1.0 alpha:0.10]);
            tf.layer.cornerRadius = 10;
            tf.layer.cornerCurve = kCACornerCurveContinuous;
        }
    } @catch (__unused NSException *e) {
        /* 任何异常都退回原生弹窗，绝不让系统弹窗崩掉 */
    }
    objc_setAssociatedObject(ac, "gaxApplying", nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/* ---------- Hooks ---------- */
static void (*gaxOrig_viewDidLoad)(id, SEL);
static void gaxHook_viewDidLoad(UIAlertController *self, SEL _cmd) {
    gaxOrig_viewDidLoad(self, _cmd);
    __weak UIAlertController *wac = self;
    dispatch_async(dispatch_get_main_queue(), ^{ if (wac) gaxApply(wac); });
}

static void (*gaxOrig_viewWillAppear)(id, SEL, BOOL);
static void gaxHook_viewWillAppear(UIAlertController *self, SEL _cmd, BOOL animated) {
    gaxOrig_viewWillAppear(self, _cmd, animated);
    gaxApply(self);
}

static void (*gaxOrig_viewDidAppear)(id, SEL, BOOL);
static void gaxHook_viewDidAppear(UIAlertController *self, SEL _cmd, BOOL animated) {
    gaxOrig_viewDidAppear(self, _cmd, animated);
    gaxApply(self);
    __weak UIAlertController *wac = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (wac) gaxApply(wac);
    });
}

static void (*gaxOrig_viewDidLayout)(id, SEL);
static void gaxHook_viewDidLayout(UIAlertController *self, SEL _cmd) {
    gaxOrig_viewDidLayout(self, _cmd);
    gaxApply(self);
}

static void (*gaxOrig_viewDidDisappear)(id, SEL, BOOL);
static void gaxHook_viewDidDisappear(UIAlertController *self, SEL _cmd, BOOL animated) {
    gaxOrig_viewDidDisappear(self, _cmd, animated);
    gaxRestore(self);
}

static void (*gaxOrig_traitChanged)(id, SEL, id);
static void gaxHook_traitChanged(UIAlertController *self, SEL _cmd, id prev) {
    gaxOrig_traitChanged(self, _cmd, prev);
    UIVisualEffectView *bd = objc_getAssociatedObject(self, "gaxBackdrop");
    if (bd) {
        bd.layer.borderColor = [gaxDyn([UIColor colorWithWhite:1.0 alpha:0.80],
                                       [UIColor colorWithWhite:1.0 alpha:0.20])
                                resolvedColorWithTraitCollection:bd.traitCollection].CGColor;
    }
}

/* 内容变化后重新应用（addAction / setTitle / setMessage / 输入框） */
static void gaxMarkDirty(UIAlertController *self) {
    __weak UIAlertController *wac = self;
    dispatch_async(dispatch_get_main_queue(), ^{ if (wac) gaxApply(wac); });
}

static void (*gaxOrig_addAction)(id, SEL, id);
static void gaxHook_addAction(UIAlertController *self, SEL _cmd, id action) {
    gaxOrig_addAction(self, _cmd, action);
    gaxMarkDirty(self);
}

static void (*gaxOrig_addTextField)(id, SEL, id);
static void gaxHook_addTextField(UIAlertController *self, SEL _cmd, id handler) {
    gaxOrig_addTextField(self, _cmd, handler);
    gaxMarkDirty(self);
}

__attribute__((constructor)) static void gaxInit(void) {
    @autoreleasepool {
        Class ac = objc_getClass("UIAlertController");
        if (!ac) return;
        MSHookMessageEx(ac, @selector(viewDidLoad), (IMP)gaxHook_viewDidLoad, (IMP *)&gaxOrig_viewDidLoad);
        MSHookMessageEx(ac, @selector(viewWillAppear:), (IMP)gaxHook_viewWillAppear, (IMP *)&gaxOrig_viewWillAppear);
        MSHookMessageEx(ac, @selector(viewDidAppear:), (IMP)gaxHook_viewDidAppear, (IMP *)&gaxOrig_viewDidAppear);
        MSHookMessageEx(ac, @selector(viewDidLayoutSubviews), (IMP)gaxHook_viewDidLayout, (IMP *)&gaxOrig_viewDidLayout);
        MSHookMessageEx(ac, @selector(viewDidDisappear:), (IMP)gaxHook_viewDidDisappear, (IMP *)&gaxOrig_viewDidDisappear);
        MSHookMessageEx(ac, @selector(traitCollectionDidChange:), (IMP)gaxHook_traitChanged, (IMP *)&gaxOrig_traitChanged);
        MSHookMessageEx(ac, @selector(addAction:), (IMP)gaxHook_addAction, (IMP *)&gaxOrig_addAction);
        MSHookMessageEx(ac, @selector(addTextFieldWithConfigurationHandler:), (IMP)gaxHook_addTextField, (IMP *)&gaxOrig_addTextField);
    }
}
