#import "DISaoqiangPatch.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

/* 3.6.0 — 在 3.5.1 (0.5.26 合并版作者原版设置页) 基础上做最小化外观定制:
   - 标题「骚强动态开关」→「全局开关」 (bundle 二进制里已改, 这里兜底)
   - 删除右上角「语言」按钮 (划线文案已在打包阶段裁剪, 这里阻止按钮重建)
   - 界面改为浅色模式背景 (0xF4F4F8 页面 / 白色卡片 / 0xEEF1FF 按钮 / 深色文字)
   - 不改动 0.5.26 的任何开关款式、预览渲染、主题菜单、动效设置
   - 跳过所有 SaoqiangSwitchArt* 视图与其子树, 开关素材颜色 100% 原样 */

static BOOL diQInstalled = NO;

static UIColor *diQHex(unsigned int hex) {
    return [UIColor colorWithRed:((hex >> 16) & 255) / 255.0
                           green:((hex >> 8) & 255) / 255.0
                            blue:(hex & 255) / 255.0
                           alpha:1.0];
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

static BOOL diQIsAuthorArtView(UIView *v) {
    NSString *cn = NSStringFromClass([v class]);
    return [cn hasPrefix:@"SaoqiangSwitchArt"];
}

static void diQHideGradientLayers(UIView *v) {
    @try {
        for (CALayer *layer in v.layer.sublayers) {
            if ([layer isKindOfClass:[CAGradientLayer class]]) {
                layer.hidden = YES;
            }
        }
    } @catch (NSException *e) { }
}

/* 把深色页面元素映射为浅色; isRoot 用于区分页面底色与卡片底色 */
static void diQApplyLightToView(UIView *v, BOOL isRoot) {
    if (!v || diQIsAuthorArtView(v)) return;

    @try {
        UIColor *bg = v.backgroundColor;
        CGFloat lum = 0, alpha = 1;
        if (diQComponents(bg, &lum, &alpha) && alpha > 0.05) {
            if (isRoot) {
                v.backgroundColor = diQHex(0xF4F4F8);
            } else if (lum < 0.45) {
                v.backgroundColor = [v isKindOfClass:[UIButton class]]
                                     ? diQHex(0xEEF1FF) : [UIColor whiteColor];
            } else if (lum < 0.75) {
                v.backgroundColor = diQHex(0xEEF1FF);
            }
        }
    } @catch (NSException *e) { }

    @try {
        CGColorRef border = v.layer.borderColor;
        if (border) {
            const CGFloat *comps = CGColorGetComponents(border);
            size_t n = CGColorGetNumberOfComponents(border);
            CGFloat a = CGColorGetAlpha(border);
            if (n >= 3 && a > 0.05) {
                CGFloat lum = 0.299 * comps[0] + 0.587 * comps[1] + 0.114 * comps[2];
                if (lum < 0.65) v.layer.borderColor = diQHex(0xE5E5EA).CGColor;
            }
        }
    } @catch (NSException *e) { }

    if ([v isKindOfClass:[UILabel class]]) {
        UILabel *lb = (UILabel *)v;
        if (lb.text.length == 0 && lb.attributedText.length == 0) {
            lb.hidden = YES;              /* 划线文案已清空, 塌缩空标签 */
        } else {
            @try {
                CGFloat lum = 0, alpha = 1;
                if (diQComponents(lb.textColor, &lum, &alpha) && lum > 0.5) {
                    lb.textColor = alpha < 0.9 ? diQHex(0x8E8E93) : diQHex(0x1C1C1E);
                }
            } @catch (NSException *e) { }
        }
    } else if ([v isKindOfClass:[UIButton class]]) {
        UIButton *btn = (UIButton *)v;
        @try {
            UIColor *tc = [btn titleColorForState:UIControlStateNormal];
            CGFloat lum = 0, alpha = 1;
            if (diQComponents(tc, &lum, &alpha) && lum > 0.5) {
                [btn setTitleColor:diQHex(0x5B6CF0) forState:UIControlStateNormal];
            }
        } @catch (NSException *e) { }
        if (btn.titleLabel) diQApplyLightToView(btn.titleLabel, NO);
    } else if ([v isKindOfClass:[UISlider class]]) {
        UISlider *sl = (UISlider *)v;
        sl.minimumTrackTintColor = diQHex(0x5B6CF0);
        sl.maximumTrackTintColor = diQHex(0xD1D1D6);
        sl.thumbTintColor = [UIColor whiteColor];
    }

    diQHideGradientLayers(v);
}

static void diQWalk(UIView *v, BOOL isRoot) {
    if (!v || diQIsAuthorArtView(v)) return;
    diQApplyLightToView(v, isRoot);
    /* 复制数组, 防止子视图在遍历中被隐藏/调整 */
    for (UIView *sub in [v.subviews copy]) {
        diQWalk(sub, NO);
    }
}

@implementation DISaoqiangPatch

/* 阻止 0.5.26 控制器重建右上角语言按钮, 其余初始化保持原版 */
+ (void)installIfNeeded {
    if (diQInstalled) return;
    Class cls = NSClassFromString(@"SaoqiangSwitchArtRootListController");
    if (!cls) return;

    SEL langSel = NSSelectorFromString(@"saoqiang_switchart_updateLanguageMenu");
    Method langM = class_getInstanceMethod(cls, langSel);
    if (langM) {
        IMP origIMP = method_getImplementation(langM);
        IMP newIMP = imp_implementationWithBlock(^void(id self) {
            @try {
                ((void (*)(id, SEL))origIMP)(self, langSel);
            } @catch (NSException *e) { }
            @try {
                if ([self isKindOfClass:[UIViewController class]]) {
                    ((UIViewController *)self).navigationItem.rightBarButtonItem = nil;
                }
            } @catch (NSException *e) { }
        });
        method_setImplementation(langM, newIMP);
    }
    diQInstalled = YES;
}

/* push 后调用 (+ 多次延迟兜底), 不 hook 生命周期, 避免 3.2.30 闪退 */
+ (void)applyAppearance:(id)vcObj {
    if (![vcObj isKindOfClass:[UIViewController class]]) return;
    UIViewController *vc = (UIViewController *)vcObj;

    @try {
        vc.navigationItem.title = @"全局开关";
        vc.navigationItem.rightBarButtonItem = nil;
        vc.view.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
    } @catch (NSException *e) { }

    /* 3.5.7: 顶部导航栏/状态栏也改浅色。导航栏属于 UINavigationController 视图树,
       vc.view.overrideUserInterfaceStyle 管不到它; iOS 15+ 的 UINavigationBarAppearance
       会盖掉 barTintColor/backgroundColor, 所以必须同时设置 standard/scrollEdge/compact
       appearance, 并清掉系统深色背景图与 shadowImage。 */
    @try {
        UINavigationController *nav = vc.navigationController;
        UINavigationBar *bar = nav.navigationBar;
        UIColor *lightBar = diQHex(0xF4F4F8);
        NSDictionary *titleAttrs = @{NSForegroundColorAttributeName: diQHex(0x1C1C1E)};

        if (@available(iOS 13.0, *)) {
            nav.view.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
            bar.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
        }
        bar.translucent = NO;
        [bar setBackgroundImage:nil forBarMetrics:UIBarMetricsDefault];
        [bar setBackgroundImage:nil forBarMetrics:UIBarMetricsCompact];
        bar.shadowImage = [UIImage new];
        bar.barStyle = UIBarStyleDefault;
        bar.backgroundColor = lightBar;
        bar.barTintColor = lightBar;
        bar.tintColor = [UIColor systemBlueColor];
        bar.titleTextAttributes = titleAttrs;

        if (@available(iOS 13.0, *)) {
            UINavigationBarAppearance *app = [[UINavigationBarAppearance alloc] init];
            [app configureWithOpaqueBackground];
            app.backgroundColor = lightBar;
            app.backgroundImage = nil;
            app.shadowColor = diQHex(0xE5E5EA);
            app.titleTextAttributes = titleAttrs;
            app.largeTitleTextAttributes = titleAttrs;
            bar.standardAppearance = app;
            bar.scrollEdgeAppearance = app;
            bar.compactAppearance = app;
            if (@available(iOS 15.0, *)) bar.compactScrollEdgeAppearance = app;
        }

        /* 兜底: 若系统仍绘制了深色 _UIBarBackground, 直接把背景视图改浅 */
        for (UIView *bv in bar.subviews) {
            NSString *bn = NSStringFromClass([bv class]);
            if ([bn containsString:@"Background"]) {
                bv.backgroundColor = lightBar;
                for (UIView *inner in bv.subviews) {
                    if ([inner isKindOfClass:[UIImageView class]]) inner.hidden = YES;
                }
            }
        }
        /* 兜底: 标题 label 若仍是白字, 按标题文本精确改深色, 不动蓝色返回按钮 */
        NSString *curTitle = vc.navigationItem.title;
        if (curTitle.length) {
            NSMutableArray<UIView *> *q = [bar.subviews mutableCopy];
            while (q.count) {
                UIView *x = q.firstObject;
                [q removeObjectAtIndex:0];
                [q addObjectsFromArray:x.subviews];
                if ([x isKindOfClass:[UILabel class]]) {
                    UILabel *lb = (UILabel *)x;
                    if ([lb.text isEqualToString:curTitle]) lb.textColor = diQHex(0x1C1C1E);
                }
            }
        }
    } @catch (NSException *e) { }

    /* 3.5.8: 隐藏原版深色背景层。作者 ivar 名带下划线 _saoqiang_switchart_backdrop,
       之前漏写下划线导致一直没隐藏成功; 同时遍历所有 backdrop/background ivar 兜底。 */
    @try {
        Class cls = [vc class];
        unsigned int ivCount = 0;
        Ivar *ivs = class_copyIvarList(cls, &ivCount);
        for (unsigned int i = 0; i < ivCount; i++) {
            const char *nm = ivar_getName(ivs[i]);
            if (!nm) continue;
            NSString *sn = [NSString stringWithUTF8String:nm];
            if ([sn containsString:@"backdrop"] || [sn containsString:@"background"]) {
                id obj = object_getIvar(vc, ivs[i]);
                if ([obj isKindOfClass:[UIView class]]) {
                    ((UIView *)obj).hidden = YES;
                }
            }
        }
        if (ivs) free(ivs);
    } @catch (NSException *e) { }

    /* 3.5.8: 顶部黑色也可能由挂在 window / 导航控制器视图上的深色覆盖层绘制,
       直接把覆盖状态栏+导航栏区域的通栏深色视图改为浅色并隐藏深色渐变/背景图。 */
    @try {
        UIWindow *win = vc.view.window ?: vc.navigationController.view.window;
        if (win) {
            if (@available(iOS 13.0, *)) win.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
            NSMutableArray<UIView *> *q = [win.subviews mutableCopy];
            while (q.count) {
                UIView *v = q.firstObject;
                [q removeObjectAtIndex:0];
                [q addObjectsFromArray:v.subviews];
                if ([v isKindOfClass:[UILabel class]] || [v isKindOfClass:[UIButton class]]) continue;
                CGRect f = [v convertRect:v.bounds toView:win];
                /* 只处理覆盖状态栏+导航栏(顶部约 91pt)的通栏深色层, 不碰下方开关素材 */
                if (f.size.width < win.bounds.size.width * 0.6 || f.origin.y > 140.0) continue;
                BOOL dark = NO;
                CGFloat lum = 0, alpha = 1;
                if (diQComponents(v.backgroundColor, &lum, &alpha) && alpha > 0.3 && lum < 0.38) dark = YES;
                for (CALayer *ly in v.layer.sublayers) {
                    if ([ly isKindOfClass:[CAGradientLayer class]]) dark = YES;
                }
                if (dark) {
                    v.backgroundColor = diQHex(0xF4F4F8);
                    diQHideGradientLayers(v);
                    for (UIView *sv in v.subviews) {
                        if ([sv isKindOfClass:[UIImageView class]]) sv.hidden = YES;
                    }
                    NSLog(@"[DI] 浅色化顶部覆盖层: %@", NSStringFromClass([v class]));
                }
            }
        }
    } @catch (NSException *e) { }

    @try {
        UIView *root = vc.viewIfLoaded;
        if (root) diQWalk(root, YES);
    } @catch (NSException *e) { }

    @try {
        if ([vc respondsToSelector:@selector(tableView)]) {
            UITableView *tv = ((id (*)(id, SEL))objc_msgSend)(vc, @selector(tableView));
            if ([tv isKindOfClass:[UITableView class]]) {
                tv.backgroundColor = diQHex(0xF4F4F8);
                tv.separatorColor = diQHex(0xE5E5EA);
            }
        }
    } @catch (NSException *e) { }
}

@end
