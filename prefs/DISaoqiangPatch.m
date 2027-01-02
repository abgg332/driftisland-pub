#import "DISaoqiangPatch.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

/* 3.5.17 — 全局开关页背景写法重写(对照其他功能页)。
 *
 * 其他功能页为什么不闪: 都是自有控制器, viewDidLoad 里一次性把
 * self.view.backgroundColor 设为 systemGroupedBackgroundColor、卡片设为
 * secondarySystemGroupedBackgroundColor、文字 labelColor —— 全是系统动态色,
 * 不锁 overrideUserInterfaceStyle, 没有定时器, 没有离开还原。页面第一次
 * 显示就是正确外观, 深浅切换由 UIKit 按 trait 自动重绘。
 *
 * 旧写法(<=3.5.16)的问题: push 之后靠 0.08/0.25/0.6/1.2s 延迟兜底 +
 * 0.3s 巡检定时器反复改色, 离开时再把深色原值还原回去。于是进入时
 * 深→浅→深→浅横跳(作者在 viewWillAppear/layout 里重锁 Dark, 巡检再清),
 * 过渡/滚动中改色与系统快照叠出双层重影, pop 时还原让导航栏闪黑条。
 * 十来个版本都在这套机制上打补丁, 本版整套删除。
 *
 * 新写法(与其它页同构, 一次性 + 同步断言, 零定时器/零延迟/零还原):
 * 1. 在作者控制器类上 swizzle setOverrideUserInterfaceStyle: —— 任何
 *    Dark/Light 锁定请求一律改为 Unspecified 交还系统, 作者在
 *    viewDidLoad/viewWillAppear/layout 里重锁也锁不住, trait 永远跟随系统。
 * 2. swizzle viewDidLoad / viewWillAppear / viewDidAppear: 先跑作者原实现,
 *    紧接着在同一调用栈内同步把写死的深色背景/卡片/文字/边框一次性替换为
 *    系统动态色。viewDidLoad 发生在 push 过渡开始之前, 第一帧就是正确外观;
 *    之后颜色全是动态色, 深浅切换 UIKit 自动重绘, 不需要再改。
 * 3. swizzle viewWillLayoutSubviews: 只做廉价同步断言(根视图/导航栏
 *    override 与背景指针相等检查), 作者若在 layout 里写死颜色, 在本帧
 *    绘制前就被纠正, 不会闪一帧。
 * 4. swizzle tableView:willDisplayCell: —— cell 显示前同步适配其子树,
 *    滚动中新出现的 cell 第一帧即正确, 不靠巡检补。
 * 5. 导航栏交还系统默认(与其它页一致), 不再扫描窗口、不再还原。
 * 开关预览动效渲染视图(Scene/Renderer/PengPreview)照旧跳过, 主题不受影响。 */

static BOOL diQInstalled = NO;
static IMP diQOrigViewDidLoad = NULL;
static IMP diQOrigViewWillAppear = NULL;
static IMP diQOrigViewDidAppear = NULL;
static IMP diQOrigViewWillLayout = NULL;
static IMP diQOrigWillDisplayCell = NULL;
static IMP diQSuperSetOverride = NULL;
static IMP diQOrigStatusBarStyle = NULL;

