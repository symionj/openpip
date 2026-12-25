#import "Virtual.h"

// Resolve the private display classes at runtime so normal capture still works
// on systems without virtual display support.
@protocol Descriptor
@property(copy) NSString *name;
@property unsigned int vendorID, productID, serialNum, maxPixelsWide, maxPixelsHigh;
@property CGSize sizeInMillimeters;
@property CGPoint whitePoint,redPrimary,greenPrimary,bluePrimary;
- (void)setQueue:(dispatch_queue_t)queue;
@end
@protocol Display
- (instancetype)initWithDescriptor:(id)description;
- (BOOL)applySettings:(id)settings;
@property(readonly) CGDirectDisplayID displayID;
@end
@protocol Mode
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)rate;
@end
@protocol Settings
@property unsigned int hiDPI;
@property(copy) NSArray *modes;
@end

@implementation PinlightDisplay {
    id<Display> _display;
}
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height {
    if (!(self=[super init])) return nil;
    @try {
        id<Descriptor> d=[NSClassFromString(@"CGVirtualDisplayDescriptor") new];
        if (!d) return nil;
        [d setQueue:dispatch_get_main_queue()];
        d.name=@"Pinlight";
        d.vendorID=0xF0F1;
        d.productID=0x504C;
        d.serialNum=0x504C0001;
        d.maxPixelsWide=(unsigned int)width;
        d.maxPixelsHigh=(unsigned int)height;
        d.sizeInMillimeters=CGSizeMake(width*0.24,height*0.24);
        d.whitePoint=CGPointMake(0.3127,0.329);
        d.redPrimary=CGPointMake(0.64,0.33);
        d.greenPrimary=CGPointMake(0.30,0.60);
        d.bluePrimary=CGPointMake(0.15,0.06);
        _display=[(id<Display>)[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
        if (!_display) return nil;
        id<Settings> s=[NSClassFromString(@"CGVirtualDisplaySettings") new];
        id mode=[(id<Mode>)[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:60];
        if (!mode || !s) return nil;
        s.hiDPI=0;
        s.modes=@[mode];
        if (![_display applySettings:s]) return nil;
        _identifier=_display.displayID;
    } @catch (NSException *error) { return nil; }
    return self;
}
@end
