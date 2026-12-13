/* 3.1.64: source folder adapter for the unmodified RecordEyeX runtime.
 * Audit (arm64): REXSequencePlayer isActive a4c4, replacementImage a4e4,
 * publishFrames a4fc creates UIImage animatedImageWithImages:duration:.
 * configure a65c clamps speed .25..2 (30 FPS base), so supplying an actual
 * UIImage sequence avoids its import manifest and its 60 FPS ceiling.
 * Native layout uses overlay setBounds:/setCenter: (5f14/6000, 82xx/832c).
 * We adjust only image views tagged with our replacement UIImage identity.
 */
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <ImageIO/ImageIO.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <substrate.h>
#include <math.h>

static NSString *const DIRecDomain = @"com.abgg332.driftisland";
static NSString *const DIRecRoot = @"/var/mobile/灵动岛/帧率素材";
static NSString *const DIRecVendor = @"/var/mobile/Library/Preferences/com.wkk.recordeyex.plist";
static BOOL DIRecOn, DIRecHooked;
static double DIRecFPS = 50, DIRecSize, DIRecX, DIRecY;
static NSString *DIRecFolder;
static NSArray<UIImage *> *DIRecFrames;
static UIImage *DIRecImage;
static NSUInteger DIRecGeneration;
BOOL DIRecordingFramesReady364(void) { return DIRecOn && DIRecImage != nil; }
static NSHashTable<UIImageView *> *DIRecViews;
static char DIRecTag, DIRecBaseBounds, DIRecBaseCenter, DIRecPlaybackToken;
static void DIRecPlayback(UIImageView *view) {
    if (objc_getAssociatedObject(view, &DIRecPlaybackToken) == DIRecImage) return;
    [view stopAnimating];
    view.animationImages = nil;
    if (DIRecOn && DIRecFrames.count > 1 && DIRecImage) {
        view.animationImages = DIRecFrames;
        view.animationDuration = DIRecFrames.count / DIRecFPS;
        view.animationRepeatCount = 0;
        [view startAnimating];
    }
    objc_setAssociatedObject(view, &DIRecPlaybackToken, DIRecImage, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static id DIRecPref(NSString *key) {
    return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key,
        (__bridge CFStringRef)DIRecDomain));
}
static double DIRecNumber(NSString *key, double def, double lo, double hi) {
    id v = DIRecPref(key);
    double n = [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : def;
    return isfinite(n) ? fmax(lo, fmin(hi, n)) : def;
}
static void (*DIRecOrigBounds)(UIView *, SEL, CGRect);
static void (*DIRecOrigCenter)(UIView *, SEL, CGPoint);
static void (*DIRecOrigImage)(UIImageView *, SEL, UIImage *);
static BOOL DIRecTagged(id view) { return [objc_getAssociatedObject(view, &DIRecTag) boolValue]; }
static void DIRecSetBounds(UIView *view, SEL cmd, CGRect bounds) {
    if (DIRecTagged(view)) {
        objc_setAssociatedObject(view, &DIRecBaseBounds, [NSValue valueWithCGRect:bounds], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (DIRecOn && DIRecImage) {
            bounds.size.width = fmax(0.5, bounds.size.width + DIRecSize);
            bounds.size.height = fmax(0.5, bounds.size.height + DIRecSize);
        }
    }
    DIRecOrigBounds(view, cmd, bounds);
}
static void DIRecSetCenter(UIView *view, SEL cmd, CGPoint center) {
    if (DIRecTagged(view)) {
        objc_setAssociatedObject(view, &DIRecBaseCenter, [NSValue valueWithCGPoint:center], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (DIRecOn && DIRecImage) { center.x += DIRecX; center.y += DIRecY; }
    }
    DIRecOrigCenter(view, cmd, center);
}
static void DIRecGeometry(UIImageView *view) {
    NSValue *b = objc_getAssociatedObject(view, &DIRecBaseBounds);
    NSValue *c = objc_getAssociatedObject(view, &DIRecBaseCenter);
    if (b) DIRecSetBounds(view, @selector(setBounds:), b.CGRectValue);
    if (c) DIRecSetCenter(view, @selector(setCenter:), c.CGPointValue);
}
static void DIRecSetImage(UIImageView *view, SEL cmd, UIImage *image) {
    BOOL tagged = DIRecTagged(view);
    if (image && image == DIRecImage) {
        if (!tagged) {
            objc_setAssociatedObject(view, &DIRecTag, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &DIRecBaseBounds, [NSValue valueWithCGRect:view.bounds], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(view, &DIRecBaseCenter, [NSValue valueWithCGPoint:view.center], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [DIRecViews addObject:view];
        }
        DIRecGeometry(view);
    } else if (tagged) {
        /* Restore unadjusted native geometry before releasing a reused view. */
        objc_setAssociatedObject(view, &DIRecTag, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        NSValue *b = objc_getAssociatedObject(view, &DIRecBaseBounds);
        NSValue *c = objc_getAssociatedObject(view, &DIRecBaseCenter);
        if (b) DIRecOrigBounds(view, @selector(setBounds:), b.CGRectValue);
        if (c) DIRecOrigCenter(view, @selector(setCenter:), c.CGPointValue);
        [view stopAnimating]; view.animationImages = nil;
        objc_setAssociatedObject(view, &DIRecPlaybackToken, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [DIRecViews removeObject:view];
    }
    BOOL ours = image && image == DIRecImage;
    DIRecOrigImage(view, cmd, ours ? DIRecFrames.firstObject : image);
    if (ours) DIRecPlayback(view);
}

/* Change only the vendor's on-disk preference read result, never its file.
 * This keeps the original sequence/global enable/restore logic in charge while
 * replacing the removed photo/ZIP material selectors with our folder source. */
static id (*DIRecOrigDictionary)(id, SEL, NSString *);
static id DIRecDictionary(id cls, SEL cmd, NSString *path) {
    NSDictionary *original = DIRecOrigDictionary(cls, cmd, path);
    /* libroot_jbrootpath prefixes the exact same preferences file on RootHide.
     * Match the complete canonical suffix, not only the rootful path. */
    if (![path isKindOfClass:NSString.class] || ![path hasSuffix:DIRecVendor]) return original;
    if (!original && ![path isEqualToString:DIRecVendor]) original = DIRecOrigDictionary(cls, cmd, DIRecVendor);
    static BOOL logged = NO;
    if (!logged) { logged = YES; NSLog(@"[录屏帧365] 原显示层偏好已接入 path=%@", path); }
    NSMutableDictionary *d = [original mutableCopy] ?: [NSMutableDictionary dictionary];
    BOOL master = [DIRecPref(@"recordAnimOn") boolValue];
    d[@"enabled"] = @(master);
    d[@"clockwiseEnabled"] = @NO;
    d[@"counterclockwiseEnabled"] = @NO;
    /* Disable in SB AND MediaRemoteUI without deleting original album code/data. */
    for (NSString *key in @[@"albumArtworkEnabled", @"albumArtworkRotationEnabled", @"albumArtworkReplacementEnabled", @"albumArtworkFeatherEnabled"])
        d[key] = @NO;
    d[@"sequenceEnabled"] = @(master);
    d[@"photoEnabled"] = @NO;
    d[@"selectedSequence"] = @"DriftIsland.FPSFolder";
    /* Hidden 3.1.63 geometry values must not silently bias the replacement UI.
     * Native hooks still position both paths, then our tagged-view adjustment
     * applies the new point-size and X/Y controls exactly once. */
    for (NSString *key in @[@"shortcutIndicatorScale", @"controlCenterLeftIndicatorScale", @"controlCenterRightIndicatorScale"])
        d[key] = @1;
    for (NSString *key in @[@"shortcutHorizontalOffset", @"shortcutLeftHorizontalOffset", @"shortcutRightHorizontalOffset", @"controlCenterHorizontalOffset"])
        d[key] = @0;
    return d;
}
static void (*DIRecOrigConfigure)(id, SEL, id, BOOL, double);
static BOOL (*DIRecOrigActive)(id, SEL);
static UIImage *(*DIRecOrigReplacement)(id, SEL);
static void DIRecConfigure(id player, SEL cmd, id identifier, BOOL enabled, double speed) {
    /* This translation unit runs only in SpringBoard; the album process retains
     * its untouched vendor player. No manifest/UUID guesses, no disk imports. */
    (void)player; (void)cmd; (void)identifier; (void)enabled; (void)speed;
}
static BOOL DIRecActive(id player, SEL cmd) { return DIRecOn && DIRecImage != nil; }
static UIImage *DIRecReplacement(id player, SEL cmd) { return DIRecOn ? DIRecImage : nil; }
static void DIRecNotifyVendor(void) {
    [[NSNotificationCenter defaultCenter] postNotificationName:@"com.wkk.recordeyex.sequence-ready" object:nil];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        CFSTR("com.wkk.recordeyex.preferences.changed"), NULL, NULL, YES);
}
extern void DIRecordingLog367(NSString *message);
#include "DIRecordingRight367.inc"
#include "DIRecordingNative367.inc"
static void DIRecPublish(void) {
    if (DIRecFrames.count > 1)
        DIRecImage = [UIImage animatedImageWithImages:DIRecFrames duration:DIRecFrames.count / DIRecFPS];
    else DIRecImage = DIRecFrames.firstObject;
    for (UIImageView *v in DIRecViews.allObjects) {
        if (DIRecOn && DIRecImage) DIRecSetImage(v, @selector(setImage:), DIRecImage);
        else { [v stopAnimating]; v.animationImages = nil; objc_setAssociatedObject(v, &DIRecPlaybackToken, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        DIRecGeometry(v);
    }
    DIRecNotifyVendor();
}
static NSString *DIRecSafeDirectory(id folder) {
    if (![folder isKindOfClass:NSString.class] || ![folder length]) return DIRecRoot;
    /* Picker lists direct children only. Reject traversal and escaping symlinks. */
    if (![folder isEqualToString:[folder lastPathComponent]] || [folder isEqual:@".."] || [folder isEqual:@"."]) return nil;
    NSString *dir = [[DIRecRoot stringByAppendingPathComponent:folder] stringByResolvingSymlinksInPath];
    NSString *root = [DIRecRoot stringByResolvingSymlinksInPath];
    return [dir hasPrefix:[root stringByAppendingString:@"/"]] ? dir : nil;
}
static void DIRecReload(BOOL force) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)DIRecDomain);
    BOOL on = [DIRecPref(@"recordAnimOn") boolValue];
    double fps = DIRecNumber(@"recordFPS", 50, 10, 200);
    double size = DIRecNumber(@"recordScaleAdj", 0, -20, 20);
    double x = DIRecNumber(@"recordOffsetX", 0, -20, 20);
    double y = DIRecNumber(@"recordOffsetY", 0, -20, 20);
    NSString *dir = DIRecSafeDirectory(DIRecPref(@"recordAnimFolder"));
    BOOL sourceChanged = force || ![dir isEqualToString:DIRecFolder] || (on && !DIRecOn);
    BOOL playbackChanged = on != DIRecOn || fps != DIRecFPS;
    BOOL geometryChanged = size != DIRecSize || x != DIRecX || y != DIRecY;
    DIRecOn = on; DIRecFPS = fps; DIRecSize = size; DIRecX = x; DIRecY = y;
    if (!on) {
        ++DIRecGeneration; DIRecFrames = nil; DIRecImage = nil; DIRecFolder = dir;
        if (playbackChanged || force) DIRecPublish();
        return;
    }
    if (!sourceChanged) {
        if (playbackChanged) DIRecPublish();
        else if (geometryChanged) {
            for (UIImageView *v in DIRecViews.allObjects) DIRecGeometry(v);
            DIRecNotifyVendor();
        }
        return;
    }
    DIRecFolder = dir;
    NSUInteger generation = ++DIRecGeneration;
    DIRecFrames = nil; DIRecImage = nil;
    DIRecNotifyVendor(); /* old folder must not remain visible while decoding */
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("com.abgg332.record-frames", DISPATCH_QUEUE_SERIAL); });
    dispatch_async(queue, ^{
        @autoreleasepool {
            NSFileManager *fm = NSFileManager.defaultManager;
            NSArray *names = dir ? [fm contentsOfDirectoryAtPath:dir error:NULL] : @[];
            names = [names sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
                return [a compare:b options:NSNumericSearch | NSCaseInsensitiveSearch];
            }];
            NSMutableArray *frames = [NSMutableArray array];
            NSUInteger bytes = 0;
            for (NSString *name in names) {
                @autoreleasepool {
                    if (![@[@"png", @"jpg", @"jpeg"] containsObject:name.pathExtension.lowercaseString]) continue;
                    NSString *path = [[dir stringByAppendingPathComponent:name] stringByResolvingSymlinksInPath];
                    if (![path hasPrefix:[[dir stringByResolvingSymlinksInPath] stringByAppendingString:@"/"]]) continue;
                    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path], NULL);
                    if (!source) continue;
                    NSDictionary *options = @{(id)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                        (id)kCGImageSourceThumbnailMaxPixelSize:@256, (id)kCGImageSourceCreateThumbnailWithTransform:@YES,
                        (id)kCGImageSourceShouldCacheImmediately:@YES};
                    CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
                    CFRelease(source);
                    if (!cg) continue;
                    bytes += CGImageGetBytesPerRow(cg) * CGImageGetHeight(cg);
                    if (bytes > 64 * 1024 * 1024) {
                        CGImageRelease(cg); [frames removeAllObjects];
                        NSLog(@"[漂流岛录屏] 素材超出64MiB解码预算: %@", dir); break;
                    }
                    [frames addObject:[UIImage imageWithCGImage:cg]];
                    CGImageRelease(cg);
                }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != DIRecGeneration || !DIRecOn) return;
                DIRecFrames = frames;
                NSLog(@"[录屏帧365] directory=%@ frames=%lu FPS=%.0f", dir, (unsigned long)frames.count, DIRecFPS);
                if (!frames.count) NSLog(@"[漂流岛录屏] 无可用PNG/JPG帧: %@", dir);
                DIRecPublish();
            });
        }
    });
}

