#import "Camera.h"
#import <libusb.h>
#import <math.h>

static libusb_context *usb;
static const uint16_t vendor = 0x2ca3, product = 0x0023;
static const uint8_t zoomSelector = 0x0b, poseSelector = 0x0d;

static BOOL Fail(NSError **error, NSString *message) {
    if (error) *error = [NSError errorWithDomain:@"PocketFraming" code:1
        userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}

static libusb_device *FindDevice(uint64_t wanted) {
    if (!usb && libusb_init(&usb) != 0) return NULL;
    libusb_device **devices;
    ssize_t count = libusb_get_device_list(usb, &devices);
    if (count < 0) return NULL;
    libusb_device *found = NULL;
    for (ssize_t i = 0; i < count; i++) {
        struct libusb_device_descriptor d;
        if (libusb_get_device_descriptor(devices[i], &d) || d.idVendor != vendor || d.idProduct != product) continue;
        if (wanted && libusb_get_session_data(devices[i]) != wanted) continue;
        if (found) { libusb_unref_device(found); found = NULL; break; }
        found = libusb_ref_device(devices[i]);
    }
    libusb_free_device_list(devices, 1);
    return found;
}

uint64_t PocketSession(void) {
    libusb_device *device = FindDevice(0);
    if (!device) return 0;
    uint64_t session = libusb_get_session_data(device);
    libusb_unref_device(device);
    return session;
}

typedef struct { libusb_device_handle *handle; uint16_t index; } Terminal;

static BOOL OpenTerminal(libusb_device *device, Terminal *terminal, NSString **name, NSError **error) {
    struct libusb_device_descriptor dd;
    if (libusb_get_device_descriptor(device, &dd) || libusb_open(device, &terminal->handle))
        return Fail(error, @"Could not open the camera’s USB controls.");
    unsigned char text[256];
    int n = libusb_get_string_descriptor_ascii(terminal->handle, dd.iProduct, text, sizeof text);
    NSString *model = n > 0 ? [[NSString alloc] initWithBytes:text length:n encoding:NSUTF8StringEncoding] : nil;
    if (![model hasPrefix:@"OsmoPocket4P"]) return Fail(error, @"Waiting for an Osmo Pocket 4P in Webcam mode.");
    *name = model;
    struct libusb_config_descriptor *cfg;
    if (libusb_get_active_config_descriptor(device, &cfg)) return Fail(error, @"Camera configuration is unavailable.");
    int matches = 0;
    for (int i = 0; i < cfg->bNumInterfaces; i++) {
        const struct libusb_interface *iface = &cfg->interface[i];
        for (int j = 0; j < iface->num_altsetting; j++) {
            const struct libusb_interface_descriptor *alt = &iface->altsetting[j];
            if (alt->bInterfaceClass != 14 || alt->bInterfaceSubClass != 1 || alt->bAlternateSetting) continue;
            for (int pos = 0; pos + 2 <= alt->extra_length;) {
                const unsigned char *d = alt->extra + pos;
                if (d[0] < 2 || pos + d[0] > alt->extra_length) break;
                if (d[0] >= 17 && d[1] == 0x24 && d[2] == 2 && d[4] == 1 && d[5] == 2 &&
                    d[14] >= 2 && 15 + d[14] <= d[0] && (d[16] & 10) == 10) {
                    terminal->index = (d[3] << 8) | alt->bInterfaceNumber;
                    ++matches;
                }
                pos += d[0];
            }
        }
    }
    libusb_free_config_descriptor(cfg);
    return matches == 1 || Fail(error, @"The camera needs one USB terminal with pan, tilt, and zoom.");
}

static BOOL Transfer(Terminal t, uint8_t request, uint8_t selector, void *bytes, uint16_t length, NSError **error) {
    int result = libusb_control_transfer(t.handle, request == 1 ? 0x21 : 0xa1, request,
        (uint16_t)selector << 8, t.index, bytes, length, 900);
    if (result == length) return YES;
    NSString *reason = result < 0 ? @(libusb_error_name(result)) : @"incomplete response";
    return Fail(error, [NSString stringWithFormat:@"USB %@ (%@): %@.", request == 1 ? @"write" : @"read",
                        selector == poseSelector ? @"pan/tilt" : @"zoom", reason]);
}

// USB and Apple Silicon use little-endian integers. The two axes are signed arcseconds.
static BOOL ReadFraming(Terminal t, uint8_t request, Framing *f, NSError **error) {
    int32_t axes[2];
    if (!Transfer(t, request, poseSelector, axes, sizeof axes, error) ||
        !Transfer(t, request, zoomSelector, &f->zoom, sizeof f->zoom, error)) return NO;
    f->pan = axes[0]; f->tilt = axes[1];
    return YES;
}

static BOOL InRange(Framing f, Framing lo, Framing hi) {
    return f.pan >= lo.pan && f.pan <= hi.pan && f.tilt >= lo.tilt && f.tilt <= hi.tilt &&
        f.zoom >= lo.zoom && f.zoom <= hi.zoom && f.zoom >= 100;
}

BOOL ValidFraming(id s) {
    if (![s isKindOfClass:NSDictionary.class] || ![s[@"version"] isEqual:@1] ||
        ![s[@"camera"] isKindOfClass:NSString.class] || ![s[@"camera"] hasPrefix:@"OsmoPocket4P"]) return NO;
    for (NSString *key in @[@"pan", @"tilt", @"zoom"]) {
        NSNumber *n = s[key];
        if (![n isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)n) == CFBooleanGetTypeID() ||
            !isfinite(n.doubleValue) || trunc(n.doubleValue) != n.doubleValue ||
            n.doubleValue < INT32_MIN || n.doubleValue > INT32_MAX) return NO;
    }
    return [s[@"zoom"] intValue] >= 100 && [s[@"zoom"] intValue] <= UINT16_MAX;
}

