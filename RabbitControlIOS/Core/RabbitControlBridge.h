#ifndef RABBITCONTROL_IOS_BRIDGE_H
#define RABBITCONTROL_IOS_BRIDGE_H

#include <stddef.h>
#include <rabbitcontrol_core.h>

// Compile against the headers shipped with the selected static XCFramework.
typedef void (*RCNativeDebugLogSetter)(bool);
static inline RCNativeDebugLogSetter _Nullable RCGetNativeDebugLogSetter(void) {
#ifdef RC_HAS_DEBUG_LOG_SET_ENABLED
    return rc_debug_log_set_enabled;
#else
    return NULL;
#endif
}

static inline void RCSetAudioOutputActive(bool active) {
#ifdef RC_HAS_IOS_AUDIO_RECOVERY
    rc_apple_audio_output_set_active(active);
#endif
}

static inline bool RCSupportsRuntimeConnectionMode(void) {
#ifdef RC_HAS_RUNTIME_CONNECTION_MODE
    return true;
#else
    return false;
#endif
}

#endif
