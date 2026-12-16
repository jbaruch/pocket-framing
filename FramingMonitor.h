#import <Foundation/Foundation.h>

// All USB and preset I/O runs on one serial queue. Updates are delivered on the main queue.
@interface FramingMonitor : NSObject
- (instancetype)initWithPresetURL:(NSURL *)url update:(void (^)(NSString *status, NSDictionary *saved, uint64_t session, BOOL busy))update;
- (void)start;
- (void)saveSession:(uint64_t)session;
- (void)restoreSession:(uint64_t)session;
@end
