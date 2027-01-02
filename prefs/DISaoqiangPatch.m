#import "DISaoqiangPatch.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

/* 3.5.13 — 在 3.5.1 (0.5.26 作者原版设置页) 基础上的最小化外观定制。
   修复「锁死浅色、不跟随系统深浅色」:
   - 不再设置 overrideUserInterfaceStyle = Light (改为 Unspecified, 交还系统)
   - 不再把 barStyle / titleTextAttributes / 背景色写死成浅色常量
   - 不再每 0.12s 把顶栏强行压成浅色; 改为动态 UIColor (colorWithDynamicProvider),
     浅色/深色两套配色随 trait 自动重绘, 切系统外观时 UIKit 自行更新
   - 保留: 标题「全局开关」、阻止语言按钮重建、裁剪空标签、跳过 SaoqiangSwitchArt* 素材
   - 所有改动离开页面时按记录精确还原, 不影响其他设置页 */

static BOOL diQInstalled = NO;
static IMP diQOrigViewDidDisappear = NULL;
static IMP diQSuperViewDidDisappear = NULL;
static NSString *const diQRestoreKey = @"di_sq_restore_map";
static NSTimer *diQGuardTimer = nil;
static __weak UIViewController *diQGuardVC = nil;

static UIColor *diQHex(unsigned int hex) {
    return [UIColor colorWithRed:((hex >> 16) & 255) / 255.0
                           green:((hex >> 8) & 255) / 255.0
                            blue:(hex & 255) / 255.0
                           alpha:1.0];
}

/* 所有页面配色均为动态色, 由当前 traitCollection 决定, 不锁死任何模式 */
static UIColor *diQDynamic(unsigned int light, unsigned int dark) {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return diQHex(traits.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light);
    }];
}

static UIColor *diQPageBG(void) {
    static UIColor *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = diQDynamic(0xF4F4F8, 0x000000); });
    return c;
}
static UIColor *diQCardBG(void) {
    static UIColor *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = diQDynamic(0xFFFFFF, 0x1C1C1E); });
    return c;
}
static UIColor *diQButtonBG(void) {
    static UIColor *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = diQDynamic(0xEEF1FF, 0x2C2C4A); });
    return c;
}
static UIColor *diQBorder(void) {
    static UIColor *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = diQDynamic(0xE5E5EA, 0x38383A); });
    return c;
}
static UIColor *diQTextPrimary(void) {
    static UIColor *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = diQDynamic(0x1C1C1E, 0xFFFFFF); });
    return c;
}
static UIColor *diQTextSecondary(void) {
    static UIColor *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = diQDynamic(0x8E8E93, 0x98989F); });
    return c;
}
static UIColor *diQAccent(void) {
    static UIColor *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = diQDynamic(0x5B6CF0, 0x9AA6FF); });
    return c;
}
static UIColor *diQTrack(void) {
    static UIColor *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = diQDynamic(0xD1D1D6, 0x48484A); });
    return c;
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

/* 只跳过真正绘制开关动效的渲染视图; 作者页面里的卡片容器、预览外壳、
   滑块等仍需做深浅色自适应, 否则系统浅色时下半页仍是作者写死的黑卡片 */
static BOOL diQIsAuthorArtView(UIView *v) {
    NSString *cn = NSStringFromClass([v class]);
    return [cn containsString:@"Scene"] || [cn containsString:@"Renderer"] ||
           [cn containsString:@"PengPreview"];
}

static void diQLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void diQLog(NSString *fmt, ...) {
    @try {
        va_list ap; va_start(ap, fmt);
        NSString *line = [[NSString alloc] initWithFormat:fmt arguments:ap];
        va_end(ap);
        NSString *path = @"/var/mobile/灵动岛/driftisland.log";
        NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
        NSString *out = [NSString stringWithFormat:@"[SQ外观] %@\n", line];
        if (!h) { [out writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL]; return; }
        @try { [h seekToEndOfFile]; [h writeData:[out dataUsingEncoding:NSUTF8StringEncoding]]; } @catch (NSException *e) {}
        [h closeFile];
    } @catch (NSException *e) { }
}

