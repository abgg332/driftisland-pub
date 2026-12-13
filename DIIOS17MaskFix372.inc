/* 3.1.72: Native artwork ownership only. No generated artwork, canvas,
   geometry, waveform, global CALayer hooks, or changes to the iOS16 path.
   Include immediately BEFORE DILockScreenMask343.inc. */
static id diLockObject349(id object, NSString *name);
static NSString *diMaskLeaf372(id object) {
    return [NSStringFromClass([object class]) componentsSeparatedByString:@"."].lastObject ?: @"";
}
static id diMaskSceneSpec372(UIScene *scene) {
    id fbs=diLockObject349(scene,@"_FBSScene");
    id spec=diLockObject349(fbs,@"specification");
    return spec ?: diLockObject349(diLockObject349(fbs,@"definition"),@"specification");
}
static BOOL diMaskActivityScene372(UIScene *scene) {
    NSString *spec=diMaskLeaf372(diMaskSceneSpec372(scene));
    NSString *name=diMaskLeaf372(scene);
    return [spec containsString:@"ActivitySystemAperture"]
        || [spec containsString:@"ActivityListItem"]
        || [name isEqualToString:@"ActivityScene"];
}
static BOOL diMaskBackgroundScene372(UIScene *scene) {
    if (!scene || diMaskActivityScene372(scene)) return NO;
    NSString *spec=diMaskLeaf372(diMaskSceneSpec372(scene));
    NSString *name=diMaskLeaf372(scene);
    return [spec hasSuffix:@"BackgroundContentSceneSpecification"]
        || [name isEqualToString:@"MRUIBackgroundContentScene"]
        || [name isEqualToString:@"BackgroundContentScene"]
        || [name isEqualToString:@"CoverSheetBackgroundScene"];
}
static BOOL diMaskActivityArtwork372(UIView *view) {
    for (UIView *v=view; v; v=v.superview) {
        Class activity=NSClassFromString(@"MRUActivityArtworkView");
        Class flipping=NSClassFromString(@"MRUFlippingArtworkView");
        if ((activity && [v isKindOfClass:activity]) || (flipping && [v isKindOfClass:flipping])) return YES;
        NSString *n=diMaskLeaf372(v);
        if ([n containsString:@"Aperture"] || [n hasPrefix:@"MRUActivity"]) return YES;
    }
    for (UIViewController *vc=diActivityAncestorVC(view); vc; vc=vc.parentViewController)
        if ([diMaskLeaf372(vc) isEqualToString:@"MRUActivityNowPlayingViewController"]) return YES;
    return diMaskActivityScene372(view.window.windowScene);
}
static BOOL diMaskNativeBackground372(UIView *view) {
    if (!view.window || diMaskActivityArtwork372(view)) return NO;
    BOOL native=NO;
    for (UIView *v=view; v; v=v.superview)
        if ([diMaskLeaf372(v) isEqualToString:@"CoverSheetBackgroundView"]) native=YES;
    for (UIViewController *vc=diActivityAncestorVC(view); vc; vc=vc.parentViewController)
        if ([diMaskLeaf372(vc) isEqualToString:@"CoverSheetBackgroundViewController"]) native=YES;
    return native;
}
static BOOL diMaskNativeCover372(UIView *view) {
    if (diMaskActivityArtwork372(view)) return NO;
    for (UIView *v=view; v; v=v.superview) {
        NSString *n=diMaskLeaf372(v);
        if ([n isEqualToString:@"MRUCoverSheetView"] || [n isEqualToString:@"CoverSheetView"]) return YES;
    }
    for (UIViewController *vc=diActivityAncestorVC(view); vc; vc=vc.parentViewController) {
        NSString *n=diMaskLeaf372(vc);
        if ([n isEqualToString:@"MRUCoverSheetViewController"] || [n isEqualToString:@"CoverSheetViewController"]) return YES;
    }
    return NO;
}
static BOOL diMaskBackgroundImage372(UIImageView *image) {
    if (diMaskActivityArtwork372(image)) return NO;
    if (!diMaskBackgroundScene372(image.window.windowScene) && !diMaskNativeBackground372(image)) return NO;
    if (diMaskNativeBackground372(image)) return YES;
    /* Background scenes may also contain effect snapshots. Require the native
       artwork owner, not merely a square bitmap, on iOS17. */
    Class artwork=NSClassFromString(@"MRUArtworkView");
    for (UIView *v=image.superview; v; v=v.superview)
        if (artwork && [v isKindOfClass:artwork]) return YES;
    return NO;
}
static void diMaskActivityHide372(UIView *artwork, DIActivityMaskState *state) {
    if (!diIsIOS17Up() || !state.glass || state.glass.superview!=artwork) return;
    /* Existing hideSystem records each view once for restoration. Native layout
       can unhide that SAME view; recording it once must not mean hiding once. */
    NSUInteger rehidden=0;
    for (UIView *v in state.hiddenViews) {
        if (v.superview==artwork && v!=state.glass && !v.hidden) { v.hidden=YES; rehidden++; }
    }
    /* Native artworkLayer can be replaced during a flip/track change. Discover
       it each apply, but only hide the typed accessor's actual child layer. */
    id found=diLockObject349(artwork,@"artworkLayer");
    CALayer *layer=[found isKindOfClass:CALayer.class] ? found : nil;
    BOOL owned=layer && layer!=artwork.layer && layer!=state.glass.layer;
    CALayer *ancestor=layer.superlayer;
    while (ancestor && ancestor!=artwork.layer) ancestor=ancestor.superlayer;
    owned=owned && ancestor==artwork.layer;
    if (owned && layer!=state.systemLayer) {
        if (state.systemLayer) state.systemLayer.hidden=state.systemLayerHidden;
        state.systemLayer=layer; state.systemLayerHidden=layer.hidden;
    }
    if (owned && !layer.hidden) { layer.hidden=YES; rehidden++; }
    if (rehidden) {
        static CFTimeInterval last=0; CFTimeInterval now=CACurrentMediaTime();
        if (now-last>3) { last=now; diMruFileLog([NSString stringWithFormat:
            @"[遮罩归属372] artwork=%p class=%@ glass=%p nativeLayer=%p rehidden=%lu",
            artwork,NSStringFromClass(artwork.class),state.glass,owned?layer:nil,(unsigned long)rehidden]); }
    }
}
