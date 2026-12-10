// Stands in for macOS CFNetwork: re-exports iOS's CFNetwork (linked with
// -reexport_framework CFNetwork) and adds the six proxy-dictionary keys iOS doesn't export,
// with macOS's values.
#include <CoreFoundation/CoreFoundation.h>

const CFStringRef kCFNetworkProxiesHTTPSEnable = CFSTR("HTTPSEnable");
const CFStringRef kCFNetworkProxiesHTTPSPort = CFSTR("HTTPSPort");
const CFStringRef kCFNetworkProxiesHTTPSProxy = CFSTR("HTTPSProxy");
const CFStringRef kCFNetworkProxiesSOCKSEnable = CFSTR("SOCKSEnable");
const CFStringRef kCFNetworkProxiesSOCKSPort = CFSTR("SOCKSPort");
const CFStringRef kCFNetworkProxiesSOCKSProxy = CFSTR("SOCKSProxy");
