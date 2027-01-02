#import "DISaoqiangPatch.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

/* 3.5.10 — 在 3.5.1 (0.5.26 合并版作者原版设置页) 基础上做最小化外观定制:
   - 标题「骚强动态开关」→「全局开关」 (bundle 二进制里已改, 这里兜底)
   - 删除右上角「语言」按钮 (划线文案已在打包阶段裁剪, 这里阻止按钮重建)
   - 界面改为浅色模式背景 (0xF4F4F8 页面 / 白色卡片 / 0xEEF1FF 按钮 / 深色文字)
   - 3.5.10: 顶上黑块来自窗口层深色覆盖视图。进入本页时仅「隐藏」它(不改颜色,
     不改共享导航栏 appearance / overrideUserInterfaceStyle), 离开本页立即恢复,
     确保其他页面完全不受影响; 同时写一份视图诊断日志便于精确核对。 */

static BOOL diQInstalled = NO;
static IMP diQOrigViewWillDisappear = NULL;
static IMP diQSuperViewWillDisappear = NULL;
static NSString *const diQHiddenKey = @"di_sq_hidden_top_views";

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
            if ([layer isKindOfClass:[CAGradientLayer class]]) layer.hidden = YES;
        }
    } @catch (NSException *e) { }
}

static void diQLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void diQLog(NSString *fmt, ...) {
    @try {
        va_list ap; va_start(ap, fmt);
        NSString *line = [[NSString alloc] initWithFormat:fmt arguments:ap];
        va_end(ap);
        NSString *path = @"/var/mobile/灵动岛/driftisland.log";
        NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
        NSString *out = [NSString stringWithFormat:@"[SQ顶栏] %@\n", line];
        if (!h) { [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL]; return; }
        @try { [h seekToEndOfFile]; [h writeData:[out dataUsingEncoding:NSUTF8StringEncoding]]; } @catch (NSException *e) {}
        [h closeFile];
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
            lb.hidden = YES;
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
    for (UIView *sub in [v.subviews copy]) {
        diQWalk(sub, NO);
    }
}

/* 3.5.10: 先恢复上次隐藏的窗口层视图(幂等, 重复调用不会叠加) */
static void diQRestoreHiddenViews(id vcObj) {
    @try {
        NSArray<UIView *> *old = objc_getAssociatedObject(vcObj, (__bridge const void *)diQHiddenKey);
        for (UIView *v in old) v.hidden = NO;
        objc_setAssociatedObject(vcObj, (__bridge const void *)diQHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } @catch (NSException *e) { }
}

/* 3.5.10: 只隐藏窗口顶部覆盖状态栏+导航栏的深色背景层, 不改任何颜色/外观;
   记录到关联对象, 离开页面时还原。 */
static void diQHideWindowTopDarkLayer(UIViewController *vc) {
    diQRestoreHiddenViews(vc);
    @try {
        UINavigationController *nav = vc.navigationController;
        UIWindow *win = vc.view.window ?: nav.view.window;
        if (!win) return;
        UINavigationBar *bar = nav.navigationBar;
        UIView *navView = nav.view;
        UIView *rootView = win.rootViewController.view;

        NSMutableArray<UIView *> *hidden = [NSMutableArray array];
        NSMutableArray<UIView *> *q = [win.subviews mutableCopy];
        while (q.count) {
            UIView *v = q.firstObject;
            [q removeObjectAtIndex:0];
            [q addObjectsFromArray:v.subviews];

            if ([v isKindOfClass:[UILabel class]] || [v isKindOfClass:[UIButton class]]) continue;
            if (v == bar || v == navView || v == rootView || v == vc.view) continue;
            NSString *cn = NSStringFromClass([v class]);
            if ([cn hasPrefix:@"UIStatusBar"]) continue;

            CGRect f = [v convertRect:v.bounds toView:win];
            if (f.size.width < win.bounds.size.width * 0.8 || f.origin.y > 140.0) continue;

            BOOL dark = NO;
            CGFloat lum = 0, alpha = 1;
            if (diQComponents(v.backgroundColor, &lum, &alpha) && alpha > 0.5 && lum < 0.35) dark = YES;
            BOOL hasGradient = NO;
            for (CALayer *ly in v.layer.sublayers) {
                if ([ly isKindOfClass:[CAGradientLayer class]] && !ly.hidden) hasGradient = YES;
            }
            if (!dark && !hasGradient) continue;

            diQLog(@"候选顶部深色层 %@ frame=%@ bg=%@ hidden=%d grad=%d",
                   cn, NSStringFromCGRect(f), v.backgroundColor, v.hidden, hasGradient);

            BOOL hasControl = NO;
            for (UIView *sv in v.subviews) {
                if ([sv isKindOfClass:[UIButton class]] || [sv isKindOfClass:[UILabel class]]) { hasControl = YES; break; }
            }
            if (!hasControl) {
                v.hidden = YES;
                [hidden addObject:v];
                diQLog(@"  -> 已隐藏 %@", cn);
            } else {
                v.backgroundColor = diQHex(0xF4F4F8);
                diQHideGradientLayers(v);
                [hidden addObject:v];
                diQLog(@"  -> 仅浅色化 %@", cn);
            }
        }
        if (hidden.count) {
            objc_setAssociatedObject(vc, (__bridge const void *)diQHiddenKey, hidden,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } @catch (NSException *e) {
        diQLog(@"处理异常: %@", e.reason);
    }
}

static void diQViewWillDisappearHook(id self, SEL _cmd, BOOL animated) {
    IMP orig = diQOrigViewWillDisappear ?: diQSuperViewWillDisappear;
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, animated);
    diQRestoreHiddenViews(self);
}

/* 只在作者控制器自身类上加/改方法, 绝不修改父类(UIViewController/PSListController) */
static void diQInstallDisappearHook(id vcObj) {
    if (diQOrigViewWillDisappear || diQSuperViewWillDisappear) return;
    @try {
        Class cls = [vcObj class];
        SEL sel = @selector(viewWillDisappear:);
        if (class_addMethod(cls, sel, (IMP)diQViewWillDisappearHook, "v@:B")) {
            Class sup = class_getSuperclass(cls);
            diQSuperViewWillDisappear = class_getMethodImplementation(sup, sel);
        } else {
            Method m = class_getInstanceMethod(cls, sel);
            if (m) {
                diQOrigViewWillDisappear = method_getImplementation(m);
                method_setImplementation(m, (IMP)diQViewWillDisappearHook);
            }
        }
    } @catch (NSException *e) { }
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

/* push 后调用 (+ 多次延迟兜底), 不 hook viewDidLoad/viewWillAppear, 避免 3.2.30 闪退 */
+ (void)applyAppearance:(id)vcObj {
    if (![vcObj isKindOfClass:[UIViewController class]]) return;
    UIViewController *vc = (UIViewController *)vcObj;
    diQInstallDisappearHook(vc);

    @try {
        vc.navigationItem.title = @"全局开关";
        vc.navigationItem.rightBarButtonItem = nil;
        vc.view.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
    } @catch (NSException *e) { }

    @try {
        UINavigationBar *bar = vc.navigationController.navigationBar;
        bar.barStyle = UIBarStyleDefault;
        bar.backgroundColor = diQHex(0xF4F4F8);
        bar.barTintColor = diQHex(0xF4F4F8);
        bar.tintColor = [UIColor systemBlueColor];
        bar.titleTextAttributes = @{NSForegroundColorAttributeName: diQHex(0x1C1C1E)};
    } @catch (NSException *e) { }

    /* 隐藏原版深色背景层(作者 ivar 带下划线 _saoqiang_switchart_backdrop) */
    @try {
        unsigned int ivCount = 0;
        Ivar *ivs = class_copyIvarList([vc class], &ivCount);
        for (unsigned int i = 0; i < ivCount; i++) {
            const char *nm = ivar_getName(ivs[i]);
            if (!nm) continue;
            NSString *sn = [NSString stringWithUTF8String:nm];
            if ([sn containsString:@"backdrop"] || [sn containsString:@"background"]) {
                id obj = object_getIvar(vc, ivs[i]);
                if ([obj isKindOfClass:[UIView class]]) ((UIView *)obj).hidden = YES;
            }
        }
        if (ivs) free(ivs);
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

    /* 3.5.10: 最后处理窗口层深色覆盖(离开本页时自动恢复) */
    diQHideWindowTopDarkLayer(vc);
}

+ (void)restoreAppearance:(id)vcObj {
    diQRestoreHiddenViews(vcObj);
}

@end
