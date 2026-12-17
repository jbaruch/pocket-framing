#import <Foundation/Foundation.h>

typedef struct { int32_t pan, tilt; uint16_t zoom; } Framing;

// A session identifies one physical USB attachment, even on the same port.
// PocketSession only reads the I/O Registry. It sends nothing to the camera, so it is safe to poll.
uint64_t PocketSession(void);
NSDictionary *CaptureFraming(uint64_t session, NSError **error);
BOOL ApplyFraming(uint64_t session, NSDictionary *saved, NSError **error);
BOOL MatchesFraming(NSDictionary *observed, NSDictionary *saved);
NSString *DescribeFraming(NSDictionary *saved);
BOOL ValidFraming(id saved);