/* 与 Controllers.m 其它页完全相同的配色语义: 全部系统动态色 */
static UIColor *diQPageBG(void)  { return [UIColor systemGroupedBackgroundColor]; }
static UIColor *diQCardBG(void)  { return [UIColor secondarySystemGroupedBackgroundColor]; }
static UIColor *diQFieldBG(void) { return [UIColor tertiarySystemGroupedBackgroundColor]; }
static UIColor *diQTextPrimary(void)   { return [UIColor labelColor]; }
static UIColor *diQTextSecondary(void) { return [UIColor secondaryLabelColor]; }
static UIColor *diQBorder(void)  { return [UIColor separatorColor]; }
static UIColor *diQAccent(void) {
    static UIColor *c; static dispatch_once_t once;
    dispatch_once(&once, ^{
        c = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
            return t.userInterfaceStyle == UIUserInterfaceStyleDark
                ? [UIColor colorWithRed:0x9A/255.0 green:0xA6/255.0 blue:1.0 alpha:1.0]
                : [UIColor colorWithRed:0x5B/255.0 green:0x6C/255.0 blue:0xF0/255.0 alpha:1.0];
        }];
    });
    return c;
}
static UIColor *diQButtonBG(void) {
    static UIColor *c; static dispatch_once_t once;
    dispatch_once(&once, ^{
        c = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
            return t.userInterfaceStyle == UIUserInterfaceStyleDark
                ? [UIColor colorWithRed:0x2C/255.0 green:0x2C/255.0 blue:0x4A/255.0 alpha:1.0]
                : [UIColor colorWithRed:0xEE/255.0 green:0xF1/255.0 blue:1.0 alpha:1.0];
        }];
    });
    return c;
}

/* 已是我们/系统动态色的不再处理(幂等, 且避免对动态色做亮度误判) */
static BOOL diQIsAdaptiveColor(UIColor *c) {
    if (!c) return YES;
    return c == diQPageBG() || c == diQCardBG() || c == diQFieldBG() ||
           c == diQTextPrimary() || c == diQTextSecondary() ||
           c == diQBorder() || c == diQAccent() || c == diQButtonBG() ||
           [c isEqual:[UIColor systemBackgroundColor]] ||
           [c isEqual:[UIColor secondarySystemBackgroundColor]] ||
           [c isEqual:[UIColor tertiarySystemBackgroundColor]] ||
           [c isEqual:[UIColor systemFillColor]] ||
           [c isEqual:[UIColor secondarySystemFillColor]] ||
           [c isEqual:[UIColor tertiaryLabelColor]] ||
           [c isEqual:[UIColor placeholderTextColor]];
}

static BOOL diQComponents(UIColor *c, CGFloat *lum, CGFloat *alpha) {
    if (!c) return NO;
    CGFloat r = 0, g = 0, b = 0, a = 1;
    @try {
        if (![c getRed:&r green:&g blue:&b alpha:&a]) return NO;
    } @catch (NSException *e) { return NO; }
    *lum = 0.299 * r + 0.587 * g + 0.114 * b;
    *alpha = a;
    return YES;
}

/* 只跳过真正绘制开关动效的渲染视图; 卡片容器/预览外壳/滑块仍需适配 */
static BOOL diQIsAuthorArtView(UIView *v) {
    NSString *cn = NSStringFromClass([v class]);
    return [cn containsString:@"Scene"] || [cn containsString:@"Renderer"] ||
           [cn containsString:@"PengPreview"];
}

static void diQHideGradients(UIView *v) {
    @try {
        for (CALayer *ly in v.layer.sublayers)
            if ([ly isKindOfClass:[CAGradientLayer class]]) ly.hidden = YES;
    } @catch (NSException *e) { }
}

/* 一次性把作者写死的深色映射为系统动态色。只在同步介入点调用,
   不记录原值、不还原 —— 换上的全是动态色, 离开页面也无需恢复。 */
