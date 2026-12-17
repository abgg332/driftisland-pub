#import "DISaoqiangPatch.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>
#import <dlfcn.h>
#import <stdarg.h>

/* 3.2.36 — 两套视频效果(粒子昼夜 / 光影昼夜)改由「骚强动态开关」引擎的
   Scene 渲染层实现(DISwitchFX.dylib hook SaoqiangSwitchArt*Scene 的 updateInLayer:...),
   设置页预览 / 页面内开关 / 系统其它 UISwitch 使用同一份绘制, 不再外挂预览浮层。 */

static __weak id gSQController = nil;

static void diSQLog(NSString *fmt, ...) {
    @try {
        va_list ap;
        va_start(ap, fmt);
        NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
        va_end(ap);
        NSString *line = [NSString stringWithFormat:@"[prefs] %@\n", msg];
        NSString *path = @"/var/mobile/Library/Logs/driftisland-fx.log";
        NSData *d = [line dataUsingEncoding:NSUTF8StringEncoding];
        if (![[NSFileManager defaultManager] fileExistsAtPath:path]) [d writeToFile:path atomically:NO];
        else {
            NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
            if (fh) { [fh seekToEndOfFile]; [fh writeData:d]; [fh closeFile]; }
        }
    } @catch (NSException *e) { }
}

/* 3.2.36 —
   主题菜单保留 6 个原版主题 + 追加「粒子昼夜开关」「光影昼夜开关」,
   两项分别复用已删除主题空出的原索引 1 / 3, 通过原版 themeNames / themeChanged:
   机制写入 builtinTheme, 由 DISwitchFX.dylib 在 Scene 渲染层接管这两个索引的绘制。 */

static BOOL diSQInstalled = NO;

/* 3.2.36: 两套视频效果直接接入内嵌骚强引擎的 Scene 渲染,
   用被删除主题空出的原索引: 1(原「须佐与夜凯」)=粒子昼夜开关, 3(原「极光」)=光影昼夜开关。 */
static const long kDISQThemeParticle = 1;
static const long kDISQThemeGlass = 3;
static NSString *const kDISQDefaultsDomain = @"com.saoqiang.switchart";

static id diSQMsg0(id obj, SEL sel) {
    if (!obj || !sel || ![obj respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
}

static void diSQDispatchMain(double delay, dispatch_block_t block) {
    if (!block) return;
    if (delay <= 0) {
        if ([NSThread isMainThread]) block();
        else dispatch_async(dispatch_get_main_queue(), block);
    } else {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), block);
    }
}

static NSInteger diSQCurrentBuiltinTheme(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDISQDefaultsDomain);
    id v = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("builtinTheme"),
                                                       (__bridge CFStringRef)kDISQDefaultsDomain));
    if ([v respondsToSelector:@selector(integerValue)]) return [v integerValue];
    return -1; /* 未显式保存过: 由原版菜单项自带的勾选状态兜底 */
}

static void diSQInstallSceneHooks(void) {
    typedef void (*diFXInstallFn)(void);
    static diFXInstallFn fn = NULL;
    static BOOL tried = NO;
    if (!tried) {
        tried = YES;
        fn = (diFXInstallFn)dlsym(RTLD_DEFAULT, "diFXInstallSceneHooks");
        if (!fn) diSQLog(@"diFXInstallSceneHooks missing");
    }
    if (fn) fn();
}

/* 用户截图划线要求删除的 13 个主题; 保留其余 6 个
   (鸦群与白鸽 / 彩虹云 / 写轮眼·蓝 / 写轮眼·绿 / 果冻 / 昼夜)。 */
static NSArray<NSString *> *diSQRemovedThemes(void) {
    return @[
        @"日落", @"萤火花园", @"樱花",
        @"写轮眼·紫", @"写轮眼·红", @"写轮眼·粉",
        @"鬼面封印", @"魔刀出鞘",
        @"须佐与夜凯", @"极光", @"荧光珊瑚", @"星云", @"冥龙锁链"
    ];
}

static NSString *diSQNormalize(NSString *s) {
    if (![s isKindOfClass:[NSString class]]) return @"";
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    return [[s componentsSeparatedByCharactersInSet:ws] componentsJoinedByString:@""];
}

static BOOL diSQIsRemovedTheme(id nameObj) {
    NSString *name = diSQNormalize((NSString *)nameObj);
    if (name.length == 0) return NO;
    for (NSString *r in diSQRemovedThemes()) {
        if ([name rangeOfString:r].location != NSNotFound) return YES;
    }
    return NO;
}

