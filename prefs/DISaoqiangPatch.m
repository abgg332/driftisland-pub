#import "DISaoqiangPatch.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

/* 3.2.30 — 定制内嵌的「骚强动态开关」原版设置页。
   不改写第三方二进制；在其控制器类加载后，用 Objective-C runtime 做最小 swizzle。 */

static BOOL diSQInstalled = NO;

/* 用户划线要求删除的 10 个主题；保留其余 9 个。
   这些字符串是 bundle 内的本地化 key (中文环境即显示值)。 */
static NSArray<NSString *> *diSQRemovedThemes(void) {
    return @[
        @"日落", @"萤火花园", @"荧光珊瑚", @"星云",
        @"写轮眼 · 紫", @"写轮眼 · 红", @"写轮眼 · 粉",
        @"鬼面封印", @"冥龙锁链", @"须佐与夜凯"
    ];
}

/* 从主题数组元素里取出可读的中文名 (元素可能是 NSAttributedString / NSString / 自定义对象)。 */
static NSString *diSQThemeNameFromObject(id obj) {
    if (!obj) return nil;
    if ([obj isKindOfClass:[NSAttributedString class]]) return [(NSAttributedString *)obj string];
    if ([obj isKindOfClass:[NSString class]]) return (NSString *)obj;
    if ([obj respondsToSelector:@selector(string)]) {
        id s = [obj performSelector:@selector(string)];
        if ([s isKindOfClass:[NSString class]]) return s;
    }
    return [obj description];
}

@implementation DISaoqiangPatch

/* 删语言按钮 + 浅色背景 (在 viewDidLoad / viewWillAppear 之后调用) */
+ (void)applyAppearance:(id)vcObj {
    UIViewController *vc = (UIViewController *)vcObj;
    @try {
        vc.navigationItem.rightBarButtonItem = nil;
        vc.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
        if ([vc respondsToSelector:@selector(tableView)]) {
            id tvObj = [vc performSelector:@selector(tableView)];
            if ([tvObj isKindOfClass:[UITableView class]]) {
                UITableView *tv = (UITableView *)tvObj;
                tv.backgroundColor = [UIColor systemGroupedBackgroundColor];
                tv.separatorColor = [UIColor separatorColor];
                [tv reloadData];
            }
        }
    } @catch (NSException *e) { /* 外观微调失败不影响原页面 */ }
}

+ (void)installIfNeeded {
    if (diSQInstalled) return;
    Class cls = NSClassFromString(@"SaoqiangSwitchArtRootListController");
    if (!cls) return;

    /* 1) 过滤主题数组: hook saoqiang_switchart_themeNames */
    SEL namesSel = NSSelectorFromString(@"saoqiang_switchart_themeNames");
    Method namesM = class_getInstanceMethod(cls, namesSel);
    if (!namesM) namesM = class_getClassMethod(cls, namesSel); /* 兜底: 类方法 */
    if (namesM) {
        IMP origIMP = method_getImplementation(namesM);
        __block IMP blockOrig = origIMP;
        IMP newIMP = imp_implementationWithBlock(^NSArray *(id self) {
            NSArray *full = ((NSArray *(*)(id, SEL))blockOrig)(self, namesSel);
            if (![full isKindOfClass:[NSArray class]]) return full;
            NSArray *removed = diSQRemovedThemes();
            NSMutableArray *kept = [NSMutableArray arrayWithCapacity:full.count];
            NSMutableArray *map = [NSMutableArray arrayWithCapacity:full.count]; // 新索引 -> 原索引
            for (NSUInteger i = 0; i < full.count; i++) {
                id obj = full[i];
                NSString *nm = diSQThemeNameFromObject(obj);
                BOOL drop = NO;
                for (NSString *r in removed) {
                    if (nm && [nm rangeOfString:r].location != NSNotFound) { drop = YES; break; }
                }
                if (!drop) {
                    [kept addObject:obj];
                    [map addObject:@(i)];
                }
            }
            objc_setAssociatedObject(self, "diSQIndexMap", map, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return kept;
        });
        method_setImplementation(namesM, newIMP);
    }

    /* 2) 修正主题切换索引: hook saoqiang_switchart_themeChanged:
       过滤后点击第 k 项 -> 需要按原索引 map[k] 去设置主题，避免错位。 */
    SEL changedSel = NSSelectorFromString(@"saoqiang_switchart_themeChanged:");
    Method changedM = class_getInstanceMethod(cls, changedSel);
    if (changedM && namesM) {
        IMP origIMP = method_getImplementation(changedM);
        __block IMP blockOrig = origIMP;
        IMP newIMP = imp_implementationWithBlock(^void(id self, NSUInteger idx) {
            NSArray *map = objc_getAssociatedObject(self, "diSQIndexMap");
            NSUInteger real = idx;
            if (map && idx < map.count) real = [map[idx] unsignedIntegerValue];
            ((void (*)(id, SEL, NSUInteger))blockOrig)(self, changedSel, real);
        });
        method_setImplementation(changedM, newIMP);
    }

    /* 3) 页面外观: hook viewDidLoad + viewWillAppear: —— 删语言按钮 + 浅色背景 */
    SEL vdlSel = @selector(viewDidLoad);
    Method vdl = class_getInstanceMethod(cls, vdlSel);
    if (vdl) {
        IMP origIMP = method_getImplementation(vdl);
        __block IMP blockOrig = origIMP;
        IMP newIMP = imp_implementationWithBlock(^void(id self) {
            ((void (*)(id, SEL))blockOrig)(self, vdlSel);
            dispatch_async(dispatch_get_main_queue(), ^{
                [DISaoqiangPatch applyAppearance:self];
            });
        });
        method_setImplementation(vdl, newIMP);
    }
    SEL vwaSel = @selector(viewWillAppear:);
    Method vwa = class_getInstanceMethod(cls, vwaSel);
    if (vwa) {
        IMP origIMP = method_getImplementation(vwa);
        __block IMP blockOrig = origIMP;
        IMP newIMP = imp_implementationWithBlock(^void(id self, BOOL animated) {
            ((void (*)(id, SEL, BOOL))blockOrig)(self, vwaSel, animated);
            dispatch_async(dispatch_get_main_queue(), ^{
                [DISaoqiangPatch applyAppearance:self];
            });
        });
        method_setImplementation(vwa, newIMP);
    }

    diSQInstalled = YES;
}

@end
