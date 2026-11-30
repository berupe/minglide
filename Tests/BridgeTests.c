#include <assert.h>
#include <stdio.h>

// Inspect the private-provider boundary using synthetic frames only.
#include "../Sources/GlideMultitouchBridge.c"

static int callbacks;
static int last_delivered;
static int mock_trackpad;
static bool mock_running;
static bool mock_released;
static MTContactCallback registered;

static MTDeviceRef mock_create(void) { return &mock_trackpad; }
static void mock_register(MTDeviceRef dev, MTContactCallback fn) {
    assert(dev == &mock_trackpad);
    registered = fn;
}
static void mock_unregister(MTDeviceRef dev, MTContactCallback fn) {
    assert(dev == &mock_trackpad && registered == fn);
    registered = NULL;
}
static void mock_start(MTDeviceRef dev, int32_t mode) { assert(dev == &mock_trackpad && mode == 0); }
static bool mock_is_running(MTDeviceRef dev) { assert(dev == &mock_trackpad); return mock_running; }
static void mock_stop(MTDeviceRef dev) { assert(dev == &mock_trackpad && registered == NULL); }
static void mock_release(MTDeviceRef dev) { assert(dev == &mock_trackpad); mock_released = true; }

static void record(const GLDTouchPoint *points, int32_t count, uint64_t generation) {
    assert(generation == 42);
    assert((points != NULL) == (count == 4));
    callbacks++;
    last_delivered = count;
}

int main(void) {
    assert(load_framework("/path/which/does/not/exist") == GLDTFrameworkUnavailable);
    assert(load_framework("/usr/lib/libSystem.B.dylib") == GLDTSymbolsUnavailable);
    GLDTStatus local = GLDTCheckAvailability();
    printf("Local framework status (0 is available): %d\n", local);

    MTTouch touches[5] = {0};
    for (int i = 0; i < 5; i++) {
        touches[i].state = 4;
        touches[i].identifier = i;
        touches[i].normalized.position = (MTPoint){0.25f, 0.5f};
    }

    client_callback = record;
    client_generation = 42;
    last_count = -1;
    MTDeviceRef mock_device = &touches;
    device = mock_device;
    contact_frame_callback(NULL, touches, 4, 1, 0);
    assert(callbacks == 0);
    receive_frame(touches, 3, 1);
    assert(last_delivered == 3);
    receive_frame(touches, 4, 1.03);
    assert(callbacks == 2 && last_delivered == 4);
    touches[0].normalized.position.x += 0.02f;
    receive_frame(touches, 4, 1.035);
    assert(callbacks == 2); // Rate-limited.
    receive_frame(touches, 4, 1.06);
    assert(callbacks == 3);
    receive_frame(touches, 4, 1.09);
    assert(callbacks == 3); // Stationary.
    touches[0].identifier = 7;
    receive_frame(touches, 4, 1.091);
    assert(callbacks == 4); // Replaced contact bypasses the filter.
    receive_frame(touches, 5, 1.092);
    assert(last_delivered == 5);
    receive_frame(NULL, 0, 1.093);
    assert(last_delivered == 0);
    touches[0].normalized.position.x = NAN;
    receive_frame(touches, 4, 1.12);
    assert(last_delivered == 5); // Invalid coordinates cancel the chord.
    receive_frame(NULL, 33, 1.13);
    assert(last_delivered == -1 && client_callback == NULL);
    int after_invalid = callbacks;
    contact_frame_callback(mock_device, touches, 4, 1.14, 0);
    assert(callbacks == after_invalid);

    device = NULL;
    GLDTStop();
    assert(last_count == -1 && last_timestamp == 0 && last_points[0].x == 0);

    framework_handle = &mock_trackpad;
    create_device = mock_create;
    register_callback = mock_register;
    unregister_callback = mock_unregister;
    start_device = mock_start;
    device_is_running = mock_is_running;
    stop_device = mock_stop;
    release_device = mock_release;
    assert(GLDTStart(record, 42) == GLDTDeviceUnavailable);
    assert(registered == NULL && device == NULL && mock_released);
    mock_running = true;
    mock_released = false;
    assert(GLDTStart(record, 42) == GLDTAvailable);
    assert(registered != NULL && device == &mock_trackpad && !mock_released);
    GLDTStop();
    assert(registered == NULL && device == NULL && mock_released && last_delivered == 0);
    puts("Bridge checks passed.");
}