static void DIRecChanged(CFNotificationCenterRef center, void *observer, CFStringRef name,
                         const void *object, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{ DIRecReload(NO); DIRecRightReload367(NO); DIRecNativeRefresh367(); });
}
static void DIRecInstall(void) {
    if (DIRecHooked) return;
    Class player = NSClassFromString(@"REXSequencePlayer");
    if (!player || !class_getInstanceMethod(player, @selector(configureWithIdentifier:enabled:speed:)) ||
        !class_getInstanceMethod(player, @selector(replacementImage)) ||
        !class_getInstanceMethod(player, @selector(isActive))) return;
    DIRecHooked = YES;
    NSLog(@"[录屏帧365] 原序列取图与UIImageView连续帧播放已安装");
    DIRecViews = [NSHashTable weakObjectsHashTable];
    MSHookMessageEx(player, @selector(configureWithIdentifier:enabled:speed:),
        (IMP)DIRecConfigure, (IMP *)&DIRecOrigConfigure);
    MSHookMessageEx(player, @selector(isActive), (IMP)DIRecActive, (IMP *)&DIRecOrigActive);
    MSHookMessageEx(player, @selector(replacementImage), (IMP)DIRecReplacement, (IMP *)&DIRecOrigReplacement);
    MSHookMessageEx(UIView.class, @selector(setBounds:), (IMP)DIRecSetBounds, (IMP *)&DIRecOrigBounds);
    MSHookMessageEx(UIView.class, @selector(setCenter:), (IMP)DIRecSetCenter, (IMP *)&DIRecOrigCenter);
    MSHookMessageEx(UIImageView.class, @selector(setImage:), (IMP)DIRecSetImage, (IMP *)&DIRecOrigImage);
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, DIRecChanged,
        CFSTR("com.abgg332.driftisland.reload"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    DIRecInstallNative367();
    DIRecRightChanged367 = DIRecNativeRefresh367;
    DIRecReload(YES);
    DIRecRightReload367(YES);
}

#import <mach-o/dyld.h>
/* Injection order is unspecified. dyld callback schedules work after constructors;
 * it never swizzles or loads frameworks while dyld's loader lock is held. */
static void DIRecImageAdded(const struct mach_header *header, intptr_t slide) {
    dispatch_async(dispatch_get_main_queue(), ^{ DIRecInstall(); });
}
__attribute__((constructor)) static void DIRecStart(void) {
    @autoreleasepool {
        NSString *process = [NSProcessInfo processInfo].processName;
        BOOL springboard = [process isEqualToString:@"SpringBoard"];
        if (!springboard && ![process isEqualToString:@"MediaRemoteUI"]) return;
        /* Install synchronously before the next vendor constructor preference read.
         * Notification after all constructors also repairs opposite image order. */
        MSHookMessageEx(object_getClass(NSDictionary.class), @selector(dictionaryWithContentsOfFile:),
            (IMP)DIRecDictionary, (IMP *)&DIRecOrigDictionary);
        dispatch_async(dispatch_get_main_queue(), ^{ DIRecNotifyVendor(); });
        if (!springboard) return;
        _dyld_register_func_for_add_image(DIRecImageAdded);
        dispatch_async(dispatch_get_main_queue(), ^{ DIRecInstall(); });
    }
}