static void diQAdaptView(UIView *v, BOOL isRoot) {
    if (!v || diQIsAuthorArtView(v)) return;
    @try {
        if (v.overrideUserInterfaceStyle != UIUserInterfaceStyleUnspecified)
            v.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
    } @catch (NSException *e) { }

    @try {
        UIColor *bg = v.backgroundColor;
        if (isRoot) {
            if (bg != diQPageBG()) v.backgroundColor = diQPageBG();
        } else if (!diQIsAdaptiveColor(bg)) {
            CGFloat lum = 0, alpha = 1;
            if (diQComponents(bg, &lum, &alpha) && alpha > 0.05) {
                if (lum < 0.45)
                    v.backgroundColor = [v isKindOfClass:[UIButton class]] ? diQButtonBG() : diQCardBG();
                else if (lum < 0.75)
                    v.backgroundColor = diQButtonBG();
            } else if (v.layer.backgroundColor) {
                /* view.backgroundColor 为空但 layer 写死深色(作者卡片常见写法) */
                CGColorRef lbg = v.layer.backgroundColor;
                const CGFloat *comps = CGColorGetComponents(lbg);
                size_t n = CGColorGetNumberOfComponents(lbg);
                if (n >= 3 && CGColorGetAlpha(lbg) > 0.05) {
                    CGFloat lum = 0.299 * comps[0] + 0.587 * comps[1] + 0.114 * comps[2];
                    if (lum < 0.45) {
                        v.layer.backgroundColor = nil;
                        v.backgroundColor = [v isKindOfClass:[UIButton class]] ? diQButtonBG() : diQCardBG();
                    }
                }
            }
        }
    } @catch (NSException *e) { }

    @try {
        CGColorRef border = v.layer.borderColor;
        if (border) {
            const CGFloat *comps = CGColorGetComponents(border);
            size_t n = CGColorGetNumberOfComponents(border);
            if (n >= 3 && CGColorGetAlpha(border) > 0.05) {
                CGFloat lum = 0.299 * comps[0] + 0.587 * comps[1] + 0.114 * comps[2];
                if (lum < 0.65) {
                    CGColorRef want = [diQBorder() resolvedColorWithTraitCollection:v.traitCollection].CGColor;
                    if (!CGColorEqualToColor(border, want)) v.layer.borderColor = want;
                }
            }
        }
    } @catch (NSException *e) { }

    if ([v isKindOfClass:[UILabel class]]) {
        UILabel *lb = (UILabel *)v;
        if (lb.text.length == 0 && lb.attributedText.length == 0) {
            lb.hidden = YES;   /* 划线文案已清空, 塌缩空标签 */
        } else if (!diQIsAdaptiveColor(lb.textColor)) {
            @try {
                CGFloat lum = 0, alpha = 1;
                if (diQComponents(lb.textColor, &lum, &alpha) && lum > 0.5)
                    lb.textColor = alpha < 0.9 ? diQTextSecondary() : diQTextPrimary();
            } @catch (NSException *e) { }
        }
    } else if ([v isKindOfClass:[UIButton class]]) {
        UIButton *btn = (UIButton *)v;
        @try {
            UIColor *tc = [btn titleColorForState:UIControlStateNormal];
            CGFloat lum = 0, alpha = 1;
            if (!diQIsAdaptiveColor(tc) && diQComponents(tc, &lum, &alpha) && lum > 0.5)
                [btn setTitleColor:diQAccent() forState:UIControlStateNormal];
        } @catch (NSException *e) { }
        if (btn.titleLabel) diQAdaptView(btn.titleLabel, NO);
    } else if ([v isKindOfClass:[UISlider class]]) {
        UISlider *sl = (UISlider *)v;
        if (sl.minimumTrackTintColor != diQAccent()) sl.minimumTrackTintColor = diQAccent();
        if (sl.maximumTrackTintColor != diQFieldBG()) sl.maximumTrackTintColor = diQFieldBG();
        if (sl.thumbTintColor != diQCardBG()) sl.thumbTintColor = diQCardBG();
    }

    /* 作者固定的深色渐变光晕在浅色下发黑, 隐藏后由动态背景统一呈现 */
    diQHideGradients(v);
}

static void diQWalk(UIView *v, BOOL isRoot) {
    if (!v || diQIsAuthorArtView(v)) return;
    diQAdaptView(v, isRoot);
    for (UIView *sub in [v.subviews copy]) diQWalk(sub, NO);
}

/* 3.5.18 — 顶部导航栏/状态栏自适应。
   3.5.17 只清了 navigationBar 本身的 appearance, 但作者把黑色背景+
   白色标题写死在 navigationItem.standardAppearance/scrollEdgeAppearance
   (iOS 15 每页 appearance, 优先级高于 bar 本身), 所以页面主体已自适应、
   顶部仍黑。修法: 无条件把 bar 与 navigationItem 的三套 appearance
   全部设为与其它页一致的系统动态色(页面色背景+labelColor 标题),
   不再做"检测到深色才清"的条件判断。appearance 里的全是动态色,
   深浅切换 UIKit 自动重绘; 离开本页后共享 bar 保持系统自适应,
   与其它页一致, 不污染上一页。 */
