// Stands in for macOS CoreServices: Soloist binds only these two Carbon calls from it, and
// iOS has neither.
#include <CoreFoundation/CoreFoundation.h>
#include <stdint.h>

typedef int16_t OSErr;
typedef int32_t OSStatus;
typedef uint32_t OSType;
typedef uint16_t UniChar_;

#define FOUR(a, b, c, d) (((OSType)(a) << 24) | ((OSType)(b) << 16) | ((OSType)(c) << 8) | (OSType)(d))

// Gestalt: what Soloist asks for is the OS version. Answer as the macOS it was built against
// (15.0); anything else is "unknown selector", Gestalt's normal answer.
OSErr Gestalt(OSType selector, int32_t *response) {
    if (!response) return -50; // paramErr
    switch (selector) {
    case FOUR('s', 'y', 's', '1'): *response = 15; return 0;
    case FOUR('s', 'y', 's', '2'): *response = 0; return 0;
    case FOUR('s', 'y', 's', '3'): *response = 0; return 0;
    case FOUR('s', 'y', 's', 'v'): *response = 0x10F0; return 0;
    default: return -5551; // gestaltUndefSelectorErr
    }
}

// UCCompareTextDefault through CFStringCompare, with the collation options that map.
OSStatus UCCompareTextDefault(uint32_t options, const UniChar_ *a, unsigned long alen,
                              const UniChar_ *b, unsigned long blen, unsigned char *equivalent,
                              int32_t *order) {
    CFStringRef sa = CFStringCreateWithCharactersNoCopy(NULL, a, (CFIndex)alen, kCFAllocatorNull);
    CFStringRef sb = CFStringCreateWithCharactersNoCopy(NULL, b, (CFIndex)blen, kCFAllocatorNull);
    if (!sa || !sb) {
        if (sa) CFRelease(sa);
        if (sb) CFRelease(sb);
        return -108; // memFullErr
    }
    CFStringCompareFlags flags = kCFCompareLocalized;
    if (options & 0x08) flags |= kCFCompareCaseInsensitive;      // kUCCollateCaseInsensitiveMask
    if (options & 0x10) flags |= kCFCompareDiacriticInsensitive; // kUCCollateDiacritInsensitiveMask
    if (options & 0x04) flags |= kCFCompareWidthInsensitive;     // kUCCollateWidthInsensitiveMask
    if (options & 0x20000) flags |= kCFCompareNumerically;       // kUCCollateDigitsAsNumberMask
    CFComparisonResult r = CFStringCompare(sa, sb, flags);
    CFRelease(sa);
    CFRelease(sb);
    if (order) *order = r == kCFCompareLessThan ? -1 : r == kCFCompareGreaterThan ? 1 : 0;
    if (equivalent) *equivalent = r == kCFCompareEqualTo;
    return 0;
}
