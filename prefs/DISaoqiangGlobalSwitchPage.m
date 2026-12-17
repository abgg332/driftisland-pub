#import "DISaoqiangGlobalSwitchPage.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>

/* 3.2.42 —— 全局开关页（以 3.2.32.1 原版骚强设置页为基础改浅色版）:
   保留原来的三块内容：实时预览卡片 / 启用插件 / 内置主题；
   删除顶部「星瞳 · 一触开合，星河始终流动…」文案区与「换上你的宇宙」自定义素材区；
   所有颜色改为浅色，导航标题改为「全局开关」。 */

static NSString *const kDISGPrefsDomain = @"com.saoqiang.switchart";
static NSString *const kDISGPrefsChanged = @"com.saoqiang.switchart.preferences-changed";

static NSArray<NSDictionary *> *DISGThemeList(void) {
    static NSArray<NSDictionary *> *list = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        /* 3.2.48: 按用户划线/圈注删掉 6 套 —— 须佐与夜凯(1)/极光(3)/日落(4)/
           鬼面封印(16)/魔刀出鞘(17)/冥龙锁链(18), 保留 13 套。
           索引仍与 dylib 的 themeNames 数组顺序严格一致(不可改动索引值):
           0 鸦群与白鸽 / 2 彩虹云 / 5 萤火花园 / 6 荧光珊瑚 / 7 樱花 / 8 星云 /
           9 写轮眼·紫 / 10 写轮眼·蓝 / 11 写轮眼·红 / 12 写轮眼·粉 /
           13 写轮眼·绿 / 14 果冻 / 15 昼夜。 */
        list = @[
            @{@"title": @"鸦群与白鸽", @"index": @0},
            @{@"title": @"彩虹云",     @"index": @2},
            @{@"title": @"萤火花园",   @"index": @5},
            @{@"title": @"荧光珊瑚",   @"index": @6},
            @{@"title": @"樱花",       @"index": @7},
            @{@"title": @"星云",       @"index": @8},
            @{@"title": @"写轮眼·紫",  @"index": @9},
            @{@"title": @"写轮眼·蓝",  @"index": @10},
            @{@"title": @"写轮眼·红",  @"index": @11},
            @{@"title": @"写轮眼·粉",  @"index": @12},
            @{@"title": @"写轮眼·绿",  @"index": @13},
            @{@"title": @"果冻",       @"index": @14},
            @{@"title": @"昼夜",       @"index": @15},
        ];
    });
    return list;
}

static NSString *DISGThemeTitleForIndex(NSInteger idx) {
    for (NSDictionary *d in DISGThemeList()) {
        if ([d[@"index"] integerValue] == idx) return d[@"title"];
    }
    return @"昼夜";
}

static BOOL DISGThemeIndexValid(NSInteger idx) {
    for (NSDictionary *d in DISGThemeList()) {
        if ([d[@"index"] integerValue] == idx) return YES;
    }
    return NO;
}

/* 与 3.2.39 相同：由 DriftIslandPrefs.bundle 反推 RootHide 安装根，找到引擎实际读写的 canonical plist */
static NSString *DISGInstallRootPath(void) {
    static NSString *root = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *bundlePath = [NSBundle bundleForClass:[DISaoqiangGlobalSwitchPage class]].bundlePath ?: @"";
        NSRange r = [bundlePath rangeOfString:@".jbroot-"];
        if (r.location != NSNotFound) {
            NSUInteger end = r.location;
            while (end < bundlePath.length) {
                unichar c = [bundlePath characterAtIndex:end];
                if (c == '/') break;
                end++;
            }
            if (end > r.location) root = [bundlePath substringToIndex:end];
        }
        if (!root.length && bundlePath.length) {
            NSString *p = bundlePath;
            for (int i = 0; i < 3; i++) p = [p stringByDeletingLastPathComponent];
            if (p.length && ![p isEqualToString:@"/"] && ![p hasSuffix:@"PreferenceBundles"]) root = p;
        }
        if (!root.length) root = @"";
    });
    return root;
}