/* 按 key 去重记录最初状态, 离开页面时精确还原 */
static void diQRecord(id vcObj, NSString *key, NSDictionary *rec) {
    @try {
        NSMutableDictionary *map = objc_getAssociatedObject(vcObj, (__bridge const void *)diQRestoreKey);
        if (!map) {
            map = [NSMutableDictionary dictionary];
            objc_setAssociatedObject(vcObj, (__bridge const void *)diQRestoreKey, map,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!map[key]) map[key] = rec;
    } @catch (NSException *e) { }
}

static void diQSetBG(id vcObj, UIView *v, UIColor *newColor) {
    if (!v) return;
    UIColor *old = v.backgroundColor;
    if ([old isEqual:newColor]) return;
    diQRecord(vcObj, [NSString stringWithFormat:@"bg:%p", v],
              @{@"kind": @"bg", @"view": v, @"color": old ?: [NSNull null]});
    v.backgroundColor = newColor;
}

static void diQSetHidden(id vcObj, UIView *v, BOOL hidden) {
    if (!v || v.hidden == hidden) return;
    diQRecord(vcObj, [NSString stringWithFormat:@"hidden:%p", v],
              @{@"kind": @"hidden", @"view": v});
    v.hidden = hidden;
}

static void diQHideGradients(id vcObj, UIView *v) {
    @try {
        for (CALayer *ly in v.layer.sublayers) {
            if ([ly isKindOfClass:[CAGradientLayer class]] && !ly.hidden) {
                diQRecord(vcObj, [NSString stringWithFormat:@"grad:%p", ly],
                          @{@"kind": @"grad", @"layer": ly});
                ly.hidden = YES;
            }
        }
    } @catch (NSException *e) { }
}

/* 把作者深色视图映射为系统动态配色; 角色判定仅在首次进入时做, 颜色本身跟随 trait */
static void diQApplyAdaptiveToView(id vcObj, UIView *v, BOOL isRoot) {
    if (!v || diQIsAuthorArtView(v)) return;

    @try {
        UIColor *bg = v.backgroundColor;
        CGFloat lum = 0, alpha = 1;
        if (diQComponents(bg, &lum, &alpha) && alpha > 0.05) {
            UIColor *target = nil;
            if (isRoot) {
                target = diQPageBG();
            } else if (lum < 0.45) {
                target = [v isKindOfClass:[UIButton class]] ? diQButtonBG() : diQCardBG();
            } else if (lum < 0.75) {
                target = diQButtonBG();
            }
            if (target) diQSetBG(vcObj, v, target);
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
                if (lum < 0.65) {
                    UIColor *old = [UIColor colorWithCGColor:border];
                    diQRecord(vcObj, [NSString stringWithFormat:@"border:%p", v],
                              @{@"kind": @"border", @"view": v, @"color": old});
                    v.layer.borderColor = diQBorder().CGColor;
                }
            }
        }
    } @catch (NSException *e) { }

    if ([v isKindOfClass:[UILabel class]]) {
        UILabel *lb = (UILabel *)v;
        if (lb.text.length == 0 && lb.attributedText.length == 0) {
            diQSetHidden(vcObj, lb, YES);   /* 划线文案已清空, 塌缩空标签 */
        } else {
            @try {
                CGFloat lum = 0, alpha = 1;
                if (diQComponents(lb.textColor, &lum, &alpha) && lum > 0.5) {
                    UIColor *old = lb.textColor;
                    diQRecord(vcObj, [NSString stringWithFormat:@"text:%p", lb],
                              @{@"kind": @"text", @"label": lb, @"color": old ?: [NSNull null]});
                    lb.textColor = alpha < 0.9 ? diQTextSecondary() : diQTextPrimary();
                }
            } @catch (NSException *e) { }
        }
    } else if ([v isKindOfClass:[UIButton class]]) {
        UIButton *btn = (UIButton *)v;
        @try {
            UIColor *tc = [btn titleColorForState:UIControlStateNormal];
            CGFloat lum = 0, alpha = 1;
            if (diQComponents(tc, &lum, &alpha) && lum > 0.5) {
                diQRecord(vcObj, [NSString stringWithFormat:@"btn:%p", btn],
                          @{@"kind": @"btn", @"button": btn, @"color": tc ?: [NSNull null]});
                [btn setTitleColor:diQAccent() forState:UIControlStateNormal];
            }
        } @catch (NSException *e) { }
        if (btn.titleLabel) diQApplyAdaptiveToView(vcObj, btn.titleLabel, NO);
    } else if ([v isKindOfClass:[UISlider class]]) {
        UISlider *sl = (UISlider *)v;
        diQRecord(vcObj, [NSString stringWithFormat:@"slider:%p", sl],
                  @{@"kind": @"slider", @"slider": sl,
                    @"min": sl.minimumTrackTintColor ?: [NSNull null],
                    @"max": sl.maximumTrackTintColor ?: [NSNull null],
                    @"thumb": sl.thumbTintColor ?: [NSNull null]});
        sl.minimumTrackTintColor = diQAccent();
        sl.maximumTrackTintColor = diQTrack();
        sl.thumbTintColor = diQCardBG();
    }

    /* 作者固定的深色渐变光晕在浅色下会发黑, 隐藏后由动态背景统一呈现 */
    diQHideGradients(vcObj, v);
}