static NSDictionary *UseCamera(uint64_t session, NSDictionary *saved, NSError **error) {
    libusb_device *device = session ? FindDevice(session) : NULL;
    if (!device) { Fail(error, @"The Pocket 4P disconnected."); return nil; }
    Terminal t = {0};
    NSString *name = nil;
    NSDictionary *result = nil;
    Framing current, lo, hi;
    if (!OpenTerminal(device, &t, &name, error)) goto done;
    if (!ReadFraming(t, 0x82, &lo, error) || !ReadFraming(t, 0x83, &hi, error) ||
        !ReadFraming(t, 0x81, &current, error)) goto done;
    if (!InRange(current, lo, hi)) { Fail(error, @"Camera position is outside its reported range. Let it settle and retry."); goto done; }
    if (saved) {
        if (!ValidFraming(saved) || ![saved[@"camera"] isEqual:name]) {
            Fail(error, @"This preset belongs to a different camera or is unreadable."); goto done;
        }
        Framing target = {[saved[@"pan"] intValue], [saved[@"tilt"] intValue], [saved[@"zoom"] unsignedShortValue]};
        if (!InRange(target, lo, hi)) { Fail(error, @"The saved framing exceeds the current camera limits."); goto done; }
        uint8_t poseInfo, zoomInfo;
        if (!Transfer(t, 0x86, poseSelector, &poseInfo, 1, error) ||
            !Transfer(t, 0x86, zoomSelector, &zoomInfo, 1, error)) goto done;
        if ((poseInfo & 3) != 3 || (zoomInfo & 3) != 3) {
            Fail(error, @"The current camera mode does not allow framing changes."); goto done;
        }
        int32_t axes[2] = {target.pan, target.tilt};
        if ((llabs((long long)current.pan-target.pan)>1800 || llabs((long long)current.tilt-target.tilt)>1800) &&
            !Transfer(t, 1, poseSelector, axes, sizeof axes, error)) goto done;
        if (abs((int)current.zoom-target.zoom)>1 &&
            !Transfer(t, 1, zoomSelector, &target.zoom, sizeof target.zoom, error)) goto done;
    }
    result = @{@"version":@1, @"camera":name, @"pan":@(current.pan), @"tilt":@(current.tilt), @"zoom":@(current.zoom)};
done:
    if (t.handle) libusb_close(t.handle);
    libusb_unref_device(device);
    return result;
}

NSDictionary *CaptureFraming(uint64_t session, NSError **error) { return UseCamera(session,nil,error); }
BOOL ApplyFraming(uint64_t session, NSDictionary *saved, NSError **error) {
    return ValidFraming(saved) ? UseCamera(session,saved,error) != nil : Fail(error, @"No valid framing has been saved.");
}
BOOL MatchesFraming(NSDictionary *a, NSDictionary *b) {
    if (!ValidFraming(a) || !ValidFraming(b) || ![a[@"camera"] isEqual:b[@"camera"]]) return NO;
    return llabs([a[@"pan"] longLongValue]-[b[@"pan"] longLongValue]) <= 3600 &&
           llabs([a[@"tilt"] longLongValue]-[b[@"tilt"] longLongValue]) <= 3600 &&
           abs([a[@"zoom"] intValue]-[b[@"zoom"] intValue]) <= 2;
}
NSString *DescribeFraming(NSDictionary *s) {
    return [NSString stringWithFormat:@"%.2f× zoom   ·   %.1f° pan   ·   %.1f° tilt",
        [s[@"zoom"] doubleValue]/100., [s[@"pan"] doubleValue]/3600., [s[@"tilt"] doubleValue]/3600.];
}
