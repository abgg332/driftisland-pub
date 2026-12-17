#import "DISaoqiangPatch.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>
#import <dlfcn.h>
#import <stdarg.h>

/* 3.2.35 — 预览区也接入视频开关效果:
   原版设置页的 LIVE PREVIEW 是 SaoqiangSwitchArtPrefsPreview (自绘, 不是 UISwitch),
   由 DISwitchFX.dylib 导出的 diFXAttachToPreview(host, style) 在预览区叠加我们的开关视图。 */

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

/* 3.2.34 —
   1) 标题彻底改为「全局开关」(bundle 名称/root plist/运行时 title 强设);
   2) 真正整页浅色: 移除深色渐变背景层, 把所有深色卡片/容器背景改为白色, 保留深色文字;
   3) 主题菜单在过滤删除的 13 个主题后, 追加上视频里的两套开关效果:
      「粒子昼夜开关」/「光影昼夜开关」(由 DISwitchFX.dylib 全局渲染);
      选择它们时写入 com.abgg332.driftisland 的 GlobalSwitchStyle = 1 / 2,
      选择原内置主题时复位为 0 (回到骚强动态开关)。
   仍然不改 themeNames 数组、不 swizzle 生命周期方法, 避免闪退。 */

static BOOL diSQInstalled = NO;
static NSString *const kDIStyleDomain = @"com.abgg332.driftisland";
static NSString *const kDIStyleKey = @"GlobalSwitchStyle";
static NSString *const kDIStyleNotify = @"com.abgg332.driftisland.switchfx";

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

static NSInteger diSQCurrentStyle(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDIStyleDomain);
    id v = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)kDIStyleKey,
                                                       (__bridge CFStringRef)kDIStyleDomain));
    return [v respondsToSelector:@selector(integerValue)] ? [v integerValue] : 0;
}

static void diSQSetStyle(NSInteger style) {
    CFPreferencesSetAppValue((__bridge CFStringRef)kDIStyleKey,
                             (__bridge CFPropertyListRef)@(style),
                             (__bridge CFStringRef)kDIStyleDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDIStyleDomain);
    notify_post(kDIStyleNotify.UTF8String);
    diSQLog(@"set style=%ld", (long)style);
}