static void diQWalk(id vcObj, UIView *v, BOOL isRoot) {
    if (!v || diQIsAuthorArtView(v)) return;
    diQApplyAdaptiveToView(vcObj, v, isRoot);
    for (UIView *sub in [v.subviews copy]) {
        diQWalk(vcObj, sub, NO);
    }
}

/* 标题「全局开关」文字: 用 [UIColor labelColor] 动态色, 浅色黑 / 深色白 */
static void diQSetDynamicTitle(id vcObj, UILabel *lb) {
    if (!lb) return;
    NSString *txt = lb.text ?: lb.attributedText.string;
    if (txt.length == 0 || (![txt containsString:@"全局开关"] && ![txt containsString:@"骚强动态开关"])) return;
    @try {
        NSAttributedString *oldAttr = lb.attributedText;
        UIColor *oldColor = lb.textColor;
        UIColor *dyn = diQTextPrimary();
        diQRecord(vcObj, [NSString stringWithFormat:@"title:%p", lb],
                  @{@"kind": @"title", @"label": lb,
                    @"color": oldColor ?: [NSNull null],
                    @"attr": oldAttr ?: [NSNull null]});
        if (oldAttr.length) {
            NSMutableAttributedString *m = [[NSMutableAttributedString alloc] initWithAttributedString:oldAttr];
            [m addAttribute:NSForegroundColorAttributeName value:dyn range:NSMakeRange(0, m.length)];
            lb.attributedText = m;
        } else {
            lb.textColor = dyn;
        }
    } @catch (NSException *e) { }
}

/* 只在本页处理三类东西: 标题动态色、hairline 细线、作者顶部深色覆盖层(改动态色, 不隐藏)
   不碰任何共享 appearance, 不锁 overrideUserInterfaceStyle, 不锁 barStyle */