/* 3.5.19 — 去掉导航栏下方交接处分隔线。只在本页的 navigationItem
   appearance 上把 shadowColor 设 clearColor (每页 appearance 优先级
   高于 bar 本身); bar 本身保留 separatorColor, 离开本页后其它页
   (navigationItem 未设 appearance) 导航栏保持原样, 线不受影响。 */
static UINavigationBarAppearance *diQNavAppearance(BOOL hideSeparator) {
    static UINavigationBarAppearance *app;
    static UINavigationBarAppearance *appNoSeparator;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        app = [UINavigationBarAppearance new];
        [app configureWithOpaqueBackground];
        app.backgroundColor = diQPageBG();
        app.shadowColor = diQBorder();
        app.titleTextAttributes = @{NSForegroundColorAttributeName: diQTextPrimary()};
        app.largeTitleTextAttributes = @{NSForegroundColorAttributeName: diQTextPrimary()};
        appNoSeparator = [UINavigationBarAppearance new];
        [appNoSeparator configureWithOpaqueBackground];
        appNoSeparator.backgroundColor = diQPageBG();
        appNoSeparator.shadowColor = [UIColor clearColor];
        appNoSeparator.titleTextAttributes = @{NSForegroundColorAttributeName: diQTextPrimary()};
        appNoSeparator.largeTitleTextAttributes = @{NSForegroundColorAttributeName: diQTextPrimary()};
    });
    return hideSeparator ? appNoSeparator : app;
}

static void diQAdaptNavBar(UIViewController *vc) {
    @try {
        UINavigationController *nav = vc.navigationController;
        if (nav && nav.overrideUserInterfaceStyle != UIUserInterfaceStyleUnspecified)
            nav.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
        /* 每页 appearance: 作者写死黑色的位置, 无条件覆盖为自适应 */
        UINavigationItem *item = vc.navigationItem;
        if (@available(iOS 13.0, *)) {
            UINavigationBarAppearance *app = diQNavAppearance(YES);
            if (item.standardAppearance != app) item.standardAppearance = app;
            if (item.scrollEdgeAppearance != app) item.scrollEdgeAppearance = app;
            if (item.compactAppearance != app) item.compactAppearance = app;
        }
        if (!nav) return;
        UINavigationBar *bar = nav.navigationBar;
        if (bar.overrideUserInterfaceStyle != UIUserInterfaceStyleUnspecified)
            bar.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
        if (bar.barStyle != UIBarStyleDefault) bar.barStyle = UIBarStyleDefault;
        if (bar.titleTextAttributes) bar.titleTextAttributes = nil;
        if (bar.barTintColor) bar.barTintColor = nil;
        if (bar.backgroundColor) bar.backgroundColor = nil;
        if (bar.tintColor != diQAccent()) bar.tintColor = diQAccent();
        if (@available(iOS 13.0, *)) {
            UINavigationBarAppearance *app = diQNavAppearance(NO);
            if (bar.standardAppearance != app) bar.standardAppearance = app;
            if (bar.scrollEdgeAppearance != app) bar.scrollEdgeAppearance = app;
            if (bar.compactAppearance != app) bar.compactAppearance = app;
        }
    } @catch (NSException *e) { }
}

/* 同步适配整页: 在 viewDidLoad/viewWillAppear/viewDidAppear 的原实现
   返回后立即执行, 同一调用栈、下一帧绘制之前完成。 */
