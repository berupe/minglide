// Adapted from Glide v2.4.0 (MIT). See LICENSE.
#include "GlideMultitouchBridge.h"

#include <dlfcn.h>
#include <math.h>
#include <pthread.h>
#include <stdbool.h>
#include <stddef.h>
#include <string.h>

typedef void *MTDeviceRef;
typedef struct { float x, y; } MTPoint;
typedef struct { MTPoint position, velocity; } MTVector;

// This layout is an assumption about the private ABI, confined to this file.
typedef struct {
    int32_t frame, padding;
    double timestamp;
    int32_t identifier, state, finger_id, hand_id;
    MTVector normalized;
    float size;
    int32_t zero1;
    float angle, major_axis, minor_axis;
    MTVector millimeters;
    int32_t zero2[2];
    float unknown;
} MTTouch;

_Static_assert(sizeof(MTTouch) == 96 && offsetof(MTTouch, normalized) == 32,
               "Unexpected MultitouchSupport layout");

typedef int (*MTContactCallback)(MTDeviceRef, MTTouch *, int32_t, double, int32_t);

static const char *framework_path =
    "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport";

static void *framework_handle;
static MTDeviceRef (*create_device)(void);
static void (*register_callback)(MTDeviceRef, MTContactCallback);
static void (*unregister_callback)(MTDeviceRef, MTContactCallback);
static void (*start_device)(MTDeviceRef, int32_t);
static void (*stop_device)(MTDeviceRef);
static void (*release_device)(MTDeviceRef);
static bool (*device_is_running)(MTDeviceRef);

static pthread_mutex_t state_lock = PTHREAD_MUTEX_INITIALIZER;
static MTDeviceRef device;
static GLDTFrameCallback client_callback;
static uint64_t client_generation;
static int32_t last_count;
static double last_timestamp;
static GLDTouchPoint last_points[4];

static GLDTStatus load_framework(const char *path) {
    if (framework_handle != NULL) return GLDTAvailable;
    void *handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL);
    if (handle == NULL) return GLDTFrameworkUnavailable;

    create_device = dlsym(handle, "MTDeviceCreateDefault");
    register_callback = dlsym(handle, "MTRegisterContactFrameCallback");
    unregister_callback = dlsym(handle, "MTUnregisterContactFrameCallback");
    start_device = dlsym(handle, "MTDeviceStart");
    stop_device = dlsym(handle, "MTDeviceStop");
    release_device = dlsym(handle, "MTDeviceRelease");
    device_is_running = dlsym(handle, "MTDeviceIsRunning");
    if (!create_device || !register_callback || !unregister_callback ||
        !start_device || !stop_device || !release_device || !device_is_running) {
        dlclose(handle);
        return GLDTSymbolsUnavailable;
    }
    // An unregistered callback may still be winding down. Keep the system
    // image mapped until process exit, as Glide does across sleep and wake.
    framework_handle = handle;
    return GLDTAvailable;
}

GLDTStatus GLDTCheckAvailability(void) {
    return load_framework(framework_path);
}

static bool contacts_moved_meaningfully(const GLDTouchPoint *points) {
    for (int index = 0; index < 4; index++) {
        const GLDTouchPoint *previous = NULL;
        for (int candidate = 0; candidate < 4; candidate++) {
            if (last_points[candidate].identifier == points[index].identifier) {
                previous = &last_points[candidate];
                break;
            }
        }
        if (!previous || fabsf(points[index].x - previous->x) >= 0.0015f ||
            fabsf(points[index].y - previous->y) >= 0.0015f) return true;
    }
    return false;
}

static void receive_frame(MTTouch *touches, int32_t count, double timestamp) {
    if (count < 0 || count > 32 || (count > 0 && touches == NULL) || !isfinite(timestamp)) {
        client_callback(NULL, -1, client_generation);
        client_callback = NULL;
        return;
    }

    int32_t active_count = 0;
    GLDTouchPoint points[4];
    for (int index = 0; index < count; index++) {
        MTTouch *touch = &touches[index];
        if (touch->state != 3 && touch->state != 4) continue;
        if (active_count < 4) {
            points[active_count] = (GLDTouchPoint){
                touch->identifier, touch->normalized.position.x, touch->normalized.position.y,
                touch->normalized.velocity.x, touch->normalized.velocity.y
            };
        }
        active_count++;
    }

    bool changed = active_count != last_count;
    if (active_count != 4) {
        if (changed) {
            client_callback(NULL, active_count, client_generation);
            last_count = active_count;
            last_timestamp = 0;
            memset(last_points, 0, sizeof(last_points));
        }
        return;
    }
    for (int index = 0; index < 4; index++) {
        GLDTouchPoint point = points[index];
        if (!(point.x >= 0 && point.x <= 1 && point.y >= 0 && point.y <= 1) ||
            !isfinite(point.vx) || !isfinite(point.vy)) {
            // Cancel this chord if coordinates are unusable. A later valid
            // gesture requires a fresh lift, even if four contacts remain.
            client_callback(NULL, 5, client_generation);
            last_count = 5;
            last_timestamp = 0;
            memset(last_points, 0, sizeof(last_points));
            return;
        }
    }

    // Glide's 60 Hz ceiling and stationary-contact jitter filter. A change
    // to the set of contacts must pass through even inside the ceiling.
    bool same_contacts = !changed;
    for (int i = 0; i < 4 && same_contacts; i++) {
        bool found = false;
        for (int j = 0; j < 4; j++) {
            if (points[i].identifier == last_points[j].identifier) found = true;
        }
        same_contacts = found;
    }
    bool interval_elapsed = timestamp <= last_timestamp || timestamp - last_timestamp >= 1.0 / 60.0;
    if (same_contacts && !(interval_elapsed && contacts_moved_meaningfully(points))) return;
    last_count = active_count;
    last_timestamp = timestamp;
    memcpy(last_points, points, sizeof(points));
    client_callback(points, active_count, client_generation);
}

static int contact_frame_callback(MTDeviceRef callback_device, MTTouch *touches,
                                  int32_t count, double timestamp, int32_t frame) {
    (void)frame;
    pthread_mutex_lock(&state_lock);
    if (device == callback_device && client_callback != NULL) {
        receive_frame(touches, count, timestamp);
    }
    pthread_mutex_unlock(&state_lock);
    return 0;
}

// Lifecycle is main-thread-only. Never hold the lock across framework calls,
// which can wait for a callback on a separate thread.
GLDTStatus GLDTStart(GLDTFrameCallback callback, uint64_t generation) {
    GLDTStatus status = GLDTCheckAvailability();
    if (status != GLDTAvailable) return status;
    MTDeviceRef next = create_device();
    if (next == NULL) return GLDTDeviceUnavailable;

    pthread_mutex_lock(&state_lock);
    device = next;
    client_callback = callback;
    client_generation = generation;
    last_count = -1;
    pthread_mutex_unlock(&state_lock);

    register_callback(next, contact_frame_callback);
    start_device(next, 0);
    if (!device_is_running(next)) {
        GLDTStop();
        return GLDTDeviceUnavailable;
    }
    return GLDTAvailable;
}

void GLDTStop(void) {
    pthread_mutex_lock(&state_lock);
    MTDeviceRef current = device;
    if (client_callback != NULL) client_callback(NULL, 0, client_generation);
    device = NULL;
    client_callback = NULL;
    last_count = -1;
    last_timestamp = 0;
    memset(last_points, 0, sizeof(last_points));
    pthread_mutex_unlock(&state_lock);

    if (current != NULL) {
        unregister_callback(current, contact_frame_callback);
        stop_device(current);
        release_device(current);
    }
}
