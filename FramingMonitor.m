#import "FramingMonitor.h"
#import "Camera.h"
#import <os/log.h>

// macOS spends about two seconds configuring the camera after it attaches. Leave it alone well past that.
static const double settleDelay = 10.0;

typedef NS_ENUM(NSInteger, RestorePhase) { Idle, Waiting, Verifying };

@implementation FramingMonitor {
    NSURL *_url;
    void (^_update)(NSString *, NSDictionary *, uint64_t, BOOL);
    dispatch_queue_t _queue;
    os_log_t _log;
    dispatch_source_t _timer;
    NSDictionary *_saved;
    NSString *_status;
    BOOL _invalidFile;
    uint64_t _session;
    RestorePhase _phase;
    NSTimeInterval _due, _expires;
    NSInteger _attempts;
}
- (instancetype)initWithPresetURL:(NSURL *)url update:(void (^)(NSString *, NSDictionary *, uint64_t, BOOL))update {
    if ((self = [super init])) {
        _url=url;
        _update=[update copy];
        _queue=dispatch_queue_create("local.pocket-framing.camera", DISPATCH_QUEUE_SERIAL);
        _log=os_log_create("local.pocket-framing", "monitor");
    }
    return self;
}
- (void)show:(NSString *)message {
    _status=message;
    os_log(_log, "%{public}@", message);
    NSDictionary *saved=_saved;
    uint64_t session=_session;
    BOOL busy=_phase!=Idle;
    dispatch_async(dispatch_get_main_queue(), ^{ self->_update(message,saved,session,busy); });
}
- (void)start {
    dispatch_async(_queue,^{
        NSError *error=nil;
        NSData *data=[NSData dataWithContentsOfURL:self->_url options:0 error:&error];
        if (data) {
            id preset=[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
            if (ValidFraming(preset)) self->_saved=preset;
            else self->_invalidFile=YES;
        } else if (!(error.code==NSFileReadNoSuchFileError && [error.domain isEqual:NSCocoaErrorDomain])) {
            self->_invalidFile=YES;
        }
        self->_timer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,self->_queue);
        dispatch_source_set_timer(self->_timer, DISPATCH_TIME_NOW, NSEC_PER_SEC, 100*NSEC_PER_MSEC);
        dispatch_source_set_event_handler(self->_timer,^{ [self tick]; });
        dispatch_resume(self->_timer);
    });
}
- (void)beginRestoreAfter:(double)delay {
    _phase=Waiting; _attempts=0;
    _due=NSProcessInfo.processInfo.systemUptime+delay;
    _expires=_due+35;
    [self show:@"Preparing to restore your framing…"];
}
- (void)tick {
    uint64_t session=PocketSession();
    if (session!=_session || !_status) {
        os_log(_log, "camera session %llu -> %llu", _session, session);
        _session=session; _phase=Idle;
        if (!session) [self show:@"Waiting for a Pocket 4P in USB Webcam mode."];
        else if (_invalidFile) [self show:@"Your saved framing could not be read. Save it again to replace it."];
        else if (!_saved) [self show:@"Connected. Set up the shot on your camera, then save it here."];
        else [self beginRestoreAfter:settleDelay];
        return;
    }
    double now=NSProcessInfo.processInfo.systemUptime;
    if (_phase==Idle || now<_due) return;
    NSError *error=nil;
    NSDictionary *observed=CaptureFraming(session,&error);
    if (observed && ![observed[@"camera"] isEqual:_saved[@"camera"]]) {
        _phase=Idle; [self show:@"Connected camera differs from the one in your saved framing."]; return;
    }
    if (MatchesFraming(observed,_saved)) {
        _phase=Idle; [self show:@"Saved framing restored."]; return;
    }
    if (now>=_expires || (_phase==Verifying && _attempts>=3)) {
        _phase=Idle;
        NSString *detail=error.localizedDescription ?: @"The camera did not report the saved position.";
        [self show:[NSString stringWithFormat:@"%@ Use Restore Now to retry.",detail]]; return;
    }
    if (!observed) { _due=now+1.0; return; }
    ++_attempts;
    if (!ApplyFraming(session,_saved,&error)) {
        if (_attempts>=3) {
            _phase=Idle; [self show:error.localizedDescription]; return;
        }
        _due=now+2.0; return;
    }
    _phase=Verifying;
    // Allow the gimbal and lens to settle before checking receipt or repeating a command.
    _due=now+3.0;
    [self show:@"Restoring pan, tilt, and zoom…"];
}
- (void)saveSession:(uint64_t)requested {
    dispatch_async(_queue,^{
        if (!requested || requested!=self->_session || self->_phase!=Idle) return;
        NSError *error=nil;
        NSDictionary *framing=CaptureFraming(requested,&error);
        if (!framing) { [self show:error.localizedDescription]; return; }
        NSData *data=[NSJSONSerialization dataWithJSONObject:framing options:NSJSONWritingPrettyPrinted error:&error];
        NSURL *folder=[self->_url URLByDeletingLastPathComponent];
        if (!data || ![NSFileManager.defaultManager createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&error] ||
            ![data writeToURL:self->_url options:NSDataWritingAtomic error:&error]) {
            [self show:[@"Could not save framing. " stringByAppendingString:error.localizedDescription]]; return;
        }
        self->_saved=framing; self->_invalidFile=NO;
        [self show:@"Saved. This framing will return when the camera reconnects."];
    });
}
- (void)restoreSession:(uint64_t)requested {
    dispatch_async(_queue,^{
        if (requested && requested==self->_session && self->_phase==Idle && self->_saved)
            [self beginRestoreAfter:0];
    });
}
@end
