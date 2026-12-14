/* ============================================================
   全局弹窗 —— 玻璃磨砂卡片 (3.1.92)
   思路参考 GlassAlertX:
     · 只注入带 UIAlertController 的进程(Filter Classes), 不依赖 SpringBoard
     · hook UIAlertController 展示时机, 把系统 alert 的卡片容器重新做成
       UIBlurEffect -> UIVisualEffectView(实时系统材质模糊)
       + 半透明 tint + 连续大圆角 + 细高光描边 + 阴影
     · 原生标题/正文/输入框/按钮全部保留, 只改外观, 不重建内容, 不拦截点击
     · 开关: com.abgg332.driftisland / glassAlertOn
   ============================================================ */
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <substrate.h>

static NSString *const kGAXDomain = @"com.abgg332.driftisland";
static const CGFloat kGAXRadius = 28.0;

static BOOL gaxEnabled(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kGAXDomain);
    id v = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("glassAlertOn"), (__bridge CFStringRef)kGAXDomain));
    return [v boolValue];
}

static BOOL gaxHasContent(UIView *v) {
    if (!v) return NO;
    if ([v isKindOfClass:UILabel.class] || [v isKindOfClass:UIControl.class] ||
        [v isKindOfClass:UITextField.class] || [v isKindOfClass:UITextView.class]) return YES;
    for (UIView *s in v.subviews) if (gaxHasContent(s)) return YES;
    return NO;
}

/* 找系统 alert 的主卡片容器: 含文字/按钮、面积最大的圆角/alert 类视图 */
static UIView *gaxFindPanel(UIView *root) {
    UIView *best = nil;
    CGFloat bestArea = 0;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    int guard = 0;
    while (stack.count && guard++ < 400) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        if (v != root) {
            CGRect b = v.bounds;
            CGFloat area = b.size.width * b.size.height;
            BOOL sizeOK = (b.size.width > 160 && b.size.width < 560 && b.size.height > 50);
            if (sizeOK && area > bestArea) {
                NSString *cn = NSStringFromClass(v.class) ?: @"";
                BOOL looksAlert = [cn containsString:@"Alert"] || [cn containsString:@"Sheet"] ||
                                  v.layer.cornerRadius > 2.0 || v.layer.masksToBounds;
                if (looksAlert && gaxHasContent(v)) { best = v; bestArea = area; }
            }
        }
        for (UIView *s in v.subviews) [stack addObject:s];
    }
    return best;
}

static void gaxApply(UIAlertController *ac) {
    if (![ac isKindOfClass:UIAlertController.class]) return;
    if (!gaxEnabled()) return;
    if (ac.preferredStyle != UIAlertControllerStyleAlert) return;
    if (objc_getAssociatedObject(ac, "gaxStyled")) return;
    UIView *root = ac.view;
    if (!root) return;
    UIView *panel = gaxFindPanel(root);
    if (!panel || panel.bounds.size.width < 120) return;
    objc_setAssociatedObject(ac, "gaxStyled", @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @try {
        /* 1) 隐藏原生背景层(不隐藏包着文字/按钮的层, 避免内容消失) */
        for (UIView *sub in panel.subviews) {
            NSString *cn = NSStringFromClass(sub.class) ?: @"";
            BOOL bgLike = [cn containsString:@"Backdrop"] || [cn containsString:@"VisualEffect"] ||
                          [cn containsString:@"Background"] || [cn containsString:@"Material"];
            if (bgLike && !gaxHasContent(sub)) sub.hidden = YES;
        }
        panel.backgroundColor = [UIColor clearColor];
        panel.opaque = NO;

        /* 2) 连续大圆角 + 高光描边 + 阴影 */
        panel.layer.cornerRadius = kGAXRadius;
        panel.layer.cornerCurve = kCACornerCurveContinuous;
        panel.layer.borderWidth = 1.0;
        panel.layer.borderColor = [[UIColor colorWithWhite:1.0 alpha:0.28] CGColor];
        panel.layer.masksToBounds = NO;
        panel.layer.shadowColor = [UIColor blackColor].CGColor;
        panel.layer.shadowOffset = CGSizeMake(0, 12);
        panel.layer.shadowOpacity = 0.18;
        panel.layer.shadowRadius = 28;

        /* 3) 系统实时材质模糊 + 半透明 tint (与 GlassAlertX 同一原理链) */
        UIVisualEffectView *fx = objc_getAssociatedObject(panel, "gaxFx");
        if (!fx) {
            UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial];
            fx = [[UIVisualEffectView alloc] initWithEffect:blur];
            fx.frame = panel.bounds;
            fx.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            fx.layer.cornerRadius = kGAXRadius;
            fx.layer.cornerCurve = kCACornerCurveContinuous;
            fx.clipsToBounds = YES;
            fx.userInteractionEnabled = NO;

            UIView *tint = [[UIView alloc] initWithFrame:fx.contentView.bounds];
            tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            tint.backgroundColor = [[UIColor systemBackgroundColor] colorWithAlphaComponent:0.18];
            tint.userInteractionEnabled = NO;
            [fx.contentView addSubview:tint];

            [panel insertSubview:fx atIndex:0];
            objc_setAssociatedObject(panel, "gaxFx", fx, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } @catch (__unused NSException *e) {}
}

static void (*gaxOrigViewDidAppear)(id, SEL, BOOL);
static void gaxHookViewDidAppear(UIAlertController *self, SEL _cmd, BOOL animated) {
    gaxOrigViewDidAppear(self, _cmd, animated);
    @try { gaxApply(self); } @catch (__unused NSException *e) {}
}

static void (*gaxOrigViewDidLayout)(id, SEL);
static void gaxHookViewDidLayout(UIAlertController *self, SEL _cmd) {
    gaxOrigViewDidLayout(self, _cmd);
    @try { gaxApply(self); } @catch (__unused NSException *e) {}
}

__attribute__((constructor)) static void gaxInit(void) {
    @autoreleasepool {
        Class c = objc_getClass("UIAlertController");
        if (!c) return;
        Method m1 = class_getInstanceMethod(c, @selector(viewDidAppear:));
        if (m1) MSHookMessageEx(c, @selector(viewDidAppear:), (IMP)gaxHookViewDidAppear, (IMP *)&gaxOrigViewDidAppear);
        Method m2 = class_getInstanceMethod(c, @selector(viewDidLayoutSubviews));
        if (m2) MSHookMessageEx(c, @selector(viewDidLayoutSubviews), (IMP)gaxHookViewDidLayout, (IMP *)&gaxOrigViewDidLayout);
    }
}