static void diQFixTop(id vcObj, UIViewController *vc) {
    @try {
        UINavigationController *nav = vc.navigationController;
        UIWindow *win = vc.view.window ?: nav.view.window;
        UINavigationBar *bar = nav.navigationBar;
        if (!bar) return;

        /* 去掉导航栏底部系统 hairline (与深浅色无关, 离开时还原) */
        @try {
            UIImage *oldShadow = bar.shadowImage;
            if (!oldShadow || oldShadow.size.width > 0) {
                bar.shadowImage = [UIImage new];
                diQRecord(vcObj, @"shadow:bar", @{@"kind": @"shadow", @"bar": bar,
                                                  @"image": oldShadow ?: [NSNull null]});
            }
        } @catch (NSException *e) { }

        /* 导航栏标题用系统动态 labelColor */
        @try {
            NSDictionary *oldAttrs = bar.titleTextAttributes;
            NSDictionary *dynAttrs = @{NSForegroundColorAttributeName: diQTextPrimary()};
            if (![oldAttrs isEqualToDictionary:dynAttrs]) {
                bar.titleTextAttributes = dynAttrs;
                diQRecord(vcObj, @"titleAttrs:bar", @{@"kind": @"titleAttrs", @"bar": bar,
                                                      @"attrs": oldAttrs ?: [NSNull null]});
            }
        } @catch (NSException *e) { }

        NSMutableArray<UIView *> *q = [bar.subviews mutableCopy];
        if (vc.navigationItem.titleView) [q addObject:vc.navigationItem.titleView];
        while (q.count) {
            UIView *v = q.firstObject;
            [q removeObjectAtIndex:0];
            [q addObjectsFromArray:v.subviews];
            if ([v isKindOfClass:[UILabel class]]) {
                diQSetDynamicTitle(vcObj, (UILabel *)v);
                continue;
            }
            if ([v isKindOfClass:[UIButton class]]) continue;
            CGRect f = [v convertRect:v.bounds toView:bar];
            if (!v.hidden && f.size.height > 0 && f.size.height <= 2.0 &&
                f.size.width >= bar.bounds.size.width * 0.8 &&
                CGRectGetMinY(f) >= bar.bounds.size.height - 3.0) {
                diQSetHidden(vcObj, v, YES);
            }
        }

        if (!win) return;
        UIView *navView = nav.view;
        UIView *rootView = win.rootViewController.view;
        q = [win.subviews mutableCopy];
        while (q.count) {
            UIView *v = q.firstObject;
            [q removeObjectAtIndex:0];
            [q addObjectsFromArray:v.subviews];
            if ([v isKindOfClass:[UILabel class]]) {
                diQSetDynamicTitle(vcObj, (UILabel *)v);
                continue;
            }
            if ([v isKindOfClass:[UIButton class]]) continue;
            if (v == bar || v == navView || v == rootView || v == vc.view) continue;
            NSString *cn = NSStringFromClass([v class]);
            if ([cn hasPrefix:@"UIStatusBar"]) continue;

            CGRect f = [v convertRect:v.bounds toView:win];
            if (f.size.width < win.bounds.size.width * 0.8 || f.origin.y > 140.0) continue;

            /* 顶部细线 */
            if (!v.hidden && f.size.height > 0 && f.size.height <= 2.0 && f.origin.y >= 40.0) {
                diQSetHidden(vcObj, v, YES);
                continue;
            }

            /* 作者顶部深色覆盖层: 改为与页面一致的动态色, 不隐藏, 不锁浅色 */
            CGFloat lum = 0, alpha = 1;
            BOOL dark = diQComponents(v.backgroundColor, &lum, &alpha) && alpha > 0.5 && lum < 0.35;
            BOOL hasGrad = NO;
            for (CALayer *ly in v.layer.sublayers) {
                if ([ly isKindOfClass:[CAGradientLayer class]] && !ly.hidden) hasGrad = YES;
            }
            if (!dark && !hasGrad) continue;

            BOOL hasControl = NO;
            for (UIView *sv in v.subviews) {
                if ([sv isKindOfClass:[UIButton class]] || [sv isKindOfClass:[UILabel class]]) {
                    hasControl = YES; break;
                }
            }
            if (!hasControl) {
                diQSetBG(vcObj, v, diQPageBG());
                diQHideGradients(vcObj, v);
            } else {
                diQSetBG(vcObj, v, diQPageBG());
            }
        }
    } @catch (NSException *e) {
        diQLog(@"顶栏处理异常: %@", e.reason);
    }
}

