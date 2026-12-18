#pragma once
#import "MRWRFlowMath.h"

// Feather each color to transparent before the layer edges. Only geometry
// and opacity change after setup, on the same clock as the other scenes.
static CALayer *MRWRPastelWash(CALayer *host,NSString *name,uint32_t rgb,double w,double h) {
    UIColor *tint=[UIColor colorWithRed:((rgb>>16)&255)/255. green:((rgb>>8)&255)/255.
                                 blue:(rgb&255)/255. alpha:1.];
    CAGradientLayer *wash=[CAGradientLayer layer];
    wash.name=name;
    wash.bounds=CGRectMake(0,0,w,h);
    wash.type=kCAGradientLayerRadial;
    wash.startPoint=CGPointMake(.5,.5);
    wash.endPoint=CGPointMake(.85,.85);
    wash.colors=@[(id)tint.CGColor,(id)[tint colorWithAlphaComponent:.83].CGColor,
                  (id)[tint colorWithAlphaComponent:.24].CGColor,(id)[tint colorWithAlphaComponent:0].CGColor];
    wash.locations=@[@0,@.25,@.65,@1];
    [host addSublayer:wash];
    return wash;
}
static void MRWRPastelCloud(CALayer *host,int scheme,double density,double size) {
    if(!host || scheme<0 || scheme>=MRWRPastelSchemeCount || density<=0.) return;
    static NSString *const images[]={@"Pastel.jpg",@"Dawn.jpg",@"Dusk.jpg"};
    static NSString *const names[]={@"MRWRPastelCloud",@"MRWRDawnCloud",@"MRWRDuskCloud"};
    const MRWRPastelPalette *palette=&MRWRPastelPalettes[scheme];
    double w=host.bounds.size.width,h=host.bounds.size.height;
    unsigned count=MRWRPastelCount(density);
    for(unsigned i=0;i<=count;i++) {
        MRWRPastelLight field=MRWRPastelLights[i];
        CALayer *layer;
        if(i) layer=MRWRPastelWash(host,names[scheme],palette->lights[i-1],w*field.width,h*field.height);
        else {
            layer=MRWRSkyLayer(host,@"MRWRPastelSky",nil,w,h);
            MRWRSceneFill(layer,images[scheme]);
        }
        NSMutableArray *path=[NSMutableArray arrayWithCapacity:65],*scale=[NSMutableArray arrayWithCapacity:65];
        NSMutableArray *opacity=[NSMutableArray arrayWithCapacity:65];
        for(unsigned j=0;j<=64;j++) {
            MRWRLightPose p=MRWRPastelPose(i,j/64.,size);
            [path addObject:[NSValue valueWithCGPoint:CGPointMake(w*p.x,h*p.y)]];
            [scale addObject:@(p.scale)];
            [opacity addObject:@(p.alpha)];
        }
        MRWRSkyLoop(layer,0.,field.period,nil,@{@"position":path,@"transform.scale":scale,@"opacity":opacity});
    }
    // Keep the quiet areas fixed behind the native text and playback controls.
    CALayer *caption=MRWRPastelWash(host,@"MRWRPastelCaption",palette->shade,w*1.10,h*.69);
    caption.position=CGPointMake(.435*w,.25*h);
    caption.opacity=palette->caption;
    CALayer *controls=MRWRPastelWash(host,@"MRWRPastelControls",palette->shade,w*1.42,h*.55);
    controls.position=CGPointMake(.50*w,.80*h);
    controls.opacity=palette->controls;
}
static id MRWRGoldTexture(int tone) {
    static id images[8];
    if(tone<0 || tone>7)return nil;
    if(!images[tone]) {
        NSMutableData *data=[NSMutableData dataWithLength:MRWRGoldWidth*MRWRGoldHeight*4];
        if(!data.mutableBytes)return nil;
        MRWRGoldPixels(tone,(uint8_t *)data.mutableBytes);
        images[tone]=MRWRParticleBitmap(data,MRWRGoldWidth,MRWRGoldHeight);
    }
    return images[tone];
}
static void MRWRGoldenRain(CALayer *host,double density,double size) {
    double w=host.bounds.size.width,h=host.bounds.size.height;
    double vx=.692*w/1222.,vy=-h/590.;
    for(unsigned i=0;i<MRWRGoldCount(density);i++) {
        MRWRGoldTrack t=MRWRGoldTracks[i];
        int tone=(int)lround(MRWRSkyClamp((t.x+.34*t.y-70.)/1350.)*7.);
        double len=hypot(vx,vy)*t.length*(.62+.38*size);
        double high=MRWRGoldHeight*fmin(w/1222.,h/590.)*t.power*size;
        CALayer *beam=MRWRSkyLayer(host,@"MRWRGoldenRain",MRWRGoldTexture(tone),len*MRWRGoldWidth/304.,high);
        beam.anchorPoint=CGPointMake((double)MRWRGoldAnchor/MRWRGoldWidth,.5);
        beam.affineTransform=CGAffineTransformMakeRotation(atan2(vy,vx));
        NSMutableArray *path=[NSMutableArray arrayWithCapacity:33],*intensity=[NSMutableArray arrayWithCapacity:33];
        for(int j=0;j<=32;j++) {
            MRWRLightPose p=MRWRGoldPoint(t,j/32.);
            [path addObject:[NSValue valueWithCGPoint:CGPointMake(w*p.x,h*p.y)]];
            [intensity addObject:@(p.alpha)];
        }
        MRWRSkyLoop(beam,-t.period*MRWRGoldOffset(t),t.period,nil,@{@"position":path,@"opacity":intensity});
    }
}
static void MRWRAddGold(CALayer *host,double density,double size) {
    if(!host || density<=0.) return;
    double w=host.bounds.size.width,h=host.bounds.size.height;
    CALayer *sky=MRWRSkyLayer(host,@"MRWRFlowSky",nil,w,h);
    MRWRSceneFill(sky,@"Gold.jpg");
    MRWRGoldenRain(host,density,size);
    const int tone[]={4,4,1,4,1};
    for(unsigned i=0;i<MRWRGoldSparks(density);i++) {
        double d=w*(i%4==0?.040:.024)*size;
        CALayer *spark=MRWRSkyLayer(host,@"MRWRFlowSpark",MRWRParticleSprite(MRWRStar0+tone[i%5]),d,d);
        const int steps=20;
        NSMutableArray *path=[NSMutableArray arrayWithCapacity:steps+1];
        NSMutableArray *light=[NSMutableArray arrayWithCapacity:steps+1],*scale=[NSMutableArray arrayWithCapacity:steps+1];
        for(int j=0;j<=steps;j++) {
            MRWRLightPose q=MRWRGoldSpark(i,(double)j/steps);
            [path addObject:[NSValue valueWithCGPoint:CGPointMake(w*q.x,h*q.y)]];
            [light addObject:@(q.alpha)];
            [scale addObject:@(q.scale)];
        }
        double period=3.7+(i%9)*.67;
        MRWRSkyLoop(spark,-period*MRWRLightOffset(i),period,nil,
                    @{@"position":path,@"opacity":light,@"transform.scale":scale});
    }
}