/* 保留的 6 个原版主题 (名称 → 原 theme 索引) */
static NSArray<NSString *> *diSQKeptTitles(void) {
    return @[@"鸦群与白鸽", @"彩虹云", @"写轮眼·蓝", @"写轮眼·绿", @"果冻", @"昼夜"];
}
static NSArray<NSNumber *> *diSQKeptIndexes(void) {
    return @[@0, @2, @10, @13, @14, @15];
}

static void diSQNotifyThemePicked(long idx) {
    id vc = gSQController;
    if (!vc) return;
    SEL sel = NSSelectorFromString(@"saoqiang_switchart_themeChanged:");
    @try {
        if ([vc respondsToSelector:sel]) {
            ((void (*)(id, SEL, long))objc_msgSend)(vc, sel, idx);
        }
    } @catch (NSException *e) {
        diSQLog(@"themeChanged(%ld) ex=%@", idx, e.reason);
    }
}

static UIAction *diSQNewThemeAction(NSString *title, long idx, NSInteger curTheme) {
    UIAction *a = [UIAction actionWithTitle:title image:nil identifier:nil
                                   handler:^(__kindof UIAction *act) {
        diSQNotifyThemePicked(idx);
    }];
    a.state = (curTheme == idx) ? UIMenuElementStateOn : UIMenuElementStateOff;
    return a;
}

static UIMenu *diSQFilteredMenu(id menuObj) {
    if (![menuObj isKindOfClass:[UIMenu class]]) return nil;
    UIMenu *menu = (UIMenu *)menuObj;
    NSArray<UIMenuElement *> *children = menu.children;
    if (children.count == 0) return nil;

    NSArray<NSString *> *keptTitles = diSQKeptTitles();
    NSArray<NSNumber *> *keptIdx = diSQKeptIndexes();
    NSMutableDictionary<NSString *, UIMenuElement *> *byTitle = [NSMutableDictionary dictionary];
    BOOL isThemeMenu = NO;
    for (UIMenuElement *el in children) {
        NSString *title = nil;
        @try { title = diSQMsg0(el, @selector(title)); } @catch (NSException *e) { title = nil; }
        NSString *norm = diSQNormalize(title);
        if (norm.length == 0) continue;
        if ([keptTitles containsObject:norm]) {
            byTitle[norm] = el;
            isThemeMenu = YES;
        } else if (diSQIsRemovedTheme(title) || [norm containsString:@"粒子昼夜"] || [norm containsString:@"光影昼夜"]) {
            isThemeMenu = YES;
        }
    }
    if (!isThemeMenu) return nil;

    NSInteger curTheme = diSQCurrentBuiltinTheme();
    NSMutableArray<UIMenuElement *> *kept = [NSMutableArray arrayWithCapacity:8];
    for (NSUInteger i = 0; i < keptTitles.count; i++) {
        UIMenuElement *el = byTitle[keptTitles[i]];
        if (!el) continue;
        NSInteger idx = keptIdx[i].integerValue;
        @try {
            if (curTheme >= 0 && [el isKindOfClass:[UIAction class]]) {
                ((UIAction *)el).state = (curTheme == idx) ? UIMenuElementStateOn : UIMenuElementStateOff;
            }
        } @catch (NSException *e) { }
        [kept addObject:el];
    }
    [kept addObject:diSQNewThemeAction(@"粒子昼夜开关", kDISQThemeParticle, curTheme)];
    [kept addObject:diSQNewThemeAction(@"光影昼夜开关", kDISQThemeGlass, curTheme)];

    UIMenu *newMenu = nil;
    @try {
        if ([UIMenu respondsToSelector:@selector(menuWithTitle:image:identifier:options:children:)]) {
            newMenu = [UIMenu menuWithTitle:menu.title image:menu.image
                                 identifier:menu.identifier options:menu.options
                                   children:kept];
        } else if ([UIMenu respondsToSelector:@selector(menuWithTitle:children:)]) {
            newMenu = [UIMenu menuWithTitle:menu.title children:kept];
        }
    } @catch (NSException *e) { newMenu = nil; }
    return newMenu;
}

/* 递归遍历视图树, 找到带主题菜单的控件并替换为过滤后的菜单 */
static void diSQFilterMenusInView(id viewObj) {
    if (![viewObj isKindOfClass:[UIView class]]) return;
    UIView *view = (UIView *)viewObj;
    @try {
        if ([view respondsToSelector:@selector(menu)] && [view respondsToSelector:@selector(setMenu:)]) {
            id m = diSQMsg0(view, @selector(menu));
            if ([m isKindOfClass:[UIMenu class]]) {
                UIMenu *fm = diSQFilteredMenu(m);
                if (fm) {
                    SEL setSel = @selector(setMenu:);
                    ((void (*)(id, SEL, id))objc_msgSend)(view, setSel, fm);
                }
            }
        }
    } @catch (NSException *e) { }
    NSArray<UIView *> *subs = view.subviews;
    for (UIView *sub in subs) {
        diSQFilterMenusInView(sub);
    }
}