/* 离开本页时精确还原所有改动 */
static void diQRestorePageState(id vcObj) {
    @try {
        NSDictionary *map = objc_getAssociatedObject(vcObj, (__bridge const void *)diQRestoreKey);
        for (NSDictionary *rec in [map allValues]) {
            NSString *kind = rec[@"kind"];
            if ([kind isEqualToString:@"hidden"]) {
                ((UIView *)rec[@"view"]).hidden = NO;
            } else if ([kind isEqualToString:@"grad"]) {
                ((CALayer *)rec[@"layer"]).hidden = NO;
            } else if ([kind isEqualToString:@"bg"] || [kind isEqualToString:@"border"]) {
                id c = rec[@"color"];
                UIColor *color = [c isKindOfClass:[UIColor class]] ? c : nil;
                if ([kind isEqualToString:@"bg"]) ((UIView *)rec[@"view"]).backgroundColor = color;
                else ((UIView *)rec[@"view"]).layer.borderColor = color.CGColor;
            } else if ([kind isEqualToString:@"text"]) {
                id c = rec[@"color"];
                ((UILabel *)rec[@"label"]).textColor = [c isKindOfClass:[UIColor class]] ? c : nil;
            } else if ([kind isEqualToString:@"title"]) {
                UILabel *lb = rec[@"label"];
                id oldAttr = rec[@"attr"];
                id oldColor = rec[@"color"];
                lb.attributedText = [oldAttr isKindOfClass:[NSAttributedString class]] ? oldAttr : nil;
                lb.textColor = [oldColor isKindOfClass:[UIColor class]] ? oldColor : nil;
            } else if ([kind isEqualToString:@"btn"]) {
                id c = rec[@"color"];
                [(UIButton *)rec[@"button"] setTitleColor:[c isKindOfClass:[UIColor class]] ? c : nil
                                                 forState:UIControlStateNormal];
            } else if ([kind isEqualToString:@"slider"]) {
                UISlider *sl = rec[@"slider"];
                id mn = rec[@"min"], mx = rec[@"max"], th = rec[@"thumb"];
                sl.minimumTrackTintColor = [mn isKindOfClass:[UIColor class]] ? mn : nil;
                sl.maximumTrackTintColor = [mx isKindOfClass:[UIColor class]] ? mx : nil;
                sl.thumbTintColor = [th isKindOfClass:[UIColor class]] ? th : nil;
            } else if ([kind isEqualToString:@"sep"]) {
                id c = rec[@"color"];
                ((UITableView *)rec[@"tv"]).separatorColor = [c isKindOfClass:[UIColor class]] ? c : nil;
            } else if ([kind isEqualToString:@"shadow"]) {
                id im = rec[@"image"];
                ((UINavigationBar *)rec[@"bar"]).shadowImage = [im isKindOfClass:[UIImage class]] ? im : nil;
            } else if ([kind isEqualToString:@"titleAttrs"]) {
                id at = rec[@"attrs"];
                ((UINavigationBar *)rec[@"bar"]).titleTextAttributes =
                    [at isKindOfClass:[NSDictionary class]] ? at : nil;
            }
        }
        objc_setAssociatedObject(vcObj, (__bridge const void *)diQRestoreKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } @catch (NSException *e) {
        diQLog(@"还原异常: %@", e.reason);
    }
}

/* 低情报底: 只处理作者异步新建的视图, 所有颜色都是动态色, 不锁任何模式 */
static void diQGuardTick(NSTimer *t) {
    UIViewController *vc = diQGuardVC;
    if (!vc) {
        [t invalidate];
        if (diQGuardTimer == t) diQGuardTimer = nil;
        return;
    }
    @try {
        UINavigationController *nav = vc.navigationController;
        if (!vc.view.window || (nav && nav.topViewController != vc)) {
            [t invalidate];
            if (diQGuardTimer == t) diQGuardTimer = nil;
            diQGuardVC = nil;
            return;
        }
        /* 作者会在页面显示后异步重建深色卡片/背景, 整页巡检补上动态色;
           所有赋值均为幂等动态色, 系统切深浅色时 UIKit 自动重绘 */
        UIView *root = vc.viewIfLoaded;
        if (root) diQWalk(vc, root, YES);
        diQFixTop(vc, vc);
    } @catch (NSException *e) { }
}

static void diQStartGuard(UIViewController *vc) {
    if (diQGuardTimer && diQGuardTimer.valid && diQGuardVC == vc) return;
    [diQGuardTimer invalidate];
    diQGuardTimer = nil;
    diQGuardVC = vc;
    diQGuardTimer = [NSTimer timerWithTimeInterval:0.3 repeats:YES block:^(NSTimer *t) {
        diQGuardTick(t);
    }];
    [[NSRunLoop mainRunLoop] addTimer:diQGuardTimer forMode:NSRunLoopCommonModes];
}

static void diQStopGuard(void) {
    [diQGuardTimer invalidate];
    diQGuardTimer = nil;
    diQGuardVC = nil;
}

static void diQViewDidDisappearHook(id self, SEL _cmd, BOOL animated) {
    IMP orig = diQOrigViewDidDisappear ?: diQSuperViewDidDisappear;
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, animated);
    diQStopGuard();
    diQRestorePageState(self);
}

