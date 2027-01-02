#import "DISaoqiangPatch.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

/* 3.5.12 — 在 3.5.1 (0.5.26 合并版作者原版设置页) 基础上做最小化外观定制:
   - 标题「骚强动态开关」→「全局开关」 (bundle 二进制里已改, 这里兜底)
   - 删除右上角「语言」按钮 (划线文案已在打包阶段裁剪, 这里阻止按钮重建)
   - 界面改为浅色模式背景 (0xF4F4F8 页面 / 白色卡片 / 0xEEF1FF 按钮 / 深色文字)
   - 3.5.10: 顶上黑块来自窗口层深色覆盖视图, 进入本页时隐藏它
   - 3.5.11: 去掉导航栏底部分隔线(hairline), 顶部「全局开关」标题改黑色
   - 3.5.12: 作者会在本页停留期间异步把深色顶栏重新显示回来(视频里 1~2 秒后
     又变黑), 固定次数延迟兜底会失守。改为:
       1) 对识别到的顶部深色层「既隐藏又改浅色并关掉渐变」双保险, 即使作者
          把它 setHidden:NO 也不会再变黑;
       2) 本页停留期间 0.12s 巡检一次, 只做增量修正, 重建出来的新深色层也会
          被立刻压住;
       3) 只在 viewDidDisappear(转场结束后)统一还原, 避免转场瞬间闪黑;
       4) 所有改动按对象去重记录, 仅作用于本页涉及的具体视图, 不改共享
          appearance / barTintColor / overrideUserInterfaceStyle。 */

static BOOL diQInstalled = NO;
static IMP diQOrigViewDidDisappear = NULL;
static IMP diQSuperViewDidDisappear = NULL;
static NSString *const diQRestoreKey = @"di_sq_page_restore_map";
static NSString *const diQHiddenKey = @"di_sq_hidden_top_views";   /* 3.5.10 兼容 */
static NSTimer *diQGuardTimer = nil;
static __weak UIViewController *diQGuardVC = nil;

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

/* 按 key 去重记录, 首次记录保留最初状态, 离开页面时精确还原 */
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

static void diQRecordHidden(id vcObj, UIView *v) {
    if (!v || v.hidden) return;
    v.hidden = YES;
    diQRecord(vcObj, [NSString stringWithFormat:@"hidden:%p", v],
              @{@"kind": @"hidden", @"view": v});
}

/* 3.5.12: 顶部深色覆盖层双保险 —— 隐藏 + 改浅背景 + 关渐变。
   即使作者随后 setHidden:NO 或重新 bringSubviewToFront, 也只会显示浅色。 */
static void diQRecordTopOverlay(id vcObj, UIView *v, NSString *cn) {
    if (!v) return;
    UIColor *origBG = v.backgroundColor;
    BOOL origHidden = v.hidden;
    NSMutableArray<CALayer *> *visibleGrads = [NSMutableArray array];
    @try {
        for (CALayer *ly in v.layer.sublayers) {
            if ([ly isKindOfClass:[CAGradientLayer class]] && !ly.hidden) {
                [visibleGrads addObject:ly];
            }
        }
    } @catch (NSException *e) { }

    CGFloat lum = 0, alpha = 1;
    BOOL alreadyLight = diQComponents(origBG, &lum, &alpha) && alpha > 0.5 && lum > 0.85;
    if (origHidden && alreadyLight && visibleGrads.count == 0) return;

    diQRecord(vcObj, [NSString stringWithFormat:@"overlay:%p", v],
              @{@"kind": @"overlay", @"view": v,
                @"hidden": @(origHidden),
                @"color": origBG ?: [NSNull null],
                @"grads": visibleGrads});
    if (visibleGrads.count) diQHideGradientLayers(v);
    if (!alreadyLight) v.backgroundColor = diQHex(0xF4F4F8);
    v.hidden = YES;
    diQLog(@"压制顶部深色层 %@ -> 隐藏+浅色, 原hidden=%d grads=%lu",
           cn, origHidden, (unsigned long)visibleGrads.count);
}