static void diSQFilterForController(id vcObj) {
    if (![vcObj isKindOfClass:[UIViewController class]]) return;
    UIViewController *vc = (UIViewController *)vcObj;
    @try { diSQFilterMenusInView(vc.view); } @catch (NSException *e) { }
    @try {
        UIView *navView = vc.navigationController.view;
        if (navView) diSQFilterMenusInView(navView);
    } @catch (NSException *e) { }
}

/* 3.2.33: 从某个视图节点起, 把它在父 UIStackView 里的后续项(含自己)全部隐藏 */
static BOOL diSQHideFromNode(UIView *node) {
    if (!node) return NO;
    UIView *cur = node;
    while (cur.superview) {
        UIView *p = cur.superview;
        if ([p isKindOfClass:[UIStackView class]]) {
            NSArray<UIView *> *arr = ((UIStackView *)p).arrangedSubviews;
            NSUInteger idx = [arr indexOfObject:cur];
            if (idx != NSNotFound) {
                for (NSUInteger i = idx; i < arr.count; i++) {
                    arr[i].hidden = YES;
                }
                return YES;
            }
        }
        cur = p;
    }
    node.hidden = YES;
    return NO;
}

static BOOL diSQHideCustomSectionWalk(UIView *view) {
    BOOL found = NO;
    if ([view isKindOfClass:[UILabel class]]) {
        NSString *txt = [(UILabel *)view text];
        if ([txt isKindOfClass:[NSString class]]) {
            if ([txt containsString:@"换上你的宇宙"]) {
                diSQHideFromNode(view);
                found = YES;
            } else if ([txt containsString:@"四份素材"] ||
                     [txt containsString:@"拇指素材"] ||
                     [txt containsString:@"轨道素材"] ||
                     [txt containsString:@"支持相册"] ||
                     [txt containsString:@"插件自娱自乐"]) {
                view.hidden = YES;
                found = YES;
            }
        }
    }
    for (UIView *sub in [view subviews]) {
        if (diSQHideCustomSectionWalk(sub)) found = YES;
    }
    return found;
}

static CGFloat diSQColorLum(UIColor *c) {
    if (![c isKindOfClass:[UIColor class]]) return 1.0;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![c getRed:&r green:&g blue:&b alpha:&a]) {
        if ([c getWhite:&r alpha:&a]) { g = b = r; }
        else return 1.0;
    }
    if (a <= 0.02) return 1.0;
    return 0.299 * r + 0.587 * g + 0.114 * b;
}

/* 3.2.34: 整页浅色 —— 把深色背景统一换成白色/浅灰, 文字用深色 */
static void diSQApplyLightWalk(UIView *view, BOOL isRoot) {
    if (!view) return;
    @try {
        UIColor *bg = view.backgroundColor;
        if (bg && diSQColorLum(bg) < 0.45) {
            if (isRoot) view.backgroundColor = [UIColor systemGroupedBackgroundColor];
            else if ([view isKindOfClass:[UIScrollView class]] || [view isKindOfClass:[UITableView class]])
                view.backgroundColor = [UIColor systemGroupedBackgroundColor];
            else view.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
        }
        CALayer *lay = view.layer;
        if (lay.backgroundColor) {
            UIColor *lbc = [UIColor colorWithCGColor:lay.backgroundColor];
            if (lbc && diSQColorLum(lbc) < 0.45) {
                lay.backgroundColor = (isRoot ? [UIColor systemGroupedBackgroundColor]
                                              : [UIColor secondarySystemGroupedBackgroundColor]).CGColor;
            }
        }
    } @catch (NSException *e) { }

    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *l = (UILabel *)view;
        @try {
            if (!l.textColor || diSQColorLum(l.textColor) > 0.55)
                l.textColor = [UIColor labelColor];
        } @catch (NSException *e) { }
    } else if ([view isKindOfClass:[UIButton class]]) {
        UIButton *b = (UIButton *)view;
        @try {
            if (b.backgroundColor && diSQColorLum(b.backgroundColor) < 0.45)
                b.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
            [b setTitleColor:[UIColor systemPurpleColor] forState:UIControlStateNormal];
            [b setTitleColor:[UIColor tertiaryLabelColor] forState:UIControlStateDisabled];
            if (!b.tintColor) b.tintColor = [UIColor systemPurpleColor];
        } @catch (NSException *e) { }
    } else if ([view isKindOfClass:[UISwitch class]]) {
        UISwitch *sw = (UISwitch *)view;
        @try { sw.onTintColor = [UIColor systemPurpleColor]; } @catch (NSException *e) { }
    } else if ([view isKindOfClass:[UISlider class]]) {
        UISlider *sl = (UISlider *)view;
        @try {
            sl.minimumTrackTintColor = [UIColor systemPurpleColor];
            sl.maximumTrackTintColor = [UIColor systemFillColor];
        } @catch (NSException *e) { }
    } else if ([view isKindOfClass:[UITextField class]]) {
        UITextField *tf = (UITextField *)view;
        @try { tf.textColor = [UIColor labelColor]; } @catch (NSException *e) { }
    }
    NSArray<UIView *> *subs = view.subviews;
    for (UIView *sub in subs) {
        diSQApplyLightWalk(sub, NO);
    }
}