/* 只在作者控制器自身类上加/改方法, 绝不修改父类 */
static void diQInstallDisappearHook(id vcObj) {
    if (diQOrigViewDidDisappear || diQSuperViewDidDisappear) return;
    @try {
        Class cls = [vcObj class];
        SEL sel = @selector(viewDidDisappear:);
        if (class_addMethod(cls, sel, (IMP)diQViewDidDisappearHook, "v@:B")) {
            Class sup = class_getSuperclass(cls);
            diQSuperViewDidDisappear = class_getMethodImplementation(sup, sel);
        } else {
            Method m = class_getInstanceMethod(cls, sel);
            if (m) {
                diQOrigViewDidDisappear = method_getImplementation(m);
                method_setImplementation(m, (IMP)diQViewDidDisappearHook);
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

/* push 后调用 (+ 多次延迟兜底), 不 hook viewDidLoad/viewWillAppear, 避免闪退 */
+ (void)applyAppearance:(id)vcObj {
    if (![vcObj isKindOfClass:[UIViewController class]]) return;
    UIViewController *vc = (UIViewController *)vcObj;
    diQInstallDisappearHook(vc);

    @try {
        vc.navigationItem.title = @"全局开关";
        vc.navigationItem.rightBarButtonItem = nil;
        /* 交还系统外观: 跟随系统浅色/深色, 不锁死任何模式 */
        if (@available(iOS 13.0, *)) {
            vc.view.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
            UINavigationController *nav = vc.navigationController;
            if (nav) {
                if (nav.view.overrideUserInterfaceStyle == UIUserInterfaceStyleDark)
                    nav.view.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
                if (nav.navigationBar.overrideUserInterfaceStyle == UIUserInterfaceStyleDark)
                    nav.navigationBar.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
            }
        }
    } @catch (NSException *e) { }

    /* 隐藏原版深色背景层? 不隐藏, 改为动态页面背景色, 深浅色自动跟随 */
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
                    diQSetBG(vc, (UIView *)obj, diQPageBG());
                    diQHideGradients(vc, (UIView *)obj);
                }
            }
        }
        if (ivs) free(ivs);
    } @catch (NSException *e) { }

    @try {
        UIView *root = vc.viewIfLoaded;
        if (root) diQWalk(vc, root, YES);
    } @catch (NSException *e) { }

    @try {
        if ([vc respondsToSelector:@selector(tableView)]) {
            UITableView *tv = ((id (*)(id, SEL))objc_msgSend)(vc, @selector(tableView));
            if ([tv isKindOfClass:[UITableView class]]) {
                diQSetBG(vc, tv, diQPageBG());
                UIColor *oldSep = tv.separatorColor;
                diQRecord(vc, @"sep:tv", @{@"kind": @"sep", @"tv": tv,
                                           @"color": oldSep ?: [NSNull null]});
                tv.separatorColor = diQBorder();
            }
        }
    } @catch (NSException *e) { }

    diQFixTop(vc, vc);
    diQStartGuard(vc);
}

+ (void)restoreAppearance:(id)vcObj {
    diQStopGuard();
    diQRestorePageState(vcObj);
}

@end
