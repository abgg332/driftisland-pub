#import "DISaoqiangPatch.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>

/* 3.2.33 — 继续按用户要求精简全局开关页面:
   1) 主题菜单再删除 5 个(须佐与夜凯/极光/荧光珊瑚/星云/冥龙锁链), 累计删除 13 个, 保留 6 个;
   2) 删除「换上你的宇宙」整块自定义素材功能区(含底部说明与版权行);
   3) 整页强制浅色模式(白底+深色文字+浅色导航栏);
   4) 页面标题由「动态开关」改为「全局开关」(zh-Hans 本地化同步)。
   仍然不改 themeNames 数组, 只过滤主题菜单 UIAction, 避免索引越界闪退。 */

static BOOL diSQInstalled = NO;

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

/* 返回过滤后的 UIMenu; 若无变化返回 nil */
static UIMenu *diSQFilteredMenu(id menuObj) {
    if (![menuObj isKindOfClass:[UIMenu class]]) return nil;
    UIMenu *menu = (UIMenu *)menuObj;
    NSArray<UIMenuElement *> *children = menu.children;
    if (children.count == 0) return nil;
    NSMutableArray<UIMenuElement *> *kept = [NSMutableArray arrayWithCapacity:children.count];
    BOOL changed = NO;
    for (UIMenuElement *el in children) {
        NSString *title = nil;
        @try { title = diSQMsg0(el, @selector(title)); } @catch (NSException *e) { title = nil; }
        if (diSQIsRemovedTheme(title)) { changed = YES; continue; }
        [kept addObject:el];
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
            }
            /* 兜底: 若标题被语言/版本变化, 这些说明/标题也一并隐藏 */
            else if ([txt containsString:@"四份素材"] ||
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

/* 3.2.33: 整页浅色模式 —— 白底 + 深色文字 + 浅色导航栏 + 隐藏深色渐变背景层 */
static void diSQApplyLightWalk(UIView *view) {
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *l = (UILabel *)view;
        @try { l.textColor = [UIColor labelColor]; } @catch (NSException *e) { }
    } else if ([view isKindOfClass:[UIButton class]]) {
        UIButton *b = (UIButton *)view;
        @try {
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
    for (UIView *sub in [view subviews]) {
        diSQApplyLightWalk(sub);
    }
}

static void diSQApplyLightController(UIViewController *vc) {
    @try { vc.overrideUserInterfaceStyle = UIUserInterfaceStyleLight; } @catch (NSException *e) { }
    @try {
        UIView *v = vc.view;
        if (v) {
            v.backgroundColor = [UIColor systemGroupedBackgroundColor];
            v.tintColor = [UIColor systemPurpleColor];
        }
    } @catch (NSException *e) { }
    @try {
        SEL bdSel = NSSelectorFromString(@"saoqiang_switchart_backdrop");
        id bd = diSQMsg0(vc, bdSel);
        if ([bd isKindOfClass:[CALayer class]]) {
            ((CALayer *)bd).hidden = YES;
        } else if ([bd isKindOfClass:[UIView class]]) {
            ((UIView *)bd).hidden = YES;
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
            /* 先隐藏自定义素材整块, 再统一改文字/控件颜色 */
            diSQHideCustomSectionWalk(v);
            /* 兜底: 原控制器按字典保存的素材按钮/标签也一并隐藏 */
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
            diSQApplyLightWalk(v);
        }
    } @catch (NSException *e) { }
}

@implementation DISaoqiangPatch

/* 浅色外观 + 删语言按钮 + 隐藏自定义素材区 + 过滤主题菜单 */
+ (void)applyAppearance:(id)vcObj {
    if (![vcObj isKindOfClass:[UIViewController class]]) return;
    UIViewController *vc = (UIViewController *)vcObj;
    @try { vc.navigationItem.rightBarButtonItem = nil; } @catch (NSException *e) { }
    diSQApplyLightController(vc);
    diSQFilterForController(vc);
}

+ (void)installIfNeeded {
    if (diSQInstalled) return;
    Class cls = NSClassFromString(@"SaoqiangSwitchArtRootListController");
    if (!cls) return;

    /* 1) 主题标签/菜单刷新后, 延迟过滤菜单 */
    SEL utlSel = NSSelectorFromString(@"saoqiang_switchart_updateThemeLabels");
    Method utl = class_getInstanceMethod(cls, utlSel);
    if (utl) {
        IMP origIMP = method_getImplementation(utl);
        IMP newIMP = imp_implementationWithBlock(^void(id self) {
            @try {
                ((void (*)(id, SEL))origIMP)(self, utlSel);
            } @catch (NSException *e) { }
            diSQFilterForController(self);
            __weak id weakSelf = self;
            diSQDispatchMain(0.05, ^{
                id s = weakSelf;
                if (s) diSQFilterForController(s);
            });
            diSQDispatchMain(0.25, ^{
                id s = weakSelf;
                if (s) diSQFilterForController(s);
            });
        });
        method_setImplementation(utl, newIMP);
    }

    /* 2) 主题切换后也会重建菜单, 再兜底过滤一次 */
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
                if (s) diSQFilterForController(s);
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
