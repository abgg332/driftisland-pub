/* RecordEyeX 1.1-0 integration: use the original preference controllers and
 * runtime so photo/GIF/PNG sequence import and native hook geometry are preserved.
 * The returned controller owns its original NSBundle resources and navigation.
 */
@interface DIRecordEyeXPage : PSListController @end
@implementation DIRecordEyeXPage
- (id)init {
    NSString *parent = [[NSBundle bundleForClass:[DIRecordEyeXPage class]].bundlePath stringByDeletingLastPathComponent];
    NSArray<NSString *> *paths = @[[parent stringByAppendingPathComponent:@"RecordEyeXPrefs.bundle"],
        @"/var/jb/Library/PreferenceBundles/RecordEyeXPrefs.bundle",
        @"/Library/PreferenceBundles/RecordEyeXPrefs.bundle"];
    NSError *loadError = nil;
    for (NSString *path in paths) {
        NSBundle *bundle = [NSBundle bundleWithPath:path];
        if (!bundle || ![bundle loadAndReturnError:&loadError]) continue;
        Class cls = NSClassFromString(@"RecordEyeXRootListController");
        if (!cls || ![cls isSubclassOfClass:[PSListController class]]) continue;
        PSListController *page = [[cls alloc] init];
        if (!page) continue;
        page.title = @"录屏功能";
        return (id)page; /* Class-cluster style: return the original resource-owning controller. */
    }
    self = [super init];
    if (self) {
        self.title = @"录屏功能";
        NSLog(@"[漂流岛录屏] RecordEyeXPrefs加载失败: %@", loadError);
    }
    return self;
}
- (NSArray *)specifiers {
    if (!_specifiers) {
        PSSpecifier *group = [PSSpecifier emptyGroupSpecifier];
        [group setProperty:@"录屏组件加载失败，请确认已安装完整的漂流岛整合包，然后关闭设置重新打开。" forKey:@"footerText"];
        _specifiers = [@[group] mutableCopy];
    }
    return _specifiers;
}
@end
