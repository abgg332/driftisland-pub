#import "DISaoqiangGlobalSwitchPage.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>

/* 3.2.42 —— 全局开关页（以 3.2.32.1 原版骚强设置页为基础改浅色版）:
   保留原来的三块内容：实时预览卡片 / 启用插件 / 内置主题；
   删除顶部「星瞳 · 一触开合，星河始终流动…」文案区与「换上你的宇宙」自定义素材区；
   所有颜色改为浅色，导航标题改为「全局开关」。
   3.5.3: 界面、浅色背景、语言、卡片布局全部保持原样, 仅接入 0.5.26 合并版的新
   开关款式素材; 主题名/索引运行时取自原版控制器 themeNames, 缩略图改为小批次串行渲染。 */

static NSString *const kDISGPrefsDomain = @"com.saoqiang.switchart";
static NSString *const kDISGPrefsChanged = @"com.saoqiang.switchart.preferences-changed";

static void DISGEnsurePrefsBundleLoaded(void);

/* 3.5.3: 主题名与索引的唯一权威来源是 0.5.26 原版设置页控制器自身的
   saoqiang_switchart_themeNames —— 它返回的数组下标即引擎 builtinTheme 索引。
   绝不按二进制字符串表顺序猜测, 避免出现名字与缩略图/实际效果错乱。 */
static NSArray<NSString *> *DISGAuthorThemeNames(void) {
    DISGEnsurePrefsBundleLoaded();
    Class cls = NSClassFromString(@"SaoqiangSwitchArtRootListController");
    if (!cls) return nil;
    SEL sel = NSSelectorFromString(@"saoqiang_switchart_themeNames");
    NSArray<NSString *> *names = nil;
    @try {
        id inst = [[cls alloc] init];
        if ([inst respondsToSelector:sel]) {
            id r = ((id (*)(id, SEL))objc_msgSend)(inst, sel);
            if ([r isKindOfClass:[NSArray class]] && [r count]) names = r;
        }
    } @catch (NSException *e) { names = nil; }
    if (!names && [cls respondsToSelector:sel]) {
        @try {
            id r = ((id (*)(id, SEL))objc_msgSend)(cls, sel);
            if ([r isKindOfClass:[NSArray class]] && [r count]) names = r;
        } @catch (NSException *e) { names = nil; }
    }
    return names;
}