static void diSQApplyLightController(UIViewController *vc) {
    @try { vc.overrideUserInterfaceStyle = UIUserInterfaceStyleLight; } @catch (NSException *e) { }
    @try {
        UIView *v = vc.view;
        if (v) {
            v.backgroundColor = [UIColor systemGroupedBackgroundColor];
            v.tintColor = [UIColor systemPurpleColor];
            /* 去掉原版深色渐变背景层(即使 getter 失效也直接扫 root layer) */
            SEL bdSel = NSSelectorFromString(@"saoqiang_switchart_backdrop");
            id bd = diSQMsg0(vc, bdSel);
            if ([bd isKindOfClass:[CALayer class]]) {
                ((CALayer *)bd).hidden = YES;
                [(CALayer *)bd removeFromSuperlayer];
            } else if ([bd isKindOfClass:[UIView class]]) {
                ((UIView *)bd).hidden = YES;
                [(UIView *)bd removeFromSuperview];
            }
            NSArray<CALayer *> *rootLayers = [v.layer.sublayers copy];
            for (CALayer *sl in rootLayers) {
                if ([sl isKindOfClass:[CAGradientLayer class]]) {
                    sl.hidden = YES;
                    [sl removeFromSuperlayer];
                }
            }
        }
    } @catch (NSException *e) { }
    @try {
        if (@available(iOS 13.0, *)) {
            UINavigationBarAppearance *ap = [[UINavigationBarAppearance alloc] init];
            [ap configureWithOpaqueBackground];
            ap.backgroundColor = [UIColor systemGroupedBackgroundColor];
            ap.shadowColor = [UIColor clearColor];
            ap.titleTextAttributes = @{ NSForegroundColorAttributeName: [UIColor labelColor] };
            UINavigationItem *item = vc.navigationItem;
            item.standardAppearance = ap;
            item.scrollEdgeAppearance = ap;
            item.compactAppearance = ap;
        }
    } @catch (NSException *e) { }
    @try {
        UIView *v = vc.view;
        if (v) {
            diSQHideCustomSectionWalk(v);
            SEL impSel = NSSelectorFromString(@"saoqiang_switchart_importButtons");
            id imp = diSQMsg0(vc, impSel);
            if ([imp isKindOfClass:[NSDictionary class]]) {
                for (id btn in [(NSDictionary *)imp allValues]) {
                    if ([btn isKindOfClass:[UIView class]]) ((UIView *)btn).superview.hidden = YES;
                }
            }
            SEL rstSel = NSSelectorFromString(@"saoqiang_switchart_resetButtons");
            id rst = diSQMsg0(vc, rstSel);
            if ([rst isKindOfClass:[NSDictionary class]]) {
                for (id btn in [(NSDictionary *)rst allValues]) {
                    if ([btn isKindOfClass:[UIView class]]) ((UIView *)btn).superview.hidden = YES;
                }
            }
            diSQApplyLightWalk(v, YES);
        }
    } @catch (NSException *e) { }
}

@implementation DISaoqiangPatch

