// Stands in for macOS Security: Soloist binds only SecTrustSetOptions from it, which iOS
// lacks. Leaving the options unset keeps trust evaluation at iOS's defaults, never looser.
#include <stdint.h>

typedef int32_t OSStatus;

OSStatus SecTrustSetOptions(void *trust, uint32_t options) {
    (void)trust;
    (void)options;
    return 0; // errSecSuccess
}