static void diQRecordBackground(id vcObj, UIView *v, UIColor *newColor) {
    if (!v) return;
    UIColor *old = v.backgroundColor;
    if (old == newColor || [old isEqual:newColor]) return;
    NSMutableArray *grads = [NSMutableArray array];
    @try {
        for (CALayer *ly in v.layer.sublayers) {
            if ([ly isKindOfClass:[CAGradientLayer class]] && !ly.hidden) {
                ly.hidden = YES;
                [grads addObject:ly];
            }
        }
    } @catch (NSException *e) { }
    v.backgroundColor = newColor;
    diQRecord(vcObj, [NSString stringWithFormat:@"bg:%p", v],
              @{@"kind": @"bg", @"view": v,
                @"color": old ?: [NSNull null], @"grads": grads});
}

static BOOL diQAttrIsBlack(NSAttributedString *attr) {
    if (!attr || attr.length == 0) return NO;
    __block BOOL allBlack = YES;
    [attr enumerateAttribute:NSForegroundColorAttributeName
                     inRange:NSMakeRange(0, attr.length)
                     options:0
                  usingBlock:^(id value, NSRange range, BOOL *stop) {
        UIColor *c = [value isKindOfClass:[UIColor class]] ? value : nil;
        CGFloat lum = 0, alpha = 1;
        if (!c || !diQComponents(c, &lum, &alpha) || lum > 0.05) {
            allBlack = NO; *stop = YES;
        }
    }];
    return allBlack;
}