static void diQAdaptPage(UIViewController *vc) {
    @try {
        vc.navigationItem.title = @"全局开关";
        vc.navigationItem.rightBarButtonItem = nil;
        if (vc.overrideUserInterfaceStyle != UIUserInterfaceStyleUnspecified)
            vc.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
    } @catch (NSException *e) { }

    /* 作者的 backdrop/background 背景层同样换动态页面色 */
    @try {
        unsigned int ivCount = 0;
        Ivar *ivs = class_copyIvarList([vc class], &ivCount);
        for (unsigned int i = 0; i < ivCount; i++) {
            const char *nm = ivar_getName(ivs[i]);
            if (!nm) continue;
            NSString *sn = [NSString stringWithUTF8String:nm];
            if ([sn containsString:@"backdrop"] || [sn containsString:@"background"]) {
                id obj = object_getIvar(vc, ivs[i]);
                if ([obj isKindOfClass:[UIView class]]) {
                    UIView *bv = (UIView *)obj;
                    if (bv.backgroundColor != diQPageBG()) bv.backgroundColor = diQPageBG();
                    diQHideGradients(bv);
                }
            }
        }
        if (ivs) free(ivs);
    } @catch (NSException *e) { }

    UIView *root = vc.viewIfLoaded;
    if (root) diQWalk(root, YES);

    @try {
        if ([vc respondsToSelector:@selector(tableView)]) {
            UITableView *tv = ((id (*)(id, SEL))objc_msgSend)(vc, @selector(tableView));
            if ([tv isKindOfClass:[UITableView class]]) {
                if (tv.backgroundColor != diQPageBG()) tv.backgroundColor = diQPageBG();
                if (tv.separatorColor != diQBorder()) tv.separatorColor = diQBorder();
            }
        }
    } @catch (NSException *e) { }

    diQAdaptNavBar(vc);
    @try { [vc setNeedsStatusBarAppearanceUpdate]; } @catch (NSException *e) { }
}

/* ---- swizzle 介入点(只装在作者控制器自身类上, 绝不改父类) ---- */

/* 作者任何 Dark/Light 锁定请求一律改 Unspecified: trait 永远跟随系统,
   这是横跳的根源, 在 setter 层截断后无需再巡检清锁定。 */
static void diQSetOverrideHook(id self, SEL _cmd, UIUserInterfaceStyle style) {
    (void)style;
    if (diQSuperSetOverride)
        ((void (*)(id, SEL, UIUserInterfaceStyle))diQSuperSetOverride)(
            self, _cmd, UIUserInterfaceStyleUnspecified);
}

static void diQViewDidLoadHook(id self, SEL _cmd) {
    if (diQOrigViewDidLoad) ((void (*)(id, SEL))diQOrigViewDidLoad)(self, _cmd);
    diQAdaptPage((UIViewController *)self);
}
static void diQViewWillAppearHook(id self, SEL _cmd, BOOL animated) {
    if (diQOrigViewWillAppear) ((void (*)(id, SEL, BOOL))diQOrigViewWillAppear)(self, _cmd, animated);
    diQAdaptPage((UIViewController *)self);
}
static void diQViewDidAppearHook(id self, SEL _cmd, BOOL animated) {
    if (diQOrigViewDidAppear) ((void (*)(id, SEL, BOOL))diQOrigViewDidAppear)(self, _cmd, animated);
    diQAdaptPage((UIViewController *)self);
}
/* layout 阶段同步断言: 作者若在 layout 里写死根背景/导航栏深色,
   在本帧绘制前纠正, 不闪帧。只做指针相等廉价检查, 不整树遍历。 */
static void diQViewWillLayoutHook(id self, SEL _cmd) {
    if (diQOrigViewWillLayout) ((void (*)(id, SEL))diQOrigViewWillLayout)(self, _cmd);
    @try {
        UIViewController *vc = (UIViewController *)self;
        UIView *root = vc.viewIfLoaded;
        if (root && root.backgroundColor != diQPageBG())
            root.backgroundColor = diQPageBG();
        diQAdaptNavBar(vc);
    } @catch (NSException *e) { }
}
/* 状态栏文字交还系统默认: 浅色模式深色字、深色模式浅色字。
   作者若重写 preferredStatusBarStyle 返回 LightContent, 浅色顶部会白字看不见。 */