static NSArray<NSDictionary *> *DISGThemeList(void) {
    static NSArray<NSDictionary *> *list = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSArray<NSString *> *names = DISGAuthorThemeNames();
        if (!names.count) {
            /* 原版控制器未就绪时的兜底: 与 3.5.0 浅色页相同的 13 套索引契约 */
            names = @[
                @"鸦群与白鸽", @"", @"彩虹云", @"", @"", @"萤火花园",
                @"荧光珊瑚", @"樱花", @"星云", @"写轮眼·紫", @"写轮眼·蓝",
                @"写轮眼·红", @"写轮眼·粉", @"写轮眼·绿", @"果冻", @"昼夜"
            ];
        }
        NSMutableArray<NSDictionary *> *arr = [NSMutableArray arrayWithCapacity:names.count];
        for (NSUInteger i = 0; i < names.count; i++) {
            NSString *t = [names[i] isKindOfClass:[NSString class]] ? names[i] : @"";
            if (t.length == 0) continue;
            [arr addObject:@{@"title": t, @"index": @(i)}];
        }
        list = [arr copy];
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

static NSInteger DISGDefaultThemeIndex(void) {
    for (NSDictionary *d in DISGThemeList()) {
        if ([d[@"title"] isEqualToString:@"昼夜"]) return [d[@"index"] integerValue];
    }
    return 0;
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

/* 3.2.52: 主题选择菜单改为自绘弹出卡片 —— 系统 UIMenu 的卡片比内容宽,
   缩略图只能排在名字后面、右边总留一大块空白; 自绘列表才能把缩略图统一贴到最右边。 */
@interface DISGThemeCell : UITableViewCell
@property (nonatomic, strong) UIImageView *checkView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UIImageView *thumbView;
@end

@implementation DISGThemeCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.backgroundColor = [UIColor whiteColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleDefault;

        _checkView = [UIImageView new];
        _checkView.translatesAutoresizingMaskIntoConstraints = NO;
        _checkView.contentMode = UIViewContentModeScaleAspectFit;
        _checkView.image = [UIImage systemImageNamed:@"checkmark"
                                withConfiguration:[UIImageSymbolConfiguration
                                    configurationWithPointSize:13.0 weight:UIImageSymbolWeightSemibold]];
        _checkView.tintColor = [UIColor colorWithRed:0.11 green:0.11 blue:0.12 alpha:1.0];

        _nameLabel = [UILabel new];
        _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _nameLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightRegular];
        _nameLabel.textColor = [UIColor colorWithRed:0.11 green:0.11 blue:0.12 alpha:1.0];
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingTail;

        _thumbView = [UIImageView new];
        _thumbView.translatesAutoresizingMaskIntoConstraints = NO;
        _thumbView.contentMode = UIViewContentModeScaleAspectFit;

        [self.contentView addSubview:_checkView];
        [self.contentView addSubview:_nameLabel];
        [self.contentView addSubview:_thumbView];
        [NSLayoutConstraint activateConstraints:@[
            [_checkView.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor constant:12.0],
            [_checkView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_checkView.widthAnchor constraintEqualToConstant:18.0],
            [_checkView.heightAnchor constraintEqualToConstant:18.0],
            [_nameLabel.leadingAnchor constraintEqualToAnchor:_checkView.trailingAnchor constant:4.0],
            [_nameLabel.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_thumbView.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor constant:-16.0],
            [_thumbView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_thumbView.widthAnchor constraintEqualToConstant:36.0],
            [_thumbView.heightAnchor constraintEqualToConstant:18.0],
            [_nameLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_thumbView.leadingAnchor constant:-10.0]
        ]];
    }
    return self;
}
- (void)configureTitle:(NSString *)title thumb:(UIImage *)thumb selected:(BOOL)selected {
    self.nameLabel.text = title;
    self.thumbView.image = thumb;
    self.checkView.hidden = !selected;
}
@end

@interface DISGThemePickerController : UIViewController <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, copy) NSArray<NSDictionary *> *themes;
@property (nonatomic, assign) NSInteger selectedIndex;
@property (nonatomic, copy) void (^onSelect)(NSInteger idx);
@property (nonatomic, copy) NSDictionary *(^thumbProvider)(void);
@property (nonatomic, strong) UIView *shadowView;
@property (nonatomic, strong) UIView *cardView;
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, assign) CGFloat maxTitleW;
@end