static NSString *DISGCanonicalPrefsPath(void) {
    static NSString *path = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *rel = @"/var/mobile/Library/Preferences/com.saoqiang.switchart.plist";
        NSString *root = DISGInstallRootPath();
        path = root.length ? [root stringByAppendingString:rel] : rel;
        if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
            NSString *alt = [@"/var/jb" stringByAppendingString:rel];
            if ([[NSFileManager defaultManager] fileExistsAtPath:alt]) path = alt;
        }
    });
    return path;
}

static NSDictionary *DISGReadPrefsDict(void) {
    NSDictionary *dict = nil;
    @try {
        NSData *data = [NSData dataWithContentsOfFile:DISGCanonicalPrefsPath()];
        if (data.length) {
            id pl = [NSPropertyListSerialization propertyListWithData:data
                                                              options:NSPropertyListImmutable
                                                               format:NULL error:NULL];
            if ([pl isKindOfClass:[NSDictionary class]]) dict = pl;
        }
    } @catch (NSException *e) { }
    if (!dict) {
        @try {
            NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kDISGPrefsDomain];
            id s = [d persistentDomainForName:kDISGPrefsDomain];
            if ([s isKindOfClass:[NSDictionary class]]) dict = s;
        } @catch (NSException *e) { }
    }
    return dict;
}

static void DISGWritePrefsChanges(NSDictionary *changes) {
    if (!changes.count) return;
    NSString *path = DISGCanonicalPrefsPath();
    NSMutableDictionary *dict = [DISGReadPrefsDict() mutableCopy] ?: [NSMutableDictionary dictionary];
    [dict addEntriesFromDictionary:changes];
    @try {
        NSData *out = [NSPropertyListSerialization dataWithPropertyList:dict
                                                                 format:NSPropertyListBinaryFormat_v1_0
                                                                options:0 error:NULL];
        if (out) {
            [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent]
                                      withIntermediateDirectories:YES attributes:nil error:NULL];
            [out writeToFile:path options:NSDataWritingAtomic error:NULL];
        }
    } @catch (NSException *e) { }
    @try {
        NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kDISGPrefsDomain];
        [d setPersistentDomain:dict forName:kDISGPrefsDomain];
        [d synchronize];
    } @catch (NSException *e) { }
    for (id key in changes) {
        if (![key isKindOfClass:[NSString class]]) continue;
        CFPreferencesSetAppValue((__bridge CFStringRef)key,
                                 (__bridge CFPropertyListRef)changes[key],
                                 (__bridge CFStringRef)kDISGPrefsDomain);
    }
    CFPreferencesAppSynchronize((__bridge CFStringRef)kDISGPrefsDomain);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)kDISGPrefsChanged, NULL, NULL, YES);
}

/* 设置进程里若还没 load 内嵌的骚强设置页 bundle, 这里直接 load, 拿到原版预览控件类 */
static void DISGEnsurePrefsBundleLoaded(void) {
    static BOOL loaded = NO;
    if (loaded && NSClassFromString(@"SaoqiangSwitchArtPrefsPreview")) return;
    NSMutableArray<NSString *> *cands = [NSMutableArray array];
    for (NSBundle *lb in [NSBundle allBundles]) {
        NSString *bp = [lb bundlePath] ?: @"";
        NSRange r = [bp rangeOfString:@"PreferenceBundles"];
        if (r.location == NSNotFound) continue;
        [cands addObject:[[bp substringToIndex:NSMaxRange(r)]
            stringByAppendingPathComponent:@"SaoqiangSwitchArtPrefs.bundle"]];
    }
    NSString *root = DISGInstallRootPath();
    if (root.length) {
        [cands addObject:[root stringByAppendingPathComponent:
            @"Library/PreferenceBundles/SaoqiangSwitchArtPrefs.bundle"]];
    }
    [cands addObjectsFromArray:@[
        @"/var/jb/Library/PreferenceBundles/SaoqiangSwitchArtPrefs.bundle",
        @"/Library/PreferenceBundles/SaoqiangSwitchArtPrefs.bundle"
    ]];
    for (NSString *p in cands) {
        if (!p.length) continue;
        NSBundle *b = [NSBundle bundleWithPath:p];
        if (!b) continue;
        NSError *err = nil;
        [b loadAndReturnError:&err];
        if (!NSClassFromString(@"SaoqiangSwitchArtPrefsPreview")) {
            NSString *ep = [b executablePath];
            if (ep.length) dlopen(ep.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
        }
        if (NSClassFromString(@"SaoqiangSwitchArtPrefsPreview")) {
            loaded = YES;
            return;
        }
    }
}

static UIColor *DISGColor(unsigned hex) {
    return [UIColor colorWithRed:((hex >> 16) & 255) / 255.0
                           green:((hex >> 8) & 255) / 255.0
                            blue:(hex & 255) / 255.0
                           alpha:1.0];
}

/* 3.2.51: 1x1 全透明图, 配合 NSTextAttachment.bounds 作菜单里的精确占位宽度,
   把每一行的缩略图推到同一条右边界上 */
static UIImage *DISGClearImage(void) {
    static UIImage *img = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(1, 1)];
        img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) { }];
    });
    return img;
}

