#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <sys.h>
#include <mach/mach.h>
typedef const void* CFTypeRef; typedef const struct A* CFArrayRef; typedef long CFIndex; typedef void* CFRunLoopRef; typedef void* CFRunLoopSourceRef; typedef const struct __CFString* CFStringRef; typedef void* CFMutableDictionaryRef;
extern CFStringRef kCFRunLoopDefaultMode;
CFIndex CFArrayGetCount(CFArrayRef); const void* CFArrayGetValueAtIndex(CFArrayRef,CFIndex); void CFRelease(CFTypeRef);
CFRunLoopRef CFRunLoopGetCurrent(void); void CFRunLoopAddSource(CFRunLoopRef,CFRunLoopSourceRef,CFStringRef); void CFRunLoopRun(void);
typedef uint32_t CGDirectDisplayID; typedef int CGError; enum{kCGErrorSuccess=0}; typedef struct CGPoint{double x,y;}CGPoint; typedef void* CGEventRef;
CGError CGGetOnlineDisplayList(uint32_t,CGDirectDisplayID*,uint32_t*); uint32_t CGDisplayIsBuiltin(CGDirectDisplayID);
CGEventRef CGEventCreate(void*); CGPoint CGEventGetLocation(CGEventRef);
enum{kCGEventSourceStateCombinedSessionState=0,kCGMouseButtonLeft=0}; bool CGEventSourceButtonState(int,int);
CGError CGWarpMouseCursorPosition(CGPoint); CGError CGAssociateMouseAndMouseCursorPosition(bool);
typedef mach_port_t io_object_t,io_iterator_t,io_service_t,io_connect_t; typedef void* IONotificationPortRef;
#define kIOFirstMatchNotification "IOServiceFirstMatch"
#define kIOMessageCanSystemSleep 0xe0000270u
#define kIOMessageSystemWillSleep 0xe0000280u
#define kIOMessageSystemHasPoweredOn 0xe0000300u
int IOAllowPowerChange(io_connect_t,long); io_object_t IOIteratorNext(io_iterator_t); int IOObjectRelease(io_object_t);
IONotificationPortRef IONotificationPortCreate(mach_port_t); CFRunLoopSourceRef IONotificationPortGetRunLoopSource(IONotificationPortRef);
CFMutableDictionaryRef IOServiceMatching(const char*);
int IOServiceAddMatchingNotification(IONotificationPortRef,const char*,CFMutableDictionaryRef,void(*)(void*,io_iterator_t),void*,io_iterator_t*);
io_connect_t IORegisterForSystemPower(void*,IONotificationPortRef*,void(*)(void*,io_service_t,natural_t,void*),io_object_t*);