static UIStatusBarStyle diQStatusBarStyleHook(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return UIStatusBarStyleDefault;
}
/* cell 显示前同步适配: 滚动中新 cell 第一帧即正确 */
static void diQWillDisplayCellHook(id self, SEL _cmd, UITableView *tv,
                                   UITableViewCell *cell, NSIndexPath *ip) {
    if (diQOrigWillDisplayCell)
        ((void (*)(id, SEL, UITableView *, UITableViewCell *, NSIndexPath *))diQOrigWillDisplayCell)(
            self, _cmd, tv, cell, ip);
    @try { diQWalk(cell, NO); } @catch (NSException *e) { }
}

static void diQSwizzle(Class cls, SEL sel, IMP hook, IMP *origOut, const char *types) {
    @try {
        if (class_addMethod(cls, sel, hook, types)) {
            /* 作者类未重写: 原实现即父类实现 */
            *origOut = class_getMethodImplementation(class_getSuperclass(cls), sel);
        } else {
            Method m = class_getInstanceMethod(cls, sel);
            if (m) {
                *origOut = method_getImplementation(m);
                method_setImplementation(m, hook);
            }
        }
    } @catch (NSException *e) { }
}

@implementation DISaoqiangPatch

+ (void)installIfNeeded {
    if (diQInstalled) return;
    Class cls = NSClassFromString(@"SaoqiangSwitchArtRootListController");
    if (!cls) return;

    /* 阻止原版重建右上角语言按钮, 其余初始化保持原版 */
    SEL langSel = NSSelectorFromString(@"saoqiang_switchart_updateLanguageMenu");
    Method langM = class_getInstanceMethod(cls, langSel);
    if (langM) {
        IMP origIMP = method_getImplementation(langM);
        IMP newIMP = imp_implementationWithBlock(^void(id self) {
            @try {
                ((void (*)(id, SEL))origIMP)(self, langSel);
            } @catch (NSException *e) { }
            @try {
                if ([self isKindOfClass:[UIViewController class]])
                    ((UIViewController *)self).navigationItem.rightBarButtonItem = nil;
            } @catch (NSException *e) { }
        });
        method_setImplementation(langM, newIMP);
    }

    /* 背景重写: 同步介入点全部装在作者类上 */
    if (@available(iOS 13.0, *)) {
        SEL ovrSel = @selector(setOverrideUserInterfaceStyle:);
        if (class_addMethod(cls, ovrSel, (IMP)diQSetOverrideHook, "v@:q"))
            diQSuperSetOverride = class_getMethodImplementation(class_getSuperclass(cls), ovrSel);
    }
    diQSwizzle(cls, @selector(viewDidLoad), (IMP)diQViewDidLoadHook,
               &diQOrigViewDidLoad, "v@:");
    diQSwizzle(cls, @selector(viewWillAppear:), (IMP)diQViewWillAppearHook,
               &diQOrigViewWillAppear, "v@:B");
    diQSwizzle(cls, @selector(viewDidAppear:), (IMP)diQViewDidAppearHook,
               &diQOrigViewDidAppear, "v@:B");
    diQSwizzle(cls, @selector(viewWillLayoutSubviews), (IMP)diQViewWillLayoutHook,
               &diQOrigViewWillLayout, "v@:");
    diQSwizzle(cls, @selector(preferredStatusBarStyle), (IMP)diQStatusBarStyleHook,
               &diQOrigStatusBarStyle, "q@:");
    diQSwizzle(cls, @selector(tableView:willDisplayCell:forRowAtIndexPath:),
               (IMP)diQWillDisplayCellHook, &diQOrigWillDisplayCell, "v@:@@@");

    diQInstalled = YES;
}

/* 兼容旧调用点: 现在只是同步适配一次, 无延迟、无定时器。
   真正的介入在 installIfNeeded 的 swizzle 里, push 前就已生效。 */
+ (void)applyAppearance:(id)vcObj {
    if ([vcObj isKindOfClass:[UIViewController class]])
        diQAdaptPage((UIViewController *)vcObj);
}

+ (void)restoreAppearance:(id)vcObj {
    /* 3.5.17 起无还原机制: 换上的全是系统动态色, 与其它页一致 */
    (void)vcObj;
}

@end
