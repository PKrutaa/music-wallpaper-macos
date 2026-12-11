#import <ScreenSaver/ScreenSaver.h>
@interface ScreenSaverExtension : NSObject
@end
@interface ScreenSaverViewController : NSViewController
- (BOOL)remoteViewSizeChanged:(NSSize)size transaction:(nullable id)transaction;
@end
