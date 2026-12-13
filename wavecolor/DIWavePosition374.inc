/* Position-only adapter. No spectrum generation, native property replacement,
 * clipping changes, polling timer or modifications outside the Activity wave. */
extern void DIWavePositionLog374(NSString *message);
@interface DIWavePositionState374 : NSObject
@property(nonatomic,weak) UIView *host;
@property(nonatomic) NSInteger form;
@property(nonatomic) CGPoint applied;
@property(nonatomic,copy) NSString *diagnostic;
@end
@implementation DIWavePositionState374 @end
static char diWavePositionKey374;
static NSString *const diWavePositionAnimation374=@"DriftIsland.WavePosition374";
static UIView *diWavePositionHost374(UIView *wave) {
    if (!wave.window) return nil;
    NSString *wn=NSStringFromClass(wave.window.class);
    if ([wn containsString:@"ControlCenter"] || [wn containsString:@"CoverSheet"] ||
        [wn containsString:@"LockScreen"]) return nil;
    Class target=NSClassFromString(@"MRUActivityNowPlayingView");
    UIView *host=nil;
    for (UIView *p=wave; p; p=p.superview) {
        NSString *n=NSStringFromClass(p.class);
        if ([n containsString:@"ControlCenter"] || [n containsString:@"CoverSheet"] ||
            [n containsString:@"LockScreen"]) return nil;
        if (target && [p isKindOfClass:target]) host=p;
    }
    for (UIResponder *p=wave; p; p=p.nextResponder) {
        NSString *n=NSStringFromClass(p.class);
        if ([n containsString:@"ControlCenter"] || [n containsString:@"CoverSheet"]) return nil;
    }
    return host;
}
static void diWavePositionApply374(UIView *wave) {
    if (!wave || !NSThread.isMainThread) return;
    DIWavePositionState374 *state=objc_getAssociatedObject(wave,&diWavePositionKey374);
    if (!state) {
        state=[DIWavePositionState374 new];state.form=-2;
        objc_setAssociatedObject(wave,&diWavePositionKey374,state,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *host=diWavePositionHost374(wave);
    if (host!=state.host) { state.form=-2;state.host=host; }
    if (host) {
        CGSize z=host.bounds.size;
        // Use THIS actual Activity host, never the waveform's 22pt size or an
        // unrelated/expired cross-process island.plist broadcast.
        if (isfinite(z.width) && isfinite(z.height)) {
            if (z.width>0 && z.width<240 && z.height>0 && z.height<70) state.form=1;
            else if (z.width>=240 && z.height>=70) state.form=0;
            // Transition retains only the same host's last confirmed form.
        }
    } else state.form=-2;
    CGFloat x=0,y=0;
    if (host && (state.form==0 || state.form==1)) {
        NSString *xkey=state.form==1?@"compactWaveOffsetX":@"expandedWaveOffsetX";
        NSString *ykey=state.form==1?@"compactWaveOffsetY":@"expandedWaveOffsetY";
        double dx=[gPreferences[xkey] doubleValue],dy=[gPreferences[ykey] doubleValue];
        x=isfinite(dx)?MAX(-30,MIN(30,dx)):0;
        y=isfinite(dy)?MAX(-30,MIN(30,dy)):0;
    }
    CGPoint offset=CGPointMake(x,y);
    CAAnimation *current=[wave.layer animationForKey:diWavePositionAnimation374];
    if (!host || (x==0 && y==0)) {
        if (current) [wave.layer removeAnimationForKey:diWavePositionAnimation374];
    } else if (!current || !CGPointEqualToPoint(state.applied,offset)) {
        CABasicAnimation *animation=[CABasicAnimation animationWithKeyPath:@"position"];
        animation.fromValue=[NSValue valueWithCGPoint:offset];animation.toValue=animation.fromValue;
        animation.additive=YES;animation.cumulative=NO;
        animation.duration=1;animation.repeatCount=HUGE_VALF;animation.removedOnCompletion=NO;
        [wave.layer addAnimation:animation forKey:diWavePositionAnimation374];
    }
    state.applied=offset;
    NSString *diagnostic=[NSString stringWithFormat:@"wave=%p/%@ host=%p/%@ bounds=%@ form=%ld offset=%@ installed=%d",wave,NSStringFromClass(wave.class),host,NSStringFromClass(host.class),NSStringFromCGRect(host.bounds),(long)state.form,NSStringFromCGPoint(offset),[wave.layer animationForKey:diWavePositionAnimation374]!=nil];
    if (![state.diagnostic isEqualToString:diagnostic]) {
        state.diagnostic=diagnostic;
        static NSUInteger budget=120;
        if (budget) { --budget;DIWavePositionLog374(diagnostic); }
    }
}
