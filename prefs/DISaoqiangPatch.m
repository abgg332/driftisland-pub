#import "DISaoqiangPatch.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

/* 3.5.11 — 在 3.5.1 (0.5.26 合并版作者原版设置页) 基础上做最小化外观定制:
   - 标题「骚强动态开关」→「全局开关」 (bundle 二进制里已改, 这里兜底)
   - 删除右上角「语言」按钮 (划线文案已在打包阶段裁剪, 这里阻止按钮重建)
   - 界面改为浅色模式背景 (0xF4F4F8 页面 / 白色卡片 / 0xEEF1FF 按钮 / 深色文字)
   - 3.5.10: 顶上黑块来自窗口层深色覆盖视图, 进入本页仅「隐藏」它, 离开恢复
   - 3.5.11: 隐藏后露出的导航栏底部分隔线(hairline)去掉; 顶部「全局开关」标题
     文字改为黑色。全部改动逐项记录, 离开本页完整还原, 不修改共享导航栏
     appearance / barTintColor / shadowImage, 保证其他页面完全不受影响。 */

static BOOL diQInstalled = NO;
static IMP diQOrigViewWillDisappear = NULL;
static IMP diQSuperViewWillDisappear = NULL;
static NSString *const diQRestoreKey = @"di_sq_page_restore_records";
static NSString *const diQHiddenKey = @"di_sq_hidden_top_views";   /* 3.5.10 兼容 */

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

/* 记录一条「离开本页时还原」的操作, 全程只作用于本页涉及的具体视图对象 */
static void diQRecord(id vcObj, NSDictionary *rec) {
    @try {
        NSMutableArray *list = objc_getAssociatedObject(vcObj, (__bridge const void *)diQRestoreKey);
        if (!list) {
            list = [NSMutableArray array];
            objc_setAssociatedObject(vcObj, (__bridge const void *)diQRestoreKey, list,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [list addObject:rec];
    } @catch (NSException *e) { }
}

static void diQRecordHidden(id vcObj, UIView *v) {
    if (!v || v.hidden) return;
    v.hidden = YES;
    diQRecord(vcObj, @{@"kind": @"hidden", @"view": v});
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
    diQRecord(vcObj, @{@"kind": @"bg", @"view": v,
                       @"color": old ?: [NSNull null], @"grads": grads});
}

/* 把标题 label 的文字颜色设为黑色; 支持 plain text 与 attributedText, 并保存原状态 */
static void diQRecordBlackTitle(id vcObj, UILabel *lb) {
    if (!lb) return;
    NSString *txt = lb.text ?: lb.attributedText.string;
    if (txt.length == 0) return;
    if (![txt containsString:@"全局开关"] && ![txt containsString:@"骚强动态开关"]) return;

    @try {
        NSAttributedString *oldAttr = lb.attributedText;
        UIColor *oldColor = lb.textColor;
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
        diQRecord(vcObj, @{@"kind": @"title", @"label": lb,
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

/* 离开本页时, 按记录的逆序把所有改动精确还原 */
static void diQRestorePageState(id vcObj) {
    @try {
        NSArray *recs = objc_getAssociatedObject(vcObj, (__bridge const void *)diQRestoreKey);
        for (NSDictionary *rec in [recs reverseObjectEnumerator]) {
            NSString *kind = rec[@"kind"];
            if ([kind isEqualToString:@"hidden"]) {
                UIView *v = rec[@"view"];
                v.hidden = NO;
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

/* 3.5.11: 去掉导航栏底部的细线(hairline)并把标题「全局开关」改黑。
   只改导航栏内部的具体视图对象并记录, 不碰 bar 的 appearance/tint/background 属性。 */
static void diQFixNavBarLineAndTitle(id vcObj, UIViewController *vc) {
    @try {
        UINavigationBar *bar = vc.navigationController.navigationBar;
        if (!bar) return;
        /* 系统 hairline 由 shadowImage 绘制: 置空图并保存原值, 离开时还原 */
        @try {
            UIImage *oldShadow = bar.shadowImage;
            if (!oldShadow || oldShadow.size.width > 0) {
                bar.shadowImage = [UIImage new];
                diQRecord(vcObj, @{@"kind": @"shadow", @"bar": bar,
                                   @"image": oldShadow ?: [NSNull null]});
            }
        } @catch (NSException *e) { }

        /* 标题文字颜色兜底: 保存原 titleTextAttributes, 本页期间强制黑色, 离开还原 */
        @try {
            NSDictionary *oldAttrs = bar.titleTextAttributes;
            NSDictionary *blackAttrs = @{NSForegroundColorAttributeName: [UIColor blackColor]};
            if (![oldAttrs isEqualToDictionary:blackAttrs]) {
                bar.titleTextAttributes = blackAttrs;
                diQRecord(vcObj, @{@"kind": @"titleAttrs", @"bar": bar,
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

            /* hairline: 高度 <= 2pt、几乎横跨整条导航栏的视图(含 _UIBarBackground 内的细线) */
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

/* 3.5.10: 只隐藏窗口顶部覆盖状态栏+导航栏的深色背景层, 不改任何颜色/外观;
   记录到恢复列表, 离开页面时还原。 */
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

            /* 3.5.11: 顶部区域横跨全屏、高度 <= 2pt 的细分隔线(导航栏 hairline)一并隐藏 */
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

            diQLog(@"候选顶部深色层 %@ frame=%@ bg=%@ hidden=%d grad=%d",
                   cn, NSStringFromCGRect(f), v.backgroundColor, v.hidden, hasGradient);

            BOOL hasControl = NO;
            for (UIView *sv in v.subviews) {
                if ([sv isKindOfClass:[UIButton class]] || [sv isKindOfClass:[UILabel class]]) { hasControl = YES; break; }
            }
            if (!hasControl) {
                diQRecordHidden(vcObj, v);
                diQLog(@"  -> 已隐藏 %@", cn);
            } else {
                diQRecordBackground(vcObj, v, diQHex(0xF4F4F8));
                diQLog(@"  -> 仅浅色化 %@", cn);
            }
        }
    } @catch (NSException *e) {
        diQLog(@"处理异常: %@", e.reason);
    }
}

static void diQViewWillDisappearHook(id self, SEL _cmd, BOOL animated) {
    IMP orig = diQOrigViewWillDisappear ?: diQSuperViewWillDisappear;
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, animated);
    diQRestorePageState(self);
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
    diQRestorePageState(vc);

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
                if ([obj isKindOfClass:[UIView class]]) diQRecordHidden(vc, (UIView *)obj);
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

    /* 3.5.10: 隐藏窗口层深色覆盖(离开本页时自动恢复) */
    diQHideWindowTopDarkLayer(vc, vc);
    /* 3.5.11: 去掉导航栏底部分隔线 + 标题「全局开关」改黑色 */
    diQFixNavBarLineAndTitle(vc, vc);
}

+ (void)restoreAppearance:(id)vcObj {
    diQRestorePageState(vcObj);
}

@end
