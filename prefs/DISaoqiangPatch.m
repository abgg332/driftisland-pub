#import "DISaoqiangPatch.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

/* 3.2.31 — 修复 3.2.30 点「全局开关」闪退；保留 3.2.30 的外观定制需求。
   3.2.30 闪退根因:
     把 saoqiang_switchart_themeNames 的返回值从 19 个过滤成 9 个后, 原控制器
     updateThemeLabels / updateSlotLabels 仍用「保存的原始主题索引(0..18)」去
     索引主题名数组 (names[builtinTheme]) → NSRangeException → 设置进程被杀。
   修复思路:
     不再改 themeNames 的数量(避免破坏索引契约), 也不 hook 任何视图生命周期方法;
     主题菜单(UIMenu)生成后, 再按标题把 10 个被删除主题的 UIAction 从菜单里剔除。
     这样索引、预览效果、缩略图全部保持原样, 只是列表里看不到被删主题。
   外观(删语言按钮/浅色背景)改为由 diOpenPage 在 push 之后直接调用 applyAppearance:,
     不再 swizzle viewDidLoad / viewWillAppear:。 */

static BOOL diSQInstalled = NO;

static id diSQMsg0(id obj, SEL sel) {
    if (!obj || !sel || ![obj respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
}

/* 用户划线要求删除的 10 个主题；保留其余 9 个。 */
static NSArray<NSString *> *diSQRemovedThemes(void) {
    return @[
        @"日落", @"萤火花园", @"荧光珊瑚", @"星云",
        @"写轮眼 · 紫", @"写轮眼 · 红", @"写轮眼 · 粉",
        @"鬼面封印", @"冥龙锁链", @"须佐与夜凯"
    ];
}

static BOOL diSQIsRemovedTheme(id nameObj) {
    if (![nameObj isKindOfClass:[NSString class]]) return NO;
    NSString *name = (NSString *)nameObj;
    for (NSString *r in diSQRemovedThemes()) {
        if ([name rangeOfString:r].location != NSNotFound) return YES;
    }
    return NO;
}

/* 过滤 UIMenu 里的主题项 (UIAction), 保留原 action 与索引, 不重建索引表。 */
static void diSQFilterMenu(id menuObj) {
    if (![menuObj isKindOfClass:[UIMenu class]]) return;
    UIMenu *menu = (UIMenu *)menuObj;
    NSArray<UIMenuElement *> *children = menu.children;
    if (children.count == 0) return;
    NSMutableArray<UIMenuElement *> *kept = [NSMutableArray arrayWithCapacity:children.count];
    for (UIMenuElement *el in children) {
        NSString *title = nil;
        title = diSQMsg0(el, @selector(title));
        if (title && diSQIsRemovedTheme(title)) continue;
        [kept addObject:el];
    }
    if (kept.count == children.count) return;
    UIMenu *newMenu = nil;
    if ([UIMenu respondsToSelector:@selector(menuWithTitle:image:identifier:options:children:)]) {
        newMenu = [UIMenu menuWithTitle:menu.title image:menu.image
                             identifier:menu.identifier options:menu.options
                               children:kept];
    } else if ([UIMenu respondsToSelector:@selector(menuWithTitle:children:)]) {
        newMenu = [UIMenu menuWithTitle:menu.title children:kept];
    }
    if (!newMenu) return;
    SEL setMenuSel = @selector(setMenu:);
    if ([menuObj isKindOfClass:[UIButton class]] && [menuObj respondsToSelector:setMenuSel]) {
        [(UIButton *)menuObj setMenu:newMenu];
    }
}

@implementation DISaoqiangPatch

/* 删语言按钮 + 浅色背景 + 过滤主题菜单 (在 push 之后由 DI 页面直接调用, 不 hook 生命周期) */
+ (void)applyAppearance:(id)vcObj {
    if (![vcObj isKindOfClass:[UIViewController class]]) return;
    UIViewController *vc = (UIViewController *)vcObj;
    @try {
        vc.navigationItem.rightBarButtonItem = nil;
        SEL viewIfLoadedSel = NSSelectorFromString(@"viewIfLoaded");
        if ([vc respondsToSelector:viewIfLoadedSel]) {
            id v = diSQMsg0(vc, viewIfLoadedSel);
            if ([v isKindOfClass:[UIView class]]) {
                [(UIView *)v setBackgroundColor:[UIColor systemGroupedBackgroundColor]];
            }
        }
        if ([vc respondsToSelector:@selector(tableView)]) {
            id tvObj = diSQMsg0(vc, @selector(tableView));
            if ([tvObj isKindOfClass:[UITableView class]]) {
                UITableView *tv = (UITableView *)tvObj;
                tv.backgroundColor = [UIColor systemGroupedBackgroundColor];
                tv.separatorColor = [UIColor separatorColor];
            }
        }
        SEL themeBtnSel = NSSelectorFromString(@"saoqiang_switchart_theme");
        if ([vc respondsToSelector:themeBtnSel]) {
            id btn = diSQMsg0(vc, themeBtnSel);
            SEL menuSel = NSSelectorFromString(@"menu");
            if (btn && [btn respondsToSelector:menuSel]) {
                id m = diSQMsg0(btn, menuSel);
                diSQFilterMenu(m);
            }
        }
    } @catch (NSException *e) { /* 外观微调失败不影响原页面 */ }
}

+ (void)installIfNeeded {
    if (diSQInstalled) return;
    Class cls = NSClassFromString(@"SaoqiangSwitchArtRootListController");
    if (!cls) return;

    /* 1) 主题菜单生成后剔除被删的 10 个主题 (不改 themeNames 数量, 不破坏索引) */
    SEL utlSel = NSSelectorFromString(@"saoqiang_switchart_updateThemeLabels");
    Method utl = class_getInstanceMethod(cls, utlSel);
    if (utl) {
        IMP origIMP = method_getImplementation(utl);
        IMP newIMP = imp_implementationWithBlock(^void(id self) {
            @try {
                ((void (*)(id, SEL))origIMP)(self, utlSel);
            } @catch (NSException *e) { }
            @try {
                SEL thSel = NSSelectorFromString(@"saoqiang_switchart_theme");
                if ([self respondsToSelector:thSel]) {
                    id btn = diSQMsg0(self, thSel);
                    SEL menuSel = NSSelectorFromString(@"menu");
                    if (btn && [btn respondsToSelector:menuSel]) {
                        diSQFilterMenu(diSQMsg0(btn, menuSel));
                    }
                }
            } @catch (NSException *e) { }
        });
        method_setImplementation(utl, newIMP);
    }

    /* 2) 原控制器若重建右上角语言按钮, 立即清掉 */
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
