#pragma once
#import "MRWRSceneMath.h"
#import <ImageIO/ImageIO.h>
#import <dlfcn.h>

// Only known, bundled PNGs. Decode backgrounds and particle textures on
// one worker. No movie, audio session, display link or per-frame CPU redraw.
static NSCache<NSString *,id> *MRWRSceneCache(void) {
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        cache=[NSCache new];
        /* 3.2.54: 压缩内存 —— 背景图只留当前/上一张, 总上限 1.6MB */
        cache.totalCostLimit=1600*1024;
        cache.countLimit=2;
    });
    return cache;
}
/* 3.2.54: 内嵌素材路径 —— 按 dylib 实际安装位置解析, rootless/roothide 通用
   <root>/Library/MobileSubstrate/DynamicLibraries/DriftIsland.dylib → <root>/Library/Application Support/DriftIslandParticles/NightScenes */
static NSString *MRWRSceneDir(void) {
    static NSString *dir;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        Dl_info info;
        if (dladdr((void *)&MRWRSceneDir,&info) && info.dli_fname) {
            NSString *p=[NSString stringWithUTF8String:info.dli_fname];
            for (int i=0;i<4;i++) p=[p stringByDeletingLastPathComponent];
            if (p.length) dir=[p stringByAppendingPathComponent:@"Library/Application Support/DriftIslandParticles/NightScenes"];
        }
    });
    return dir;
}
static void MRWRSceneCacheClear(void) {
    /* 3.2.54: 停用粒子款式时立刻释放已解码背景图, 不常驻内存 */
    [MRWRSceneCache() removeAllObjects];
}
static id MRWRSceneRead(NSString *name) {
    id old=[MRWRSceneCache() objectForKey:name];
    if (old) return old;
    NSURL *file=nil;
    NSString *dir=MRWRSceneDir();
    if (dir.length) file=[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:name]];
    if (!file || ![[NSFileManager defaultManager] fileExistsAtPath:file.path])
        file=[NSBundle.mainBundle URLForResource:name.stringByDeletingPathExtension
            withExtension:name.pathExtension subdirectory:@"NightScenes"];
    if (!file) return nil;
    CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)file,NULL);
    if(!source)return nil;
    NSDictionary *options=@{(id)kCGImageSourceShouldCacheImmediately:@YES,
                            (id)kCGImageSourceShouldCache:@YES};
    CGImageRef image=CGImageSourceCreateImageAtIndex(source,0,(__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!image)return nil;
    NSUInteger bytes=CGImageGetBytesPerRow(image)*CGImageGetHeight(image);
    id bitmap=CFBridgingRelease(image);
    [MRWRSceneCache() setObject:bitmap forKey:name cost:bytes];
    return bitmap;
}
static void MRWRSceneFill(CALayer *layer,NSString *name) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        queue=dispatch_queue_create("particles.scene-art",DISPATCH_QUEUE_SERIAL);
    });
    id cached=[MRWRSceneCache() objectForKey:name];
    if(cached){ layer.contents=cached; return; }
    __weak CALayer *weak=layer;
    dispatch_async(queue,^{
        @autoreleasepool {
            if(!weak)return;
            id image=MRWRSceneRead(name);
            dispatch_async(dispatch_get_main_queue(),^{
                CALayer *target=weak;
                if(!target.superlayer)return;
                if (!image) return;
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                target.contents=image;
                [CATransaction commit];
            });
        }
    });
}
static void MRWRSceneShade(CALayer *host) {
    // Leave high contrast in the center of the scene.
    CAGradientLayer *shade=[CAGradientLayer layer];
    shade.name=@"MRWRLightTextShade";
    shade.type=kCAGradientLayerRadial;
    shade.frame=host.bounds;
    shade.startPoint=CGPointMake(.441,.252);
    shade.endPoint=CGPointMake(.806,.445);
    shade.colors=@[(id)[UIColor colorWithWhite:0 alpha:.71].CGColor,
                   (id)[UIColor colorWithWhite:0 alpha:.5].CGColor,(id)[UIColor colorWithWhite:0 alpha:0].CGColor];
    shade.locations=@[@0,@.54,@1];
    [host addSublayer:shade];
}

static void MRWRAddScene(CALayer *host,int kind,double density,double size) {
    double w=host.bounds.size.width,h=host.bounds.size.height;
    NSString *name=kind==MRWRWindowRain ? @"Window.jpg" : @"Saturn.jpg";
    CALayer *back=MRWRSkyLayer(host,@"MRWRNightScenery",nil,w,h);
    MRWRSceneFill(back,name);
    for(unsigned i=0;i<MRWRSceneCountForDensity(kind,density);i++) {
        NSString *title=kind==MRWRWindowRain ? @"MRWRRainGlass" : @"MRWRSaturnDust";
        double d=w*MRWRSceneDiameter(kind)*size;
        id tex=kind==MRWRWindowRain ? nil : MRWRParticleSprite(MRWRStar0+(i%2?1:4));
        CALayer *point=MRWRSkyLayer(host,title,tex,d,d);
        if(kind==MRWRWindowRain) {
            NSString *drop=MRWRScenePoint(kind,i,0).x<.43?@"Drop1.png":
                @[@"Drop0.png",@"Drop1.png",@"Drop2.png",@"Drop3.png"][i%4];
            MRWRSceneFill(point,drop);
        }
        int steps=kind==MRWRSaturn?48:24;
        NSMutableArray *path=[NSMutableArray array],*light=[NSMutableArray array],*zoom=[NSMutableArray array];
        for(int j=0;j<=steps;j++) {
            MRWRLightPose q=MRWRScenePoint(kind,i,(double)j/steps);
            [path addObject:[NSValue valueWithCGPoint:CGPointMake(w*q.x,h*q.y)]];
            [light addObject:@(q.alpha)];
            [zoom addObject:@(q.scale)];
        }
        double length=MRWRScenePeriod(kind,i);
        MRWRSkyLoop(point,-length*MRWRLightOffset(i),length,nil,
            @{@"position":path,@"opacity":light,@"transform.scale":zoom});
    }
    if(kind==MRWRSaturn) {
        for(int i=0;i<(density<.6?1:2);i++){
            CALayer *light=MRWRSkyLayer(host,@"MRWRSaturnMeteor",MRWRNightImage(MRWRComet),w*.12*size,h*.18*size);
            light.affineTransform=CGAffineTransformMakeRotation(-.415);
            NSMutableArray *path=[NSMutableArray array];
            for(NSNumber *t in @[@0,@.28,@.72,@1]){
                double f=t.doubleValue;
                [path addObject:[NSValue valueWithCGPoint:CGPointMake((.54-.32*f)*w,(.08+.46*i+.31*f)*h)]];
            }
            MRWRSkyLoop(light,-4.*i,8.,@[@0,@.14,@.36,@.5,@1],
                @{@"position":[path arrayByAddingObject:path.lastObject],@"opacity":@[@0,@.72,@.86,@0,@0]});
        }
    }
    MRWRSceneShade(host);
}