/* 浅色外观 + 标题 + 删语言按钮 + 隐藏自定义素材区 + 过滤主题菜单 + 预览样式 */
+ (void)applyAppearance:(id)vcObj {
    if (![vcObj isKindOfClass:[UIViewController class]]) return;
    UIViewController *vc = (UIViewController *)vcObj;
    gSQController = vc;
    @try {
        vc.title = @"全局开关";
        vc.navigationItem.title = @"全局开关";
    } @catch (NSException *e) { }
    @try { vc.navigationItem.rightBarButtonItem = nil; } @catch (NSException *e) { }
    diSQInstallSceneHooks();
    diSQApplyLightController(vc);
    diSQFilterForController(vc);
    __weak UIViewController *wvc = vc;
    diSQDispatchMain(0.12, ^{
        UIViewController *c = wvc;
        if (c) { diSQInstallSceneHooks(); diSQFilterForController(c); }
    });
    diSQDispatchMain(0.40, ^{
        UIViewController *c = wvc;
        if (c) { diSQInstallSceneHooks(); diSQFilterForController(c); }
    });
}

+ (void)installIfNeeded {
    /* 无论是否已安装过补丁, 先确保 Scene 层 hook 覆盖当前已加载的 prefs bundle 类 */
    diSQInstallSceneHooks();
    if (diSQInstalled) return;
    Class cls = NSClassFromString(@"SaoqiangSwitchArtRootListController");
    if (!cls) return;

    /* 1) 主题标签/菜单刷新后, 延迟过滤菜单并追加两套新开关 */
    SEL utlSel = NSSelectorFromString(@"saoqiang_switchart_updateThemeLabels");
    Method utl = class_getInstanceMethod(cls, utlSel);
    if (utl) {
        IMP origIMP = method_getImplementation(utl);
        IMP newIMP = imp_implementationWithBlock(^void(id self) {
            @try {
                ((void (*)(id, SEL))origIMP)(self, utlSel);
            } @catch (NSException *e) { }
            if ([self isKindOfClass:[UIViewController class]]) {
                UIViewController *vc = (UIViewController *)self;
                diSQFilterForController(vc);
                __weak UIViewController *wvc = vc;
                diSQDispatchMain(0.05, ^{
                    UIViewController *s = wvc;
                    if (s) diSQFilterForController(s);
                });
                diSQDispatchMain(0.25, ^{
                    UIViewController *s = wvc;
                    if (s) diSQFilterForController(s);
                });
                diSQDispatchMain(0.60, ^{
                    UIViewController *s = wvc;
                    if (s) diSQFilterForController(s);
                });
            } else {
                diSQFilterForController(self);
            }
        });
        method_setImplementation(utl, newIMP);
    }

    /* 2) 主题切换后也会重建菜单, 再兜底过滤一次; 选回内置主题时复位新开关 */
    SEL tcSel = NSSelectorFromString(@"saoqiang_switchart_themeChanged:");
    Method tcM = class_getInstanceMethod(cls, tcSel);
    if (tcM) {
        IMP origIMP = method_getImplementation(tcM);
        IMP newIMP = imp_implementationWithBlock(^void(id self, long idx) {
            @try {
                ((void (*)(id, SEL, long))origIMP)(self, tcSel, idx);
            } @catch (NSException *e) { }
            __weak id weakSelf = self;
            diSQDispatchMain(0.05, ^{
                id s = weakSelf;
                if (!s) return;
                if ([s isKindOfClass:[UIViewController class]]) {
                    UIViewController *vc = (UIViewController *)s;
                    diSQFilterForController(vc);
                } else diSQFilterForController(s);
            });
            diSQDispatchMain(0.25, ^{
                id s = weakSelf;
                if (!s) return;
                if ([s isKindOfClass:[UIViewController class]]) {
                    UIViewController *vc = (UIViewController *)s;
                    diSQFilterForController(vc);
                } else diSQFilterForController(s);
            });
        });
        method_setImplementation(tcM, newIMP);
    }

    /* 3) 原控制器若重建右上角语言按钮, 立即清掉 */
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

    /* 4) 主题名数组: 把索引 1 / 3 的名字换成两套新效果名, 其余保持原索引 */
    SEL tnSel = NSSelectorFromString(@"saoqiang_switchart_themeNames");
    Method tnM = class_getInstanceMethod(cls, tnSel);
    if (tnM) {
        IMP origTn = method_getImplementation(tnM);
        IMP newTn = imp_implementationWithBlock(^id(id self) {
            NSArray *orig = nil;
            @try {
                orig = ((id (*)(id, SEL))origTn)(self, tnSel);
            } @catch (NSException *e) { orig = nil; }
            if (![orig isKindOfClass:[NSArray class]] || orig.count < 4) return orig;
            NSMutableArray *m = [orig mutableCopy];
            m[1] = @"粒子昼夜开关";
            m[3] = @"光影昼夜开关";
            return [m copy];
        });
        method_setImplementation(tnM, newTn);
    }

    diSQInstalled = YES;
}

@end