@interface DISaoqiangGlobalSwitchPage ()
@property (nonatomic, strong) UIView *previewView;
@property (nonatomic, strong) UISwitch *enabledSwitch;
@property (nonatomic, strong) UIButton *stateButton;
@property (nonatomic, strong) UIButton *themeButton;
@property (nonatomic, strong) UILabel *previewNote;
@property (nonatomic, strong) UILabel *themeNote;
@property (nonatomic, assign) NSInteger themeIndex;
@property (nonatomic, assign) BOOL previewOn;
/* 3.2.50: 每个内置主题名后面的开关缩略图 —— 用原版预览控件离屏渲染, 与原版设置页一致 */
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, UIImage *> *themeThumbs;
@end

@implementation DISaoqiangGlobalSwitchPage

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"全局开关";
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;

    DISGEnsurePrefsBundleLoaded();

    NSDictionary *prefs = DISGReadPrefsDict();
    NSInteger theme = [prefs[@"builtinTheme"] respondsToSelector:@selector(integerValue)]
                        ? [prefs[@"builtinTheme"] integerValue] : 15;
    if (!DISGThemeIndexValid(theme)) theme = 15;
    self.themeIndex = theme;
    self.previewOn = YES;

    self.view.backgroundColor = DISGColor(0xF4F4F8);

    UINavigationBarAppearance *appearance = [UINavigationBarAppearance new];
    [appearance configureWithOpaqueBackground];
    appearance.backgroundColor = DISGColor(0xFFFFFF);
    appearance.shadowColor = DISGColor(0xE9E8EF);
    appearance.titleTextAttributes = @{NSForegroundColorAttributeName: DISGColor(0x1C1C1E)};
    self.navigationItem.standardAppearance = appearance;
    self.navigationItem.scrollEdgeAppearance = appearance;
    self.navigationItem.compactAppearance = appearance;
    self.navigationController.navigationBar.tintColor = DISGColor(0x5B6CF0);
    self.view.tintColor = DISGColor(0x5B6CF0);

    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.alwaysBounceVertical = YES;
    [self.view addSubview:scroll];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 18.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
        [scroll.contentLayoutGuide.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:20],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-30],
        [stack.centerXAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.centerXAnchor],
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:16],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-16],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:520]
    ]];
    NSLayoutConstraint *width = [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-32];
    width.priority = 999;
    width.active = YES;

    [stack addArrangedSubview:[self buildPreviewCard]];
    [stack addArrangedSubview:[self buildEnabledCard]];
    [stack addArrangedSubview:[self buildThemeCard]];

    [self reloadPreview];
    /* 3.2.51: 页面一加载就并发渲染全部主题缩略图, 打开主题菜单时图已全部到位 */
    [self generateThemeThumbs];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.navigationController.navigationBar.tintColor = DISGColor(0x5B6CF0);
    /* 3.2.43: 原版页面在 viewWillAppear 里 setPlaying:YES 才会跑实时动态, 之前漏了导致预览静止 */
    [self reloadPreview];
    SEL playSel = NSSelectorFromString(@"saoqiang_switchart_setPlaying:");
    if (self.previewView && [self.previewView respondsToSelector:playSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(self.previewView, playSel, YES);
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    SEL playSel = NSSelectorFromString(@"saoqiang_switchart_setPlaying:");
    if (self.previewView && [self.previewView respondsToSelector:playSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(self.previewView, playSel, YES);
    }
    /* 3.2.50: 用原版渲染器离屏生成每套主题的开关缩略图, 生成后刷新主题菜单(图一效果);
       3.2.51 起页面加载时就并发渲染好, 这里只兜底(已生成会直接 return) */
    [self generateThemeThumbs];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    SEL playSel = NSSelectorFromString(@"saoqiang_switchart_setPlaying:");
    if (self.previewView && [self.previewView respondsToSelector:playSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(self.previewView, playSel, NO);
    }
}

#pragma mark - 浅色卡片

- (UIStackView *)cardWithViews:(NSArray<UIView *> *)views {
    UIStackView *card = [[UIStackView alloc] initWithArrangedSubviews:views];
    card.axis = UILayoutConstraintAxisVertical;
    card.spacing = 14.0;
    card.backgroundColor = [UIColor whiteColor];
    card.layer.cornerRadius = 20.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.borderWidth = 1.0;
    card.layer.borderColor = DISGColor(0xE7E5EF).CGColor;
    card.layoutMargins = UIEdgeInsetsMake(17, 17, 17, 17);
    card.layoutMarginsRelativeArrangement = YES;
    return card;
}

- (UILabel *)label:(NSString *)text size:(CGFloat)size weight:(UIFontWeight)weight color:(UIColor *)color {
    UILabel *l = [UILabel new];
    l.text = text;
    l.numberOfLines = 0;
    l.font = [UIFont systemFontOfSize:size weight:weight];
    l.textColor = color;
    return l;
}

#pragma mark - 实时预览卡片

- (UIView *)buildPreviewCard {
    UIColor *muted = DISGColor(0x8E8E93);
    UIColor *accent = DISGColor(0x5B6CF0);

    UILabel *caption = [self label:@"实时预览" size:12 weight:UIFontWeightSemibold color:muted];

    self.stateButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.stateButton.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    self.stateButton.backgroundColor = DISGColor(0xEEF1FF);
    self.stateButton.layer.cornerRadius = 13.0;
    self.stateButton.layer.cornerCurve = kCACornerCurveContinuous;
    [self.stateButton.heightAnchor constraintEqualToConstant:30.0].active = YES;
    [self.stateButton.widthAnchor constraintEqualToConstant:126.0].active = YES;
    [self.stateButton setTitleColor:accent forState:UIControlStateNormal];
    [self.stateButton addTarget:self action:@selector(stateButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    self.stateButton.accessibilityLabel = @"切换预览状态";
    self.stateButton.accessibilityHint = @"仅预览，不改变系统状态";

    UIView *spacer = [UIView new];
    [spacer setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[caption, spacer, self.stateButton]];
    header.axis = UILayoutConstraintAxisHorizontal;
    header.alignment = UIStackViewAlignmentCenter;
    header.spacing = 10.0;

    UILabel *disclaimer = [self label:@"仅预览，不改变系统状态" size:12 weight:UIFontWeightRegular color:muted];
    disclaimer.textAlignment = NSTextAlignmentCenter;

    UIView *pv = nil;
    Class pvCls = NSClassFromString(@"SaoqiangSwitchArtPrefsPreview");
    if (pvCls) {
        pv = [[pvCls alloc] initWithFrame:CGRectMake(0.0, 0.0, 290.0, 144.0)];
        pv.backgroundColor = [UIColor clearColor];
        [pv.heightAnchor constraintEqualToConstant:144.0].active = YES;
        SEL addTargetSel = NSSelectorFromString(@"addTarget:action:forControlEvents:");
        if ([pv respondsToSelector:addTargetSel]) {
            ((void (*)(id, SEL, id, SEL, NSUInteger))objc_msgSend)(
                pv, addTargetSel, self, @selector(previewChanged), UIControlEventValueChanged);
        }
    }
    self.previewView = pv ?: [UIView new];
    if (!pv) [self.previewView.heightAnchor constraintEqualToConstant:144.0].active = YES;

    UILabel *gesture = [self label:@"轻点切换，或左右拖动\n拇指 · 独立旋转    /    轨道 · 双态流星"
                             size:11 weight:UIFontWeightRegular color:muted];
    gesture.textAlignment = NSTextAlignmentCenter;

    self.previewNote = [self label:@"" size:11 weight:UIFontWeightRegular color:DISGColor(0xD9794A)];
    self.previewNote.textAlignment = NSTextAlignmentCenter;
    self.previewNote.hidden = YES;

    __weak typeof(self) weakSelf = self;
    SEL issueSel = NSSelectorFromString(@"setSaoqiang_switchart_mediaIssue:");
    if (pv && [pv respondsToSelector:issueSel]) {
        void (^issueBlock)(NSString *) = ^(NSString *message) {
            DISaoqiangGlobalSwitchPage *ss = weakSelf;
            if (!ss) return;
            ss.previewNote.text = message;
            ss.previewNote.hidden = message.length == 0;
        };
        ((void (*)(id, SEL, id))objc_msgSend)(pv, issueSel, issueBlock);
    }

    UIStackView *card = [self cardWithViews:@[header, disclaimer, self.previewView, gesture, self.previewNote]];
    return card;
}

- (void)updateStateButton {
    if (self.previewOn) {
        [self.stateButton setTitle:@"● ON · 已开启" forState:UIControlStateNormal];
    } else {
        [self.stateButton setTitle:@"○ OFF · 已关闭" forState:UIControlStateNormal];
    }
}

- (void)setPreviewOn:(BOOL)on animated:(BOOL)animated {
    _previewOn = on;
    if (self.previewView) {
        SEL setOnSel = NSSelectorFromString(@"saoqiang_switchart_setOn:animated:");
        if ([self.previewView respondsToSelector:setOnSel]) {
            ((void (*)(id, SEL, BOOL, BOOL))objc_msgSend)(self.previewView, setOnSel, on, animated);
        }
    }
    [self updateStateButton];
}

- (void)stateButtonTapped {
    [self setPreviewOn:!self.previewOn animated:YES];
}

- (void)previewChanged {
    if (!self.previewView) return;
    SEL getter = NSSelectorFromString(@"saoqiang_switchart_on");
    if ([self.previewView respondsToSelector:getter]) {
        self.previewOn = ((BOOL (*)(id, SEL))objc_msgSend)(self.previewView, getter);
    }
    [self updateStateButton];
}

- (void)reloadPreview {
    if (!self.previewView) return;
    SEL applySel = NSSelectorFromString(@"saoqiang_switchart_applyPreferences:");
    if ([self.previewView respondsToSelector:applySel]) {
        /* 3.2.43: 和原版一样用完整偏好快照(含自定义素材槽/动画设置), 只覆盖当前主题索引,
           这样预览的画面、动效、素材与之前原版页面完全一致, 不走简化参数。 */
        NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithDictionary:DISGReadPrefsDict() ?: @{}];
        dict[@"builtinTheme"] = @(self.themeIndex);
        if (!dict[@"animate"]) dict[@"animate"] = @YES;
        if (!dict[@"rotate"]) dict[@"rotate"] = @YES;
        if (!dict[@"rotationSeconds"]) dict[@"rotationSeconds"] = @2.4;
        ((void (*)(id, SEL, id))objc_msgSend)(self.previewView, applySel, dict);
    }
    [self setPreviewOn:self.previewOn animated:NO];
    [self updateThemeButton];
}

- (void)updateThemeButton {
    NSString *title = DISGThemeTitleForIndex(self.themeIndex);
    [self.themeButton setTitle:[NSString stringWithFormat:@"∨ %@", title] forState:UIControlStateNormal];
}

#pragma mark - 启用插件卡片

- (UIView *)buildEnabledCard {
    UIColor *primary = DISGColor(0x1C1C1E);
    UIColor *muted = DISGColor(0x8E8E93);

    UILabel *title = [self label:@"启用插件" size:16 weight:UIFontWeightSemibold color:primary];
    UILabel *note = [self label:@"将所选主题应用到系统开关；关闭不影响此处预览。"
                            size:12 weight:UIFontWeightRegular color:muted];
    UIStackView *text = [[UIStackView alloc] initWithArrangedSubviews:@[title, note]];
    text.axis = UILayoutConstraintAxisVertical;
    text.spacing = 5.0;

    self.enabledSwitch = [UISwitch new];
    self.enabledSwitch.onTintColor = DISGColor(0x6C7BF5);
    self.enabledSwitch.accessibilityLabel = @"启用插件";
    [self.enabledSwitch addTarget:self action:@selector(enabledChanged) forControlEvents:UIControlEventValueChanged];
    [self.enabledSwitch setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.enabledSwitch setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    NSDictionary *prefs = DISGReadPrefsDict();
    id enabled = prefs[@"enabled"];
    BOOL on = [enabled respondsToSelector:@selector(boolValue)] ? [enabled boolValue] : YES;
    self.enabledSwitch.on = on;

    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[text, self.enabledSwitch]];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 14.0;
    return [self cardWithViews:@[row]];
}

- (void)enabledChanged {
    BOOL on = self.enabledSwitch.isOn;
    DISGWritePrefsChanges(@{@"enabled": @(on)});
}

#pragma mark - 内置主题卡片

- (UIView *)buildThemeCard {
    UIColor *primary = DISGColor(0x1C1C1E);
    UIColor *muted = DISGColor(0x8E8E93);
    UIColor *accent = DISGColor(0x5B6CF0);

    UILabel *title = [self label:@"内置主题" size:16 weight:UIFontWeightSemibold color:primary];

    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.titleLabel.font = [UIFont systemFontOfSize:16.0 weight:UIFontWeightSemibold];
    button.backgroundColor = DISGColor(0xEEF1FF);
    button.layer.cornerRadius = 13.0;
    button.layer.cornerCurve = kCACornerCurveContinuous;
    [button.heightAnchor constraintEqualToConstant:46.0].active = YES;
    [button setTitleColor:accent forState:UIControlStateNormal];
    button.showsMenuAsPrimaryAction = YES;
    button.accessibilityLabel = @"内置主题";
    self.themeButton = button;

    self.themeNote = [self label:@"切换后立即应用到系统开关。" size:12 weight:UIFontWeightRegular color:muted];

    [self rebuildThemeMenu];

    UIStackView *card = [self cardWithViews:@[title, button, self.themeNote]];
    return card;
}

- (void)rebuildThemeMenu {
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIMenuElement *> *actions = [NSMutableArray array];
    /* 3.2.51: 统一右对齐 —— 先量出最长主题名的宽度, 短名字用透明占位附件补齐,
       这样每一行的缩略图都落在同一条右边界上(不再跟着文字长短左右浮动)。 */
    UIFont *measureFont = [UIFont systemFontOfSize:17.0 weight:UIFontWeightRegular];
    CGFloat maxTitleW = 0.0;
    for (NSDictionary *d in DISGThemeList()) {
        CGFloat w = [d[@"title"] sizeWithAttributes:@{NSFontAttributeName: measureFont}].width;
        if (w > maxTitleW) maxTitleW = w;
    }
    for (NSDictionary *d in DISGThemeList()) {
        NSInteger idx = [d[@"index"] integerValue];
        NSString *name = d[@"title"];

        /* 3.2.50: 还原原版设置页效果 —— 主题名后面跟一张该主题的开关缩略图(图一),
           不再是「预览」文字。点一下即应用该主题并实时刷新上方预览。 */
        UIImage *thumb = self.themeThumbs[@(idx)];
        UIAction *a = [UIAction actionWithTitle:name
                                          image:nil
                                     identifier:nil
                                        handler:^(__kindof UIAction *action) {
            DISaoqiangGlobalSwitchPage *ss = weakSelf;
            if (!ss) return;
            ss.themeIndex = idx;
            [ss rewriteTheme];
            [ss reloadPreview];
        }];
        if (thumb) {
            /* 把缩略图拼到主题名"后面"(富文本附件), 右侧对齐: 名字 + 透明占位补到最长名宽度
               + 固定间距 + 缩略图。KVC 设置 attributedTitle 并 @try 保护: iOS 15+ 生效,
               老系统降级为左侧 image。 */
            NSMutableAttributedString *rich = [[NSMutableAttributedString alloc] initWithString:name
                attributes:@{NSFontAttributeName: measureFont}];
            CGFloat nameW = [name sizeWithAttributes:@{NSFontAttributeName: measureFont}].width;
            CGFloat padW = MAX(0.0, maxTitleW - nameW);
            if (padW > 0.5) {
                NSTextAttachment *pad = [NSTextAttachment new];
                pad.image = DISGClearImage();
                pad.bounds = CGRectMake(0, 0, padW, 20);
                [rich appendAttributedString:[NSAttributedString attributedStringWithAttachment:pad]];
            }
            NSTextAttachment *gap = [NSTextAttachment new];
            gap.image = DISGClearImage();
            gap.bounds = CGRectMake(0, 0, 8, 20);
            [rich appendAttributedString:[NSAttributedString attributedStringWithAttachment:gap]];
            NSTextAttachment *attachment = [NSTextAttachment new];
            attachment.image = thumb;
            attachment.bounds = CGRectMake(0, -4, 36, 20);
            [rich appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
            BOOL applied = NO;
            @try {
                [a setValue:rich forKey:@"attributedTitle"];
                applied = YES;
            } @catch (NSException *exception) {
                applied = NO;
            }
            if (!applied) a.image = thumb;
        }
        if (idx == self.themeIndex) a.state = UIMenuElementStateOn;
        [actions addObject:a];
    }
    self.themeButton.menu = [UIMenu menuWithTitle:@"" children:actions];
    self.themeButton.showsMenuAsPrimaryAction = YES;
    [self updateThemeButton];
}

/* 3.2.50/3.2.51: 用原版预览控件(SaoqiangSwitchArtPrefsPreview)离屏渲染开关缩略图。
   与主预览是同一套渲染器, 缩略图外观与原版设置页一致(图一)。
   3.2.51: 全部 13 套一次性并发渲染, 等一个统一延时后批量截图、一次刷新菜单 ——
   不再逐个渲染慢慢一个个冒出来。 */
- (void)generateThemeThumbs {
    if (self.themeThumbs) return;
    self.themeThumbs = [NSMutableDictionary dictionary];
    Class pvCls = NSClassFromString(@"SaoqiangSwitchArtPrefsPreview");
    if (!pvCls) return;

    NSArray<NSDictionary *> *themes = DISGThemeList();
    NSMutableArray<UIView *> *views = [NSMutableArray arrayWithCapacity:themes.count];
    NSMutableArray<NSNumber *> *indices = [NSMutableArray arrayWithCapacity:themes.count];
    NSDictionary *currentPrefs = DISGReadPrefsDict() ?: @{};
    for (NSDictionary *d in themes) {
        NSInteger idx = [d[@"index"] integerValue];
        UIView *pv = [[pvCls alloc] initWithFrame:CGRectMake(-2000, -2000, 120, 60)];
        pv.backgroundColor = [UIColor clearColor];
        [self.view addSubview:pv];

        NSMutableDictionary *dict = [NSMutableDictionary dictionaryWithDictionary:currentPrefs];
        dict[@"builtinTheme"] = @(idx);
        dict[@"animate"] = @NO;
        dict[@"rotate"] = @NO;
        SEL applySel = NSSelectorFromString(@"saoqiang_switchart_applyPreferences:");
        if ([pv respondsToSelector:applySel]) {
            ((void (*)(id, SEL, id))objc_msgSend)(pv, applySel, dict);
        }
        SEL onSel = NSSelectorFromString(@"saoqiang_switchart_setOn:animated:");
        if ([pv respondsToSelector:onSel]) {
            ((void (*)(id, SEL, BOOL, BOOL))objc_msgSend)(pv, onSel, YES, NO);
        }
        [pv layoutIfNeeded];

        [views addObject:pv];
        [indices addObject:@(idx)];
    }

    /* 等原版异步加载素材并渲染到 layer 后, 同一时刻把所有缩略图一起截下来 */
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        DISaoqiangGlobalSwitchPage *ss = weakSelf;
        for (NSUInteger i = 0; i < views.count; i++) {
            UIView *pv = views[i];
            if (ss) {
                UIImage *img = nil;
                UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:pv.bounds];
                img = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                    [pv.layer renderInContext:ctx.CGContext];
                }];
                if (img) ss.themeThumbs[indices[i]] = img;
            }
            [pv removeFromSuperview];
        }
        if (ss) [ss rebuildThemeMenu];
    });
}

- (void)rewriteTheme {
    DISGWritePrefsChanges(@{@"builtinTheme": @(self.themeIndex)});
    [self rebuildThemeMenu];
}

@end
