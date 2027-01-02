#import "DISaoqiangPatch.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

/* 3.5.9 — 在 3.5.1 (0.5.26 合并版作者原版设置页) 基础上做最小化外观定制:
   3.5.9: 撤销 3.5.7/3.5.8 对共享导航栏与 UIWindow 的全局修改(会带灰其他页面),
   只在本页 vc.view 范围内处理溢出到顶部的深色背景层, 并修正作者 backdrop ivar 名。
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

/* 3.5.9: 只处理本页 vc.view 内部向上溢出/全屏的通栏深色背景层。
   作者原版深色背景是 vc.view 的子视图, 配合透明导航栏会在「全局开关」标题后透出黑色;
   仅当子视图宽度接近整屏且覆盖了顶部区域时才改浅, 不影响任何卡片与开关素材。 */
static void diQLightenTopOverflow(UIView *root) {
    if (!root) return;
    NSMutableArray<UIView *> *q = [root.subviews mutableCopy];
    while (q.count) {
        UIView *v = q.firstObject;
        [q removeObjectAtIndex:0];
        [q addObjectsFromArray:v.subviews];
        if ([v isKindOfClass:[UILabel class]] || [v isKindOfClass:[UIButton class]]) continue;
        CGRect f = [v convertRect:v.bounds toView:root];
        BOOL wide = f.size.width >= root.bounds.size.width * 0.85;
        BOOL reachesTop = f.origin.y <= 8.0 || f.size.height >= root.bounds.size.height * 0.9;
        if (!wide || !reachesTop) continue;

        BOOL dark = NO;
        CGFloat lum = 0, alpha = 1;
        if (diQComponents(v.backgroundColor, &lum, &alpha) && alpha > 0.3 && lum < 0.45) dark = YES;
        for (CALayer *ly in v.layer.sublayers) {
            if ([ly isKindOfClass:[CAGradientLayer class]]) dark = YES;
        }
        if (dark) {
            v.backgroundColor = diQHex(0xF4F4F8);
            diQHideGradientLayers(v);
            for (UIView *sv in v.subviews) {
                if ([sv isKindOfClass:[UIImageView class]]) sv.hidden = YES;
            }
        }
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

    @try {
        UINavigationBar *bar = vc.navigationController.navigationBar;
        bar.barStyle = UIBarStyleDefault;
        bar.backgroundColor = diQHex(0xF4F4F8);
        bar.barTintColor = diQHex(0xF4F4F8);
        bar.tintColor = [UIColor systemBlueColor];
        bar.titleTextAttributes = @{NSForegroundColorAttributeName: diQHex(0x1C1C1E)};
    } @catch (NSException *e) { }

    /* 3.5.9: 隐藏原版深色背景层(作者 ivar 带下划线 _saoqiang_switchart_backdrop),
       遍历所有含 backdrop/background 的 ivar 兜底; 仅作用于本控制器实例。 */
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
                    ((UIView *)obj).hidden = YES;
                }
            }
        }
        if (ivs) free(ivs);
    } @catch (NSException *e) { }

    @try {
        UIView *root = vc.viewIfLoaded;
        if (root) {
            diQWalk(root, YES);
            diQLightenTopOverflow(root);
        }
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
