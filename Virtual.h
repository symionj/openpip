#import <AppKit/AppKit.h>
@interface PinlightDisplay : NSObject
@property(readonly) CGDirectDisplayID identifier;
- (nullable instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height;
@end
