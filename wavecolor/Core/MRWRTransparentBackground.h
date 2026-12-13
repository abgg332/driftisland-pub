#pragma once

// Included after MRWRObjectGetter / MRWRIsAncestor in Tweak.m. This pass is
// independent of waveform geometry: removing a container's black background
// must not depend on whether the optional color overlay has found any bars.

@interface MRWRBackgroundViewState : NSObject
@property(nonatomic, strong) UIColor *background;
@property(nonatomic) BOOL opaque;
@end
@implementation MRWRBackgroundViewState
@end

@interface MRWRBackgroundLayerState : NSObject
@property(nonatomic, strong) id background;
@property(nonatomic) BOOL opaque;
@end
@implementation MRWRBackgroundLayerState
@end

@interface MRWRTransparentBackground : NSObject
@property(nonatomic, weak) UIView *wave;
@property(nonatomic, strong) NSMapTable<UIView *, MRWRBackgroundViewState *> *viewStates;
@property(nonatomic, strong) NSMapTable<CALayer *, MRWRBackgroundLayerState *> *layerStates;
- (instancetype)initWithWave:(UIView *)wave;
- (void)apply;
- (void)restore;
@end

@implementation MRWRTransparentBackground
- (instancetype)initWithWave:(UIView *)wave {
    if (!(self = [super init])) return nil;
    _wave = wave;
    _viewStates = [NSMapTable weakToStrongObjectsMapTable];
    _layerStates = [NSMapTable weakToStrongObjectsMapTable];
    return self;
}

- (void)restoreView:(UIView *)view {
    MRWRBackgroundViewState *saved = [self.viewStates objectForKey:view];
    if (!saved) return;
    view.backgroundColor = saved.background;
    view.opaque = saved.opaque;
    [self.viewStates removeObjectForKey:view];
}

- (void)restoreLayer:(CALayer *)layer {
    MRWRBackgroundLayerState *saved = [self.layerStates objectForKey:layer];
    if (!saved) return;
    layer.backgroundColor = (__bridge CGColorRef)saved.background;
    layer.opaque = saved.opaque;
    [self.layerStates removeObjectForKey:layer];
}

- (void)apply {
    UIView *wave = self.wave;
    if (!wave) return;
    NSMutableArray<UIView *> *views = [NSMutableArray arrayWithObject:wave];
    NSMutableArray<CALayer *> *layers = [NSMutableArray array];

    // These are private containers belonging to the waveform, not its parent
    // media card. Do not traverse superviews or clear individual bar colors.
    for (NSString *name in @[@"barsView", @"barsContainerView"]) {
        id object = MRWRObjectGetter(wave, name.UTF8String);
        if ([object isKindOfClass:UIView.class] && ![views containsObject:object]) {
            [views addObject:object];
        }
    }
    for (UIView *view in views) {
        if (![layers containsObject:view.layer]) [layers addObject:view.layer];
    }
    for (NSString *name in @[@"barsLayer", @"contentLayer", @"artworkLayer",
                              @"artworkDimLayer", @"artworkLightenLayer", @"fallbackLayer"]) {
        id object = MRWRObjectGetter(wave, name.UTF8String);
        if ([object isKindOfClass:CALayer.class] && ![layers containsObject:object]) {
            [layers addObject:object];
        }
    }

    // Snapshot every new object BEFORE setting any UIView background. A view
    // setter may also change its backing layer and would otherwise destroy the
    // exact layer value that needs to be restored when the feature is disabled.
    for (UIView *view in views) {
        if ([self.viewStates objectForKey:view]) continue;
        MRWRBackgroundViewState *saved = [MRWRBackgroundViewState new];
        saved.background = view.backgroundColor;
        saved.opaque = view.opaque;
        [self.viewStates setObject:saved forKey:view];
    }
    for (CALayer *layer in layers) {
        if ([self.layerStates objectForKey:layer]) continue;
        MRWRBackgroundLayerState *saved = [MRWRBackgroundLayerState new];
        saved.background = (__bridge id)layer.backgroundColor;
        saved.opaque = layer.opaque;
        [self.layerStates setObject:saved forKey:layer];
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    // Private containers may be replaced during a style or track transition.
    // Release old modifications instead of retaining them until full teardown.
    for (UIView *old in self.viewStates.keyEnumerator.allObjects) {
        if (![views containsObject:old]) [self restoreView:old];
    }
    for (CALayer *old in self.layerStates.keyEnumerator.allObjects) {
        if (![layers containsObject:old]) [self restoreLayer:old];
    }
    for (UIView *view in views) {
        view.backgroundColor = UIColor.clearColor;
        view.opaque = NO;
    }
    for (CALayer *layer in layers) {
        layer.backgroundColor = UIColor.clearColor.CGColor;
        layer.opaque = NO;
    }
    [CATransaction commit];
}

- (void)restore {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    // UIView setters run first; exact backing-layer values are restored last.
    for (UIView *view in self.viewStates.keyEnumerator.allObjects) [self restoreView:view];
    for (CALayer *layer in self.layerStates.keyEnumerator.allObjects) [self restoreLayer:layer];
    [CATransaction commit];
}
@end

static char kMRWRTransparentBackgroundKey;

static void MRWRRestoreTransparentBackground(UIView *wave) {
    if (!wave) return;
    if (!NSThread.isMainThread) {
        __weak UIView *weakWave = wave;
        dispatch_async(dispatch_get_main_queue(), ^{ MRWRRestoreTransparentBackground(weakWave); });
        return;
    }
    MRWRTransparentBackground *state = objc_getAssociatedObject(wave, &kMRWRTransparentBackgroundKey);
    [state restore];
    objc_setAssociatedObject(wave, &kMRWRTransparentBackgroundKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void MRWRApplyTransparentBackground(UIView *wave) {
    if (!wave) return;
    if (!NSThread.isMainThread) {
        __weak UIView *weakWave = wave;
        dispatch_async(dispatch_get_main_queue(), ^{ MRWRApplyTransparentBackground(weakWave); });
        return;
    }
    // Requested permanent default: no background switch or color-enable gate.
    MRWRTransparentBackground *state = objc_getAssociatedObject(wave, &kMRWRTransparentBackgroundKey);
    if (!state) {
        state = [[MRWRTransparentBackground alloc] initWithWave:wave];
        objc_setAssociatedObject(wave, &kMRWRTransparentBackgroundKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [state apply];
}