/* 把标题 label 的文字颜色设为黑色; 支持 plain text 与 attributedText, 并保存原状态 */
static void diQRecordBlackTitle(id vcObj, UILabel *lb) {
    if (!lb) return;
    NSString *txt = lb.text ?: lb.attributedText.string;
    if (txt.length == 0) return;
    if (![txt containsString:@"全局开关"] && ![txt containsString:@"骚强动态开关"]) return;

    NSAttributedString *oldAttr = lb.attributedText;
    UIColor *oldColor = lb.textColor;
    CGFloat lum = 0, alpha = 1;
    BOOL plainBlack = diQComponents(oldColor, &lum, &alpha) && lum < 0.05;
    if ((oldAttr.length && diQAttrIsBlack(oldAttr)) || (!oldAttr.length && plainBlack)) return;

    @try {
        NSString *oldText = lb.text;
        if (oldAttr.length) {
            NSMutableAttributedString *m = [[NSMutableAttributedString alloc] initWithAttributedString:oldAttr];
            [m addAttribute:NSForegroundColorAttributeName
                       value:[UIColor blackColor]
                       range:NSMakeRange(0, m.length)];
            lb.attributedText = m;
        } else {
            lb.textColor = [UIColor blackColor];
        }
        diQRecord(vcObj, [NSString stringWithFormat:@"title:%p", lb],
                  @{@"kind": @"title", @"label": lb,
                    @"color": oldColor ?: [NSNull null],
                    @"attr": oldAttr ?: [NSNull null],
                    @"text": oldText ?: [NSNull null]});
        diQLog(@"标题改黑: text=%@ frame=%@ old=%@", txt, NSStringFromCGRect(lb.frame), oldColor);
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

/* 离开本页时, 按记录把所有改动精确还原 */
static void diQRestorePageState(id vcObj) {
    @try {
        NSDictionary *map = objc_getAssociatedObject(vcObj, (__bridge const void *)diQRestoreKey);
        for (NSDictionary *rec in [map allValues]) {
            NSString *kind = rec[@"kind"];
            if ([kind isEqualToString:@"hidden"]) {
                UIView *v = rec[@"view"];
                v.hidden = NO;
            } else if ([kind isEqualToString:@"overlay"]) {
                UIView *v = rec[@"view"];
                id c = rec[@"color"];
                v.backgroundColor = [c isKindOfClass:[UIColor class]] ? c : nil;
                for (CALayer *ly in rec[@"grads"]) ly.hidden = NO;
                v.hidden = [rec[@"hidden"] boolValue];
            } else if ([kind isEqualToString:@"bg"]) {
                UIView *v = rec[@"view"];
                id c = rec[@"color"];
                v.backgroundColor = [c isKindOfClass:[UIColor class]] ? c : nil;
                for (CALayer *ly in rec[@"grads"]) ly.hidden = NO;
            } else if ([kind isEqualToString:@"title"]) {
                UILabel *lb = rec[@"label"];
                id oldAttr = rec[@"attr"];
                id oldColor = rec[@"color"];
                id oldText = rec[@"text"];
                lb.attributedText = [oldAttr isKindOfClass:[NSAttributedString class]] ? oldAttr : nil;
                if ([oldText isKindOfClass:[NSString class]]) lb.text = oldText;
                lb.textColor = [oldColor isKindOfClass:[UIColor class]] ? oldColor : nil;
            } else if ([kind isEqualToString:@"shadow"]) {
                UINavigationBar *b = rec[@"bar"];
                id im = rec[@"image"];
                b.shadowImage = [im isKindOfClass:[UIImage class]] ? im : nil;
            } else if ([kind isEqualToString:@"titleAttrs"]) {
                UINavigationBar *b = rec[@"bar"];
                id at = rec[@"attrs"];
                b.titleTextAttributes = [at isKindOfClass:[NSDictionary class]] ? at : nil;
            }
        }
        objc_setAssociatedObject(vcObj, (__bridge const void *)diQRestoreKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } @catch (NSException *e) {
        diQLog(@"还原异常: %@", e.reason);
    }

    /* 3.5.10 旧格式兼容 */
    @try {
        NSArray<UIView *> *old = objc_getAssociatedObject(vcObj, (__bridge const void *)diQHiddenKey);
        for (UIView *v in old) v.hidden = NO;
        objc_setAssociatedObject(vcObj, (__bridge const void *)diQHiddenKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } @catch (NSException *e) { }
}

/* 去掉导航栏底部的细线(hairline)并把标题「全局开关」改黑。
   只改导航栏内部的具体视图对象并记录, 不碰共享 appearance/barTintColor。 */
static void diQFixNavBarLineAndTitle(id vcObj, UIViewController *vc) {
    @try {
        UINavigationController *nav = vc.navigationController;
        UINavigationBar *bar = nav.navigationBar;
        if (!bar) return;
        /* 作者异步切深色时可能同时把 nav/bar 的 interfaceStyle、barStyle 改成深色,
           这会让状态栏文字变白且 _UIBarBackground 变黑; 这里只把「深色」纠正回浅色,
           其余情况不动, 也不记录还原(避免把深色状态带回其他页面)。 */
        if (@available(iOS 13.0, *)) {
            if (nav.view.overrideUserInterfaceStyle == UIUserInterfaceStyleDark) {
                nav.view.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
                diQLog(@"修正 nav.view 深色样式 -> 浅色");
            }
            if (bar.overrideUserInterfaceStyle == UIUserInterfaceStyleDark) {
                bar.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
                diQLog(@"修正 bar 深色样式 -> 浅色");
            }
        }
        if (bar.barStyle == UIBarStyleBlack) {
            bar.barStyle = UIBarStyleDefault;
            diQLog(@"修正 barStyle 深色 -> Default");
        }
        @try {
            UIImage *oldShadow = bar.shadowImage;
            if (!oldShadow || oldShadow.size.width > 0) {
                bar.shadowImage = [UIImage new];
                diQRecord(vcObj, @"shadow:bar", @{@"kind": @"shadow", @"bar": bar,
                                                  @"image": oldShadow ?: [NSNull null]});
            }
        } @catch (NSException *e) { }

        @try {
            NSDictionary *oldAttrs = bar.titleTextAttributes;
            NSDictionary *blackAttrs = @{NSForegroundColorAttributeName: [UIColor blackColor]};
            if (![oldAttrs isEqualToDictionary:blackAttrs]) {
                bar.titleTextAttributes = blackAttrs;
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
                diQRecordBlackTitle(vcObj, (UILabel *)v);
                continue;
            }
            if ([v isKindOfClass:[UIButton class]]) continue;

            CGRect f = [v convertRect:v.bounds toView:bar];
            if (!v.hidden && f.size.height > 0 && f.size.height <= 2.0 &&
                f.size.width >= bar.bounds.size.width * 0.8 &&
                CGRectGetMinY(f) >= bar.bounds.size.height - 3.0) {
                diQLog(@"隐藏导航栏分隔线 %@ frame=%@", NSStringFromClass([v class]), NSStringFromCGRect(f));
                diQRecordHidden(vcObj, v);
            }
        }
    } @catch (NSException *e) {
        diQLog(@"导航栏处理异常: %@", e.reason);
    }
}

/* 窗口顶部深色覆盖层 + 细线 + 标题, 巡检/首次进入共用, 全程幂等 */
static void diQHideWindowTopDarkLayer(id vcObj, UIViewController *vc) {
    @try {
        UINavigationController *nav = vc.navigationController;
        UIWindow *win = vc.view.window ?: nav.view.window;
        if (!win) return;
        UINavigationBar *bar = nav.navigationBar;
        UIView *navView = nav.view;
        UIView *rootView = win.rootViewController.view;

        NSMutableArray<UIView *> *q = [win.subviews mutableCopy];
        while (q.count) {
            UIView *v = q.firstObject;
            [q removeObjectAtIndex:0];
            [q addObjectsFromArray:v.subviews];

            if ([v isKindOfClass:[UILabel class]]) {
                diQRecordBlackTitle(vcObj, (UILabel *)v);
                continue;
            }
            if ([v isKindOfClass:[UIButton class]]) continue;
            if (v == bar || v == navView || v == rootView || v == vc.view) continue;
            NSString *cn = NSStringFromClass([v class]);
            if ([cn hasPrefix:@"UIStatusBar"]) continue;

            CGRect f = [v convertRect:v.bounds toView:win];
            if (f.size.width < win.bounds.size.width * 0.8 || f.origin.y > 140.0) continue;

            if (!v.hidden && f.size.height > 0 && f.size.height <= 2.0 && f.origin.y >= 40.0) {
                diQRecordHidden(vcObj, v);
                diQLog(@"隐藏窗口顶部细线 %@ frame=%@", cn, NSStringFromCGRect(f));
                continue;
            }

            BOOL dark = NO;
            CGFloat lum = 0, alpha = 1;
            if (diQComponents(v.backgroundColor, &lum, &alpha) && alpha > 0.5 && lum < 0.35) dark = YES;
            BOOL hasGradient = NO;
            for (CALayer *ly in v.layer.sublayers) {
                if ([ly isKindOfClass:[CAGradientLayer class]] && !ly.hidden) hasGradient = YES;
            }
            if (!dark && !hasGradient) continue;

            BOOL hasControl = NO;
            for (UIView *sv in v.subviews) {
                if ([sv isKindOfClass:[UIButton class]] || [sv isKindOfClass:[UILabel class]]) { hasControl = YES; break; }
            }
            if (!hasControl) {
                diQRecordTopOverlay(vcObj, v, cn);
            } else {
                diQRecordBackground(vcObj, v, diQHex(0xF4F4F8));
            }
        }
    } @catch (NSException *e) {
        diQLog(@"处理异常: %@", e.reason);
    }
}

/* 3.5.12: 页面停留期间持续巡检, 作者异步重建/重显深色顶栏也能立刻压住 */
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
        diQHideWindowTopDarkLayer(vc, vc);
        diQFixNavBarLineAndTitle(vc, vc);
    } @catch (NSException *e) { }
}

static void diQStartGuard(UIViewController *vc) {
    if (diQGuardTimer && diQGuardTimer.valid && diQGuardVC == vc) return;
    [diQGuardTimer invalidate];
    diQGuardTimer = nil;
    diQGuardVC = vc;
    diQGuardTimer = [NSTimer timerWithTimeInterval:0.12 repeats:YES block:^(NSTimer *t) {
        diQGuardTick(t);
    }];
    [[NSRunLoop mainRunLoop] addTimer:diQGuardTimer forMode:NSRunLoopCommonModes];
}

static void diQStopGuard(void) {
    [diQGuardTimer invalidate];
    diQGuardTimer = nil;
    diQGuardVC = nil;
}

/* 转场结束后统一还原, 避免 viewWillDisappear 还原导致转场瞬间闪黑 */
static void diQViewDidDisappearHook(id self, SEL _cmd, BOOL animated) {
    IMP orig = diQOrigViewDidDisappear ?: diQSuperViewDidDisappear;
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, animated);
    diQStopGuard();
    diQRestorePageState(self);
}

/* 只在作者控制器自身类上加/改方法, 绝不修改父类(UIViewController/PSListController) */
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
                if ([obj isKindOfClass:[UIView class]]) {
                    diQRecordTopOverlay(vc, (UIView *)obj, sn);
                }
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

    diQHideWindowTopDarkLayer(vc, vc);
    diQFixNavBarLineAndTitle(vc, vc);
    diQStartGuard(vc);
}

+ (void)restoreAppearance:(id)vcObj {
    diQStopGuard();
    diQRestorePageState(vcObj);
}

@end
