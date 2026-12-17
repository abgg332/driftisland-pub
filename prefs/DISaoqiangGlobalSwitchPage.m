#import "DISaoqiangGlobalSwitchPage.h"
#import "DIGlobalStyles.h"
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
        list = @[
            @{@"title": @"鸦群与白鸽", @"index": @0},
            @{@"title": @"彩虹云",     @"index": @2},
            @{@"title": @"写轮眼·蓝",  @"index": @10},
            @{@"title": @"写轮眼·绿",  @"index": @13},
            @{@"title": @"果冻",       @"index": @14},
            @{@"title": @"昼夜",       @"index": @15},
            @{@"title": @"黑胶唱片",   @"index": @(kDIGSThemeVinyl)},
            @{@"title": @"离子漩涡",   @"index": @(kDIGSThemeIon)},
            @{@"title": @"双环轨道",   @"index": @(kDIGSThemeOrbit)},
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

@interface DISaoqiangGlobalSwitchPage ()
@property (nonatomic, strong) UIView *previewView;
@property (nonatomic, strong) DIGSStylePreview *customPreview;
@property (nonatomic, strong) UISwitch *enabledSwitch;
@property (nonatomic, strong) UIButton *stateButton;
@property (nonatomic, strong) UIButton *themeButton;
@property (nonatomic, strong) UILabel *previewNote;
@property (nonatomic, strong) UILabel *themeNote;
@property (nonatomic, assign) NSInteger themeIndex;
@property (nonatomic, assign) BOOL previewOn;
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
}

- (void)setOriginalPreviewPlaying:(BOOL)playing {
    SEL playSel = NSSelectorFromString(@"saoqiang_switchart_setPlaying:");
    if (self.previewView && [self.previewView respondsToSelector:playSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(self.previewView, playSel, playing);
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.navigationController.navigationBar.tintColor = DISGColor(0x5B6CF0);
    /* 3.2.43: 原版页面在 viewWillAppear 里 setPlaying:YES 才会跑实时动态, 之前漏了导致预览静止 */
    [self reloadPreview];
    if (!DIGSIsCustomTheme(self.themeIndex)) [self setOriginalPreviewPlaying:YES];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!DIGSIsCustomTheme(self.themeIndex)) [self setOriginalPreviewPlaying:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self setOriginalPreviewPlaying:NO];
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

    /* 3.2.44: 原版预览与三套自绘款式预览叠在同一个 144pt 容器里，按当前主题切换显示 */
    UIView *pvHost = [UIView new];
    pvHost.translatesAutoresizingMaskIntoConstraints = NO;
    [pvHost.heightAnchor constraintEqualToConstant:144.0].active = YES;
    self.previewView.translatesAutoresizingMaskIntoConstraints = NO;
    [pvHost addSubview:self.previewView];
    [NSLayoutConstraint activateConstraints:@[
        [self.previewView.leadingAnchor constraintEqualToAnchor:pvHost.leadingAnchor],
        [self.previewView.trailingAnchor constraintEqualToAnchor:pvHost.trailingAnchor],
        [self.previewView.topAnchor constraintEqualToAnchor:pvHost.topAnchor],
        [self.previewView.bottomAnchor constraintEqualToAnchor:pvHost.bottomAnchor],
    ]];
    self.customPreview = [[DIGSStylePreview alloc] initWithFrame:CGRectMake(0.0, 0.0, 290.0, 144.0)
                                                                  theme:self.themeIndex];
    self.customPreview.translatesAutoresizingMaskIntoConstraints = NO;
    self.customPreview.hidden = YES;
    [self.customPreview addTarget:self action:@selector(previewChanged) forControlEvents:UIControlEventValueChanged];
    [pvHost addSubview:self.customPreview];
    [NSLayoutConstraint activateConstraints:@[
        [self.customPreview.leadingAnchor constraintEqualToAnchor:pvHost.leadingAnchor],
        [self.customPreview.trailingAnchor constraintEqualToAnchor:pvHost.trailingAnchor],
        [self.customPreview.topAnchor constraintEqualToAnchor:pvHost.topAnchor],
        [self.customPreview.bottomAnchor constraintEqualToAnchor:pvHost.bottomAnchor],
    ]];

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

    UIStackView *card = [self cardWithViews:@[header, disclaimer, pvHost, gesture, self.previewNote]];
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
    if (DIGSIsCustomTheme(self.themeIndex)) {
        [self.customPreview setOn:on animated:animated];
    } else if (self.previewView) {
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
    if (DIGSIsCustomTheme(self.themeIndex)) {
        self.previewOn = self.customPreview.isOn;
        [self updateStateButton];
        return;
    }
    if (!self.previewView) return;
    SEL getter = NSSelectorFromString(@"saoqiang_switchart_on");
    if ([self.previewView respondsToSelector:getter]) {
        self.previewOn = ((BOOL (*)(id, SEL))objc_msgSend)(self.previewView, getter);
    }
    [self updateStateButton];
}

- (void)reloadPreview {
    BOOL custom = DIGSIsCustomTheme(self.themeIndex);
    if (custom && self.customPreview) {
        [self setOriginalPreviewPlaying:NO];
        self.previewView.hidden = YES;
        self.customPreview.hidden = NO;
        [self.customPreview setTheme:self.themeIndex];
        [self.customPreview setOn:self.previewOn animated:NO];
        [self.customPreview setNeedsLayout];
        [self.customPreview layoutIfNeeded];
        [self updateThemeButton];
        return;
    }
    if (self.customPreview) self.customPreview.hidden = YES;
    if (self.previewView) self.previewView.hidden = NO;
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
    if (self.isViewLoaded && self.view.window) [self setOriginalPreviewPlaying:YES];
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
    for (NSDictionary *d in DISGThemeList()) {
        NSInteger idx = [d[@"index"] integerValue];
        NSString *name = d[@"title"];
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
        if (idx == self.themeIndex) a.state = UIMenuElementStateOn;
        [actions addObject:a];
    }
    self.themeButton.menu = [UIMenu menuWithTitle:@"" children:actions];
    self.themeButton.showsMenuAsPrimaryAction = YES;
    [self updateThemeButton];
}

- (void)rewriteTheme {
    DISGWritePrefsChanges(@{@"builtinTheme": @(self.themeIndex)});
    [self rebuildThemeMenu];
}

@end