static void diSQRefreshUIForCurrentStyle(void) {
    UIViewController *c = gSQController;
    if (!c) return;
    [DISaoqiangPatch applyAppearance:c];
    diSQDispatchMain(0.15, ^{
        UIViewController *cc = gSQController;
        if (cc) [DISaoqiangPatch applyAppearance:cc];
    });
    diSQDispatchMain(0.45, ^{
        UIViewController *cc = gSQController;
        if (cc) [DISaoqiangPatch applyAppearance:cc];
    });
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

static NSArray<NSString *> *diSQKeptThemes(void) {
    return @[@"鸦群与白鸽", @"彩虹云", @"写轮眼·蓝", @"写轮眼·绿", @"果冻", @"昼夜"];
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

static BOOL diSQIsKeptTheme(id nameObj) {
    NSString *name = diSQNormalize((NSString *)nameObj);
    for (NSString *k in diSQKeptThemes()) {
        if ([name rangeOfString:k].location != NSNotFound) return YES;
    }
    return NO;
}

static UIAction *diSQStyleAction(NSString *title, NSInteger style) {
    UIAction *a = [UIAction actionWithTitle:title image:nil identifier:nil
                                   handler:^(__kindof UIAction *act) {
        diSQSetStyle(style);
        diSQRefreshUIForCurrentStyle();
    }];
    a.state = (diSQCurrentStyle() == style) ? UIMenuElementStateOn : UIMenuElementStateOff;
    return a;
}

/* 返回过滤后的 UIMenu; 若无变化返回 nil */
static UIMenu *diSQFilteredMenu(id menuObj) {
    if (![menuObj isKindOfClass:[UIMenu class]]) return nil;
    UIMenu *menu = (UIMenu *)menuObj;
    NSArray<UIMenuElement *> *children = menu.children;
    if (children.count == 0) return nil;

    BOOL isThemeMenu = NO;
    NSMutableArray<UIMenuElement *> *kept = [NSMutableArray arrayWithCapacity:children.count];
    BOOL changed = NO;
    for (UIMenuElement *el in children) {
        NSString *title = nil;
        @try { title = diSQMsg0(el, @selector(title)); } @catch (NSException *e) { title = nil; }
        NSString *norm = diSQNormalize(title);
        /* 3.2.35: 已有的两个新样式项一律先剔除, 下面按当前 GlobalSwitchStyle 重新生成,
           这样勾选状态每次都是最新的。 */
        if ([norm containsString:@"粒子昼夜"] || [norm containsString:@"光影昼夜"]) {
            isThemeMenu = YES; changed = YES; continue;
        }
        if (diSQIsRemovedTheme(title)) { changed = YES; isThemeMenu = YES; continue; }
        if (diSQIsKeptTheme(title)) isThemeMenu = YES;
        [kept addObject:el];
    }
    if (isThemeMenu) {
        [kept addObject:diSQStyleAction(@"粒子昼夜开关", 1)];
        [kept addObject:diSQStyleAction(@"光影昼夜开关", 2)];
        changed = YES;
    }
    if (!changed) return nil;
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

/* 3.2.35: 找到原版设置页的 LIVE PREVIEW 视图(SaoqiangSwitchArtPrefsPreview),
   交给 DISwitchFX.dylib 的 diFXAttachToPreview 叠加对应开关样式 */
static UIView *diSQFindPreviewView(UIView *v) {
    if (!v) return nil;
    @try {
        NSString *cn = NSStringFromClass([v class]);
        if ([cn rangeOfString:@"SaoqiangSwitchArtPrefsPreview"].location != NSNotFound) return v;
        for (UIView *sub in v.subviews) {
            UIView *r = diSQFindPreviewView(sub);
            if (r) return r;
        }
    } @catch (NSException *e) { }
    return nil;
}

typedef void (*diFXPreviewFn)(UIView *, NSInteger);

static void diSQApplyPreview(UIViewController *vc) {
    @try {
        if (!vc || ![vc isKindOfClass:[UIViewController class]]) return;
        UIView *root = vc.view;
        if (!root) return;
        UIView *pv = diSQFindPreviewView(root);
        if (!pv) return;
        static diFXPreviewFn fn = NULL;
        if (!fn) fn = (diFXPreviewFn)dlsym(RTLD_DEFAULT, "diFXAttachToPreview");
        if (!fn) { diSQLog(@"preview fn missing"); return; }
        diSQLog(@"preview host=%@ style=%ld", NSStringFromClass([pv class]), (long)diSQCurrentStyle());
        fn(pv, diSQCurrentStyle());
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
    diSQApplyLightController(vc);
    diSQFilterForController(vc);
    diSQApplyPreview(vc);
    __weak UIViewController *wvc = vc;
    diSQDispatchMain(0.12, ^{
        UIViewController *c = wvc;
        if (c) diSQApplyPreview(c);
    });
    diSQDispatchMain(0.40, ^{
        UIViewController *c = wvc;
        if (c) diSQApplyPreview(c);
    });
}

+ (void)installIfNeeded {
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
                diSQApplyPreview(vc);
                __weak UIViewController *wvc = vc;
                diSQDispatchMain(0.05, ^{
                    UIViewController *s = wvc;
                    if (s) { diSQFilterForController(s); diSQApplyPreview(s); }
                });
                diSQDispatchMain(0.25, ^{
                    UIViewController *s = wvc;
                    if (s) { diSQFilterForController(s); diSQApplyPreview(s); }
                });
                diSQDispatchMain(0.60, ^{
                    UIViewController *s = wvc;
                    if (s) { diSQFilterForController(s); diSQApplyPreview(s); }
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
            if (diSQCurrentStyle() != 0) diSQSetStyle(0);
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
                    diSQApplyPreview(vc);
                } else diSQFilterForController(s);
            });
            diSQDispatchMain(0.25, ^{
                id s = weakSelf;
                if (!s) return;
                if ([s isKindOfClass:[UIViewController class]]) {
                    UIViewController *vc = (UIViewController *)s;
                    diSQFilterForController(vc);
                    diSQApplyPreview(vc);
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

    diSQInstalled = YES;
}

@end