@implementation DISGThemePickerController
- (instancetype)initWithThemes:(NSArray<NSDictionary *> *)themes selectedIndex:(NSInteger)selected {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _themes = [themes copy];
        _selectedIndex = selected;
        self.modalPresentationStyle = UIModalPresentationOverFullScreen;
        self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];

    UIView *dim = [UIView new];
    dim.translatesAutoresizingMaskIntoConstraints = NO;
    dim.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.16];
    [self.view addSubview:dim];
    [NSLayoutConstraint activateConstraints:@[
        [dim.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [dim.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [dim.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [dim.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];
    [dim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismissSelf)]];

    UIFont *measureFont = [UIFont systemFontOfSize:17.0 weight:UIFontWeightRegular];
    CGFloat maxW = 0.0;
    for (NSDictionary *d in self.themes) {
        CGFloat w = [d[@"title"] sizeWithAttributes:@{NSFontAttributeName: measureFont}].width;
        if (w > maxW) maxW = w;
    }
    self.maxTitleW = maxW;

    UIView *shadow = [UIView new];
    shadow.backgroundColor = [UIColor clearColor];
    shadow.layer.shadowColor = [UIColor blackColor].CGColor;
    shadow.layer.shadowOpacity = 0.18;
    shadow.layer.shadowRadius = 22.0;
    shadow.layer.shadowOffset = CGSizeMake(0.0, 8.0);
    [self.view addSubview:shadow];
    self.shadowView = shadow;

    UIView *card = [UIView new];
    card.backgroundColor = [UIColor whiteColor];
    card.layer.cornerRadius = 14.0;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.clipsToBounds = YES;
    [shadow addSubview:card];
    self.cardView = card;

    UITableView *table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    table.dataSource = self;
    table.delegate = self;
    table.backgroundColor = [UIColor whiteColor];
    table.separatorColor = [UIColor colorWithWhite:0.0 alpha:0.10];
    table.separatorInset = UIEdgeInsetsMake(0.0, 16.0, 0.0, 0.0);
    table.rowHeight = 46.0;
    table.estimatedRowHeight = 46.0;
    table.scrollEnabled = YES;
    table.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    table.alwaysBounceVertical = NO;
    table.tableFooterView = [UIView new];
    table.indicatorStyle = UIScrollViewIndicatorStyleDefault;
    [table registerClass:DISGThemeCell.class forCellReuseIdentifier:@"ThemeCell"];
    [card addSubview:table];
    self.tableView = table;
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize size = self.view.bounds.size;
    CGFloat rowsH = (CGFloat)self.themes.count * 46.0;
    CGFloat cardW = MIN(MAX(214.0, 104.0 + self.maxTitleW), size.width - 56.0);
    CGFloat cardH = MIN(rowsH, size.height - 170.0);
    CGFloat x = (size.width - cardW) / 2.0;
    CGFloat y = MAX(70.0, (size.height - cardH) / 2.0 - 24.0);
    self.shadowView.frame = CGRectMake(x, y, cardW, cardH);
    self.cardView.frame = self.shadowView.bounds;
    self.tableView.frame = self.cardView.bounds;
    self.shadowView.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:self.shadowView.bounds
                                                                  cornerRadius:14.0].CGPath;
}
- (void)dismissSelf {
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)reloadData {
    [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView; (void)section;
    return (NSInteger)self.themes.count;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    DISGThemeCell *cell = [tableView dequeueReusableCellWithIdentifier:@"ThemeCell" forIndexPath:indexPath];
    NSDictionary *d = self.themes[(NSUInteger)indexPath.row];
    NSInteger idx = [d[@"index"] integerValue];
    NSDictionary<NSNumber *, UIImage *> *thumbs = self.thumbProvider ? self.thumbProvider() : nil;
    UIImage *thumb = [thumbs[@(idx)] isKindOfClass:UIImage.class] ? thumbs[@(idx)] : nil;
    [cell configureTitle:d[@"title"] thumb:thumb selected:(idx == self.selectedIndex)];
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *d = self.themes[(NSUInteger)indexPath.row];
    NSInteger idx = [d[@"index"] integerValue];
    void (^cb)(NSInteger) = self.onSelect;
    if (cb) cb(idx);
    [self dismissSelf];
}
@end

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
    NSInteger defTheme = DISGDefaultThemeIndex();
    NSInteger theme = [prefs[@"builtinTheme"] respondsToSelector:@selector(integerValue)]
                        ? [prefs[@"builtinTheme"] integerValue] : defTheme;
    if (!DISGThemeIndexValid(theme)) theme = defTheme;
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
    /* 3.2.56: 默认关闭 —— 未写入过 enabled 键时按关显示(原为 YES, 每次装包/注销后回开) */
    BOOL on = [enabled respondsToSelector:@selector(boolValue)] ? [enabled boolValue] : NO;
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
    /* 3.2.52: 不再用系统 UIMenu(其卡片比内容宽, 缩略图右侧永远留白), 改为自绘弹出列表 */
    button.showsMenuAsPrimaryAction = NO;
    [button addTarget:self action:@selector(showThemeMenu) forControlEvents:UIControlEventTouchUpInside];
    button.accessibilityLabel = @"内置主题";
    self.themeButton = button;

    self.themeNote = [self label:@"切换后立即应用到系统开关。" size:12 weight:UIFontWeightRegular color:muted];

    [self updateThemeButton];

    UIStackView *card = [self cardWithViews:@[title, button, self.themeNote]];
    return card;
}

- (void)showThemeMenu {
    DISGThemePickerController *picker = [[DISGThemePickerController alloc] initWithThemes:DISGThemeList()
                                                                           selectedIndex:self.themeIndex];
    __weak typeof(self) weakSelf = self;
    picker.thumbProvider = ^NSDictionary *{
        DISaoqiangGlobalSwitchPage *ss = weakSelf;
        return ss ? (ss.themeThumbs ?: @{}) : @{};
    };
    picker.onSelect = ^(NSInteger idx) {
        DISaoqiangGlobalSwitchPage *ss = weakSelf;
        if (!ss) return;
        ss.themeIndex = idx;
        [ss rewriteTheme];
        [ss reloadPreview];
    };
    [self presentViewController:picker animated:YES completion:nil];
}

/* 3.2.50/3.2.51: 用原版预览控件(SaoqiangSwitchArtPrefsPreview)离屏渲染开关缩略图。
   3.5.3: 0.5.26 预览类内部有共享素材缓存, 一次性并发渲染 30 套会互相串图(多个名字
   显示同一张缩略图)。改为小批次串行渲染: 每批 4 套, 渲染稳定后截图并移除, 再跑下批。 */
- (void)generateThemeThumbs {
    if (self.themeThumbs) return;
    self.themeThumbs = [NSMutableDictionary dictionary];
    Class pvCls = NSClassFromString(@"SaoqiangSwitchArtPrefsPreview");
    if (!pvCls) return;

    NSArray<NSDictionary *> *themes = DISGThemeList();
    NSDictionary *currentPrefs = DISGReadPrefsDict() ?: @{};
    NSMutableArray<NSNumber *> *queue = [NSMutableArray arrayWithCapacity:themes.count];
    for (NSDictionary *d in themes) [queue addObject:d[@"index"]];

    __weak typeof(self) weakSelf = self;
    __weak dispatch_block_t weakStep = nil;
    dispatch_block_t step = ^{
        DISaoqiangGlobalSwitchPage *ss = weakSelf;
        if (!ss) return;
        NSMutableArray<UIView *> *batch = [NSMutableArray array];
        NSMutableArray<NSNumber *> *batchIdx = [NSMutableArray array];
        for (int k = 0; k < 4 && queue.count; k++) {
            NSNumber *idxObj = queue.firstObject;
            [queue removeObjectAtIndex:0];
            NSInteger idx = idxObj.integerValue;
            UIView *pv = [[pvCls alloc] initWithFrame:CGRectMake(-2000, -2000, 120, 60)];
            pv.backgroundColor = [UIColor clearColor];
            [ss.view addSubview:pv];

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
            [batch addObject:pv];
            [batchIdx addObject:idxObj];
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            DISaoqiangGlobalSwitchPage *ss2 = weakSelf;
            for (NSUInteger i = 0; i < batch.count; i++) {
                UIView *pv = batch[i];
                if (ss2) {
                    UIImage *img = nil;
                    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:pv.bounds];
                    img = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
                        [pv.layer renderInContext:ctx.CGContext];
                    }];
                    if (img) ss2.themeThumbs[batchIdx[i]] = img;
                }
                [pv removeFromSuperview];
            }
            if (ss2) {
                [ss2 updateThemeButton];
                if ([ss2.presentedViewController isKindOfClass:[DISGThemePickerController class]]) {
                    [(DISGThemePickerController *)ss2.presentedViewController reloadData];
                }
                if (queue.count) weakStep();
            }
        });
    };
    weakStep = step;
    step();
}

- (void)rewriteTheme {
    DISGWritePrefsChanges(@{@"builtinTheme": @(self.themeIndex)});
    [self updateThemeButton];
}

@end
