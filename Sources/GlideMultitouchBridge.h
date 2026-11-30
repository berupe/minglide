// Adapted from Glide v2.4.0 (MIT). See LICENSE.
#ifndef GLIDE_MULTITOUCH_BRIDGE_H
#define GLIDE_MULTITOUCH_BRIDGE_H

#include <stdint.h>

typedef struct {
    int32_t identifier;
    float x, y, vx, vy;
} GLDTouchPoint;

typedef int32_t GLDTStatus;
enum {
    GLDTAvailable = 0,
    GLDTFrameworkUnavailable,
    GLDTSymbolsUnavailable,
    GLDTDeviceUnavailable
};

// Four contacts carry samples. Other counts carry NULL. -1 indicates invalid
// data. Callbacks are serialized and must not call any bridge lifecycle method.
typedef void (*GLDTFrameCallback)(const GLDTouchPoint *, int32_t, uint64_t);
GLDTStatus GLDTCheckAvailability(void);
GLDTStatus GLDTStart(GLDTFrameCallback callback, uint64_t generation);
void GLDTStop(void);

#endif
