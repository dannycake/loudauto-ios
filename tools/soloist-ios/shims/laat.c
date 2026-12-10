// Stands in for macOS AudioToolbox: re-exports iOS's AudioToolbox (linked with
// -reexport_framework AudioToolbox) and overrides two calls so Soloist's output unit exists on
// iOS. Soloist asks for the macOS output units (DefaultOutput / HALOutput / SystemOutput); iOS
// has RemoteIO instead, which renders the same way: Soloist's render callback feeds the hardware
// directly, and nothing here sees the audio. On RemoteIO, the macOS-only "which device" property
// is meaningless, so setting it succeeds as a no-op.
#include <AudioToolbox/AudioToolbox.h>
#include <dlfcn.h>
#include <stdio.h>

#define FOUR(a, b, c, d) (((OSType)(a) << 24) | ((OSType)(b) << 16) | ((OSType)(c) << 8) | (OSType)(d))

static void *real(const char *name) {
    static void *at;
    if (!at) at = dlopen("/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox", RTLD_LAZY | RTLD_NOLOAD);
    if (!at) at = dlopen("/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox", RTLD_LAZY);
    return at ? dlsym(at, name) : NULL;
}

AudioComponent AudioComponentFindNext(AudioComponent after, const AudioComponentDescription *desc) {
    static AudioComponent (*find)(AudioComponent, const AudioComponentDescription *);
    if (!find) find = real("AudioComponentFindNext");
    if (desc && desc->componentType == kAudioUnitType_Output &&
        (desc->componentSubType == FOUR('d', 'e', 'f', ' ') ||  // DefaultOutput
         desc->componentSubType == FOUR('a', 'h', 'a', 'l') ||  // HALOutput
         desc->componentSubType == FOUR('s', 'y', 's', ' '))) { // SystemOutput
        AudioComponentDescription io = *desc;
        io.componentSubType = kAudioUnitSubType_RemoteIO;
        io.componentManufacturer = kAudioUnitManufacturer_Apple;
        AudioComponent c = find(after, &io);
        OSType t = desc->componentSubType;
        char name[5] = {(char)(t >> 24), (char)(t >> 16), (char)(t >> 8), (char)t, 0};
        fprintf(stderr, "[laat] output unit '%s' -> RemoteIO (%s)\n", name, c ? "found" : "missing");
        return c;
    }
    return find(after, desc);
}

OSStatus AudioUnitSetProperty(AudioUnit unit, AudioUnitPropertyID id, AudioUnitScope scope,
                              AudioUnitElement element, const void *data, UInt32 size) {
    static OSStatus (*set)(AudioUnit, AudioUnitPropertyID, AudioUnitScope, AudioUnitElement, const void *, UInt32);
    if (!set) set = real("AudioUnitSetProperty");
    OSStatus err = set(unit, id, scope, element, data, size);
    if (err != noErr) {
        fprintf(stderr, "[laat] AudioUnitSetProperty(%u, scope %u, element %u) = %d%s\n", (unsigned)id,
                (unsigned)scope, (unsigned)element, (int)err,
                id == 2000 /* kAudioOutputUnitProperty_CurrentDevice */ ? " (macOS device choice: ignored)" : "");
        if (id == 2000) return noErr;
    }
    return err;
}
