#pragma once
#include <mock.h>
#include <sys.h>
#include <stddef.h>
#if __x86_64__
typedef signed char BOOL;
#else
typedef bool BOOL;
#endif
 
#define YES ((BOOL)1)
#define NO ((BOOL)0)
#define nil ((id)0)
typedef double CGFloat; typedef long NSInteger; typedef unsigned long NSUInteger; typedef double NSTimeInterval;
typedef struct CGSize{CGFloat width,height;}CGSize; typedef struct{CGPoint origin;CGSize size;}CGRect; typedef CGRect NSRect;
static inline CGRect CGRectMake(CGFloat x,CGFloat y,CGFloat w,CGFloat h){return (CGRect){{x,y},{w,h}};}
#define NSMakeRect CGRectMake
static inline CGSize CGSizeMake(CGFloat w,CGFloat h){return (CGSize){w,h};}
static inline CGFloat NSMinX(NSRect r){return r.origin.x;} static inline CGFloat NSMaxX(NSRect r){return r.origin.x+r.size.width;} static inline CGFloat NSMidY(NSRect r){return r.origin.y+r.size.height/2;}
typedef struct CGContext*CGContextRef; typedef struct CGColor*CGColorRef; typedef int CGLineCap; enum{kCGLineCapRound=1};
#define V(n,...) void n(CGContextRef,##__VA_ARGS__)
V(CGContextTranslateCTM,CGFloat,CGFloat);V(CGContextScaleCTM,CGFloat,CGFloat);V(CGContextMoveToPoint,CGFloat,CGFloat);V(CGContextAddLineToPoint,CGFloat,CGFloat);V(CGContextAddCurveToPoint,CGFloat,CGFloat,CGFloat,CGFloat,CGFloat,CGFloat);V(CGContextAddArcToPoint,CGFloat,CGFloat,CGFloat,CGFloat,CGFloat);
void CGContextClosePath(CGContextRef);void CGContextFillPath(CGContextRef);void CGContextStrokePath(CGContextRef);void CGContextClip(CGContextRef);void CGContextSaveGState(CGContextRef);void CGContextRestoreGState(CGContextRef);
V(CGContextFillRect,CGRect);V(CGContextFillEllipseInRect,CGRect);V(CGContextSetLineWidth,CGFloat);V(CGContextSetLineCap,CGLineCap);V(CGContextSetAlpha,CGFloat);V(CGContextSetShadowWithColor,CGSize,CGFloat,CGColorRef);V(CGContextSetRGBFillColor,CGFloat,CGFloat,CGFloat,CGFloat);V(CGContextSetRGBStrokeColor,CGFloat,CGFloat,CGFloat,CGFloat);
CGColorRef CGColorCreateGenericRGB(CGFloat,CGFloat,CGFloat,CGFloat);void CGColorRelease(CGColorRef);
double sin(double);double cos(double);double exp(double);double fmin(double,double);double fmax(double,double);float fminf(float,float);float fmaxf(float,float);
#define va 
typedef struct{unsigned long s;id __unsafe_unretained*i;unsigned long*m;unsigned long e[5];}NSFastEnumerationState;
@class NSString,NSTimer,NSColor,NSDictionary;
@protocol NSObject -(BOOL)respondsToSelector:(SEL)s; @end
__attribute__((objc_root_class)) @interface NSObject<NSObject>{Class isa;} +(id)alloc;-(id)init;-(id)retain;-(void)release;-(id)autorelease;+(void)cancelPreviousPerformRequestsWithTarget:(id)t;+(void)cancelPreviousPerformRequestsWithTarget:(id)t selector:(SEL)s object:(id)o;-(void)dealloc;-(BOOL)isKindOfClass:(Class)c;+(Class)class;-(void)performSelector:(SEL)s withObject:(id)o afterDelay:(NSTimeInterval)d;-(BOOL)respondsToSelector:(SEL)s;-(void)performSelectorOnMainThread:(SEL)s withObject:(id)o waitUntilDone:(BOOL)w;@end
@interface NSString:NSObject -(NSUInteger)length;-(BOOL)isEqualToString:(NSString*)s;-(BOOL)hasSuffix:(NSString*)s;-(BOOL)hasPrefix:(NSString*)s;-(NSString*)substringToIndex:(NSUInteger)i;-(const char*)UTF8String;@end
@interface NSConstantString:NSString{char*c;unsigned l;} @end
@interface NSException:NSObject @end
@interface NSNumber:NSObject -(float)floatValue;-(double)doubleValue;-(BOOL)boolValue;-(unsigned long long)unsignedLongLongValue;-(unsigned int)unsignedIntValue;@end
@interface NSArray:NSObject +(id)array;+(id)arrayWithObject:(id)o;+(id)arrayWithObjects:(id)o,...;-(NSUInteger)indexOfObject:(id)o;-(NSUInteger)count;-(id)objectAtIndex:(NSUInteger)i;-(NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState*)s objects:(id __unsafe_unretained[])b count:(NSUInteger)n;@end
@interface NSDictionary:NSObject +(id)dictionary;-(NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState*)s objects:(id __unsafe_unretained[])b count:(NSUInteger)n;-(id)objectForKey:(id)k;@end
@interface NSDate:NSObject +(NSTimeInterval)timeIntervalSinceReferenceDate;@end
@interface NSRunLoop:NSObject +(NSRunLoop*)currentRunLoop;-(void)addTimer:(NSTimer*)t forMode:(NSString*)m;@end
extern NSString*const NSRunLoopCommonModes;
@interface NSTimer:NSObject +(NSTimer*)timerWithTimeInterval:(NSTimeInterval)t target:(id)a selector:(SEL)s userInfo:(id)u repeats:(BOOL)r;-(void)invalidate;@end
typedef uint64_t NSActivityOptions; enum:uint64_t{NSActivityUserInitiatedAllowingIdleSystemSleep=0xEFFFFF};
@interface NSProcessInfo:NSObject +(NSProcessInfo*)processInfo;-(id)beginActivityWithOptions:(NSActivityOptions)o reason:(NSString*)r;@end
@interface NSColor:NSObject +(NSColor*)clearColor;@end
@interface NSGraphicsContext:NSObject +(NSGraphicsContext*)currentContext;-(CGContextRef)CGContext;@end
@interface NSScreen:NSObject +(NSArray*)screens;+(NSScreen*)mainScreen;-(NSDictionary*)deviceDescription;-(NSRect)frame;@end
@interface NSView:NSObject -(id)initWithFrame:(NSRect)r;-(void)setNeedsDisplay:(BOOL)b;-(void)drawRect:(NSRect)r;-(BOOL)isOpaque;@end
enum{NSWindowStyleMaskBorderless=0,NSWindowStyleMaskNonactivatingPanel=128,NSBackingStoreBuffered=2,NSPopUpMenuWindowLevel=101,NSWindowAnimationBehaviorNone=2,NSWindowCollectionBehaviorCanJoinAllSpaces=1,NSWindowCollectionBehaviorStationary=16,NSWindowCollectionBehaviorFullScreenAuxiliary=256,NSWindowCollectionBehaviorIgnoresCycle=64,NSApplicationActivationPolicyAccessory=1};
@interface NSPanel:NSObject -(id)initWithContentRect:(NSRect)r styleMask:(NSUInteger)m backing:(NSUInteger)b defer:(BOOL)d;-(void)setReleasedWhenClosed:(BOOL)b;-(void)setOpaque:(BOOL)b;-(void)setBackgroundColor:(NSColor*)c;-(void)setHasShadow:(BOOL)b;-(void)setIgnoresMouseEvents:(BOOL)b;-(void)setHidesOnDeactivate:(BOOL)b;-(void)setLevel:(NSInteger)l;-(void)setAnimationBehavior:(NSInteger)l;-(void)setCollectionBehavior:(NSUInteger)l;-(void)setContentView:(NSView*)v;-(void)setFrame:(NSRect)r display:(BOOL)b;-(void)orderFrontRegardless;-(void)close;-(BOOL)isOnActiveSpace;-(void)orderOut:(id)s;@end
@interface NSApplication:NSObject +(NSApplication*)sharedApplication;-(BOOL)setActivationPolicy:(NSInteger)p;-(void)run;@end
extern NSApplication*NSApp; Class NSClassFromString(NSString*);

typedef CGPoint NSPoint; typedef CGSize NSSize; typedef const struct CGImage*CGImageRef;
static inline NSPoint NSMakePoint(CGFloat x,CGFloat y){return (NSPoint){x,y};} static inline CGFloat NSMidX(NSRect r){return r.origin.x+r.size.width/2;} static inline CGFloat NSMinY(NSRect r){return r.origin.y;} static inline CGFloat NSMaxY(NSRect r){return r.origin.y+r.size.height;}
BOOL NSMouseInRect(NSPoint,NSRect,BOOL); void CGContextDrawImage(CGContextRef,CGRect,CGImageRef);
#undef MIN
#define MIN(a,b) ((a)<(b)?(a):(b))
double fabs(double);double hypot(double,double);long lround(double);
#define CFSTR(s) ((CFStringRef)__builtin___CFStringMakeConstantString("" s ""))
extern CFTypeRef CFPreferencesCopyAppValue(CFStringRef,CFStringRef); extern bool CFPreferencesAppSynchronize(CFStringRef);
enum{kCGEventSourceStateHIDSystemState=1,NSApplicationActivationPolicyRegular=0};
@interface NSURL:NSObject +(NSURL*)URLWithString:(NSString*)s;+(NSURL*)fileURLWithPath:(NSString*)s;-(NSString*)path;@end
@interface NSBundle:NSObject +(NSBundle*)bundleWithURL:(NSURL*)u;-(NSString*)bundleIdentifier;@end
@interface NSFileManager:NSObject +(NSFileManager*)defaultManager;-(BOOL)fileExistsAtPath:(NSString*)p;-(NSString*)displayNameAtPath:(NSString*)p;@end
@interface NSMutableArray:NSArray -(void)addObject:(id)o;@end
@interface NSMutableDictionary:NSDictionary -(void)setObject:(id)o forKey:(id)k;@end
@interface NSDictionary(x) +(id)dictionaryWithObjectsAndKeys:(id)o,...;@end
@interface NSRunningApplication:NSObject -(NSInteger)activationPolicy;-(NSURL*)bundleURL;-(NSString*)bundleIdentifier;@end
@interface NSImage:NSObject -(CGImageRef)CGImageForProposedRect:(NSRect*)r context:(id)c hints:(id)h;@end
@interface NSWorkspaceOpenConfiguration:NSObject +(id)configuration;@end
@interface NSWorkspace:NSObject +(NSWorkspace*)sharedWorkspace;-(NSArray*)runningApplications;-(NSRunningApplication*)frontmostApplication;-(NSImage*)iconForFile:(NSString*)p;-(void)openApplicationAtURL:(NSURL*)u configuration:(NSWorkspaceOpenConfiguration*)c completionHandler:(id)h;@end
@interface NSFont:NSObject +(NSFont*)systemFontOfSize:(CGFloat)s weight:(CGFloat)w;@end
extern const CGFloat NSFontWeightSemibold; extern NSString*const NSFontAttributeName;extern NSString*const NSForegroundColorAttributeName;
@interface NSColor(x) +(NSColor*)colorWithCalibratedWhite:(CGFloat)w alpha:(CGFloat)a;@end
@interface NSString(d) -(NSSize)sizeWithAttributes:(NSDictionary*)a;-(void)drawAtPoint:(NSPoint)p withAttributes:(NSDictionary*)a;@end
@interface NSEvent:NSObject +(NSPoint)mouseLocation;@end

int sscanf(const char*,const char*,...);double ceil(double);unsigned getuid(void);
#define NSNotFound 0x7fffffffffffffffL

extern const CGFloat NSFontWeightRegular; extern NSString*const NSParagraphStyleAttributeName;
NSString*NSHomeDirectory(void);SEL NSSelectorFromString(NSString*);
typedef struct{CGFloat top,left,bottom,right;}NSEdgeInsets; typedef struct CGColorSpace*CGColorSpaceRef;
CGColorSpaceRef CGColorSpaceCreateDeviceRGB(void);void CGColorSpaceRelease(CGColorSpaceRef);CGContextRef CGBitmapContextCreate(void*,size_t,size_t,size_t,size_t,CGColorSpaceRef,uint32_t);CGImageRef CGBitmapContextCreateImage(CGContextRef);void CGImageRelease(CGImageRef);void CGContextRelease(CGContextRef);void CGContextAddQuadCurveToPoint(CGContextRef,CGFloat,CGFloat,CGFloat,CGFloat);
static inline NSSize NSMakeSize(CGFloat a,CGFloat b){return (NSSize){a,b};}
enum{NSScreenSaverWindowLevel=1000,kCGImageAlphaPremultipliedLast=1,NSLineBreakByTruncatingTail=4,NSTextAlignmentLeft=0,NSTextAlignmentCenter=(TARGET_CPU_X86_64?2:1),NSHapticFeedbackPatternAlignment=1,NSHapticFeedbackPerformanceTimeNow=1,NSJSONReadingMutableContainers=1,NSJSONWritingPrettyPrinted=1,NSUTF8StringEncoding=4,NSBitmapImageFileTypePNG=4,NSModalResponseOK=1,NSWindowStyleMaskTitled=1,NSWindowStyleMaskClosable=2,NSWindowStyleMaskMiniaturizable=4,NSWindowStyleMaskResizable=8,NSNotificationSuspensionBehaviorDeliverImmediately=4};
typedef NSInteger NSModalResponse; @class NSData,NSError;
@interface NSString(y) +(id)stringWithFormat:(NSString*)f,...;+(id)stringWithUTF8String:(const char*)c;-(NSString*)stringByAppendingPathComponent:(NSString*)s;-(NSString*)stringByAppendingString:(NSString*)s;-(id)initWithData:(NSData*)d encoding:(NSUInteger)e;-(void)drawInRect:(NSRect)r withAttributes:(NSDictionary*)a;@end
@interface NSData:NSObject +(id)dataWithContentsOfFile:(NSString*)p;-(NSUInteger)length;-(NSString*)base64EncodedStringWithOptions:(NSUInteger)o;-(BOOL)writeToFile:(NSString*)p atomically:(BOOL)a;@end
@interface NSJSONSerialization:NSObject +(id)JSONObjectWithData:(NSData*)d options:(NSUInteger)o error:(NSError**)e;+(NSData*)dataWithJSONObject:(id)x options:(NSUInteger)o error:(NSError**)e;@end
@interface NSMutableSet:NSObject -(void)addObject:(id)o;-(BOOL)containsObject:(id)o;@end
@interface NSNull:NSObject +(id)null;@end
@interface NSMutableParagraphStyle:NSObject -(void)setLineBreakMode:(NSUInteger)m;-(void)setAlignment:(NSInteger)a;@end
@protocol NSHapticFeedbackPerformer -(void)performFeedbackPattern:(NSInteger)p performanceTime:(NSUInteger)t;@end
@interface NSHapticFeedbackManager:NSObject +(id<NSHapticFeedbackPerformer>)defaultPerformer;@end
@interface NSFileHandle:NSObject +(NSFileHandle*)fileHandleWithNullDevice;-(NSData*)readDataToEndOfFile;@end
@interface NSPipe:NSObject +(NSPipe*)pipe;-(NSFileHandle*)fileHandleForReading;@end
@interface NSTask:NSObject -(void)setExecutableURL:(NSURL*)u;-(void)setArguments:(NSArray*)a;-(void)setStandardOutput:(id)o;-(void)setStandardError:(id)o;-(void)setStandardInput:(id)o;-(BOOL)launchAndReturnError:(NSError**)e;-(void)waitUntilExit;-(int)terminationStatus;-(void)setEnvironment:(NSDictionary*)e;@end
@interface NSScreen(y) -(NSEdgeInsets)safeAreaInsets;@end
@interface NSNotification:NSObject -(NSDictionary*)userInfo;@end
@interface NSNotificationCenter:NSObject -(void)addObserver:(id)o selector:(SEL)s name:(NSString*)n object:(id)x;@end
@interface NSDistributedNotificationCenter:NSNotificationCenter +(NSDistributedNotificationCenter*)defaultCenter;-(void)addObserver:(id)o selector:(SEL)s name:(NSString*)n object:(NSString*)x suspensionBehavior:(NSUInteger)b;-(void)postNotificationName:(NSString*)n object:(NSString*)x userInfo:(NSDictionary*)u deliverImmediately:(BOOL)d;@end
@interface NSWorkspace(y) -(NSNotificationCenter*)notificationCenter;-(NSURL*)URLForApplicationWithBundleIdentifier:(NSString*)i;@end
extern NSString*const NSWorkspaceDidActivateApplicationNotification;extern NSString*const NSWorkspaceApplicationKey;
@interface NSBitmapImageRep:NSObject -(id)initWithCGImage:(CGImageRef)i;-(NSData*)representationUsingType:(NSUInteger)t properties:(NSDictionary*)p;@end
@protocol NSApplicationDelegate<NSObject> @end
@class NSMenu;
@interface NSMenuItem:NSObject -(void)setSubmenu:(NSMenu*)m;@end
@interface NSMenu:NSObject -(id)initWithTitle:(NSString*)t;-(NSMenuItem*)addItemWithTitle:(NSString*)t action:(SEL)a keyEquivalent:(NSString*)k;@end
@interface NSApplication(y) -(void)setMainMenu:(NSMenu*)m;-(void)setDelegate:(id<NSApplicationDelegate>)d;-(void)activateIgnoringOtherApps:(BOOL)b;@end
@interface NSWindow:NSObject -(id)initWithContentRect:(NSRect)r styleMask:(NSUInteger)m backing:(NSUInteger)b defer:(BOOL)d;-(void)setReleasedWhenClosed:(BOOL)b;-(void)setTitle:(NSString*)t;-(void)setContentMinSize:(NSSize)s;-(void)setContentView:(NSView*)v;-(void)center;-(void)makeKeyAndOrderFront:(id)s;@end
@interface NSOpenPanel:NSObject +(NSOpenPanel*)openPanel;-(void)setDirectoryURL:(NSURL*)u;-(void)setAllowsMultipleSelection:(BOOL)b;-(void)setMessage:(NSString*)m;-(void)setPrompt:(NSString*)m;-(void)setAllowedFileTypes:(NSArray*)a;-(void)beginSheetModalForWindow:(NSWindow*)w completionHandler:(void(^)(NSModalResponse))h;-(NSArray*)URLs;@end
@interface NSURL(y) -(NSURL*)URLByDeletingLastPathComponent;@end
@interface NSBundle(y) +(NSBundle*)mainBundle;-(NSURL*)URLForResource:(NSString*)n withExtension:(NSString*)e;@end
@interface NSFileManager(y) -(BOOL)createDirectoryAtPath:(NSString*)p withIntermediateDirectories:(BOOL)b attributes:(id)a error:(NSError**)e;@end
@interface WKUserContentController:NSObject -(void)addScriptMessageHandler:(id)h name:(NSString*)n;@end
@interface WKScriptMessage:NSObject -(id)body;@end
@protocol WKScriptMessageHandler<NSObject> -(void)userContentController:(WKUserContentController*)u didReceiveScriptMessage:(WKScriptMessage*)m;@end
@interface WKWebViewConfiguration:NSObject -(WKUserContentController*)userContentController;@end
@interface WKWebView:NSView -(id)initWithFrame:(NSRect)r configuration:(WKWebViewConfiguration*)c;-(void)evaluateJavaScript:(NSString*)s completionHandler:(void(^)(id,NSError*))h;-(id)loadFileURL:(NSURL*)u allowingReadAccessToURL:(NSURL*)v;@end
@interface NSMutableDictionary(y) @end

typedef struct{NSUInteger location,length;}NSRange; static inline NSRange NSMakeRange(NSUInteger a,NSUInteger b){return (NSRange){a,b};}

size_t CGImageGetWidth(CGImageRef);size_t CGImageGetHeight(CGImageRef);CGImageRef CGImageRetain(CGImageRef);void CGContextAddArc(CGContextRef,CGFloat,CGFloat,CGFloat,CGFloat,CGFloat,int);
void CFPreferencesSetAppValue(CFStringRef,CFTypeRef,CFStringRef); CFTypeRef IORegistryEntryCreateCFProperty(io_object_t,CFStringRef,const void*,uint32_t); int IOServiceGetMatchingServices(mach_port_t,const void*,io_iterator_t*);
@interface NSData(z) +(id)dataWithBytes:(const void*)b length:(NSUInteger)l;-(const void*)bytes;-(NSData*)subdataWithRange:(NSRange)r;@end
@interface NSNumber(z) +(NSNumber*)numberWithInt:(int)i;+(NSNumber*)numberWithBool:(BOOL)b;+(NSNumber*)numberWithDouble:(double)d;-(int)intValue;@end
@interface NSArray(z) -(NSArray*)arrayByAddingObjectsFromArray:(NSArray*)a;@end
@interface NSMutableArray(z) -(void)addObjectsFromArray:(NSArray*)a;@end
@interface NSString(z) -(NSArray*)componentsSeparatedByString:(NSString*)s;@end
@interface NSBitmapImageRep(z) +(NSBitmapImageRep*)imageRepWithData:(NSData*)d;-(CGImageRef)CGImage;@end
@interface NSSound:NSObject +(NSSound*)soundNamed:(NSString*)n;-(BOOL)play;-(BOOL)stop;@end

int usleep(unsigned);int rmdir(const char*);int chmod(const char*,unsigned short);
@interface NSObject(w) -(BOOL)isEqual:(id)o;@end
@interface NSString(w) -(const char*)fileSystemRepresentation;-(NSString*)stringByDeletingLastPathComponent;@end
@interface NSBundle(w) -(NSString*)pathForResource:(NSString*)n ofType:(NSString*)t;-(id)objectForInfoDictionaryKey:(NSString*)k;-(NSURL*)bundleURL;@end
@interface NSFileManager(w) -(BOOL)contentsEqualAtPath:(NSString*)a andPath:(NSString*)b;-(BOOL)removeItemAtPath:(NSString*)p error:(NSError**)e;@end
@interface NSDictionary(w) +(id)dictionaryWithContentsOfFile:(NSString*)p;+(id)dictionaryWithObject:(id)o forKey:(id)k;-(BOOL)writeToFile:(NSString*)p atomically:(BOOL)a;@end
@interface NSUserDefaults:NSObject +(NSUserDefaults*)standardUserDefaults;-(BOOL)boolForKey:(NSString*)k;-(void)setBool:(BOOL)b forKey:(NSString*)k;-(void)removeObjectForKey:(NSString*)k;@end
@interface NSWorkspace(w) -(void)recycleURLs:(NSArray*)u completionHandler:(void(^)(NSDictionary*,NSError*))h;@end
@interface NSNotification(w) -(id)object;@end

int strcasecmp(const char*,const char*);int isxdigit(int); int CFRunLoopRunInMode(CFStringRef,double,bool); enum{NSTaskTerminationReasonExit=1};
@interface NSTask(v) -(NSInteger)terminationReason;@end
@interface NSBundle(v) -(NSString*)executablePath;@end
@interface NSString(v) -(NSString*)uppercaseString;-(NSString*)stringByReplacingOccurrencesOfString:(NSString*)a withString:(NSString*)b;@end

#define RTLD_DEFAULT ((void*)-2)
typedef unsigned short CGKeyCode; typedef uint64_t CGEventFlags; typedef const struct AXE*AXUIElementRef; typedef const struct AXV*AXValueRef; typedef int AXError; typedef int IOReturn; typedef const struct CFA*CFAllocatorRef; typedef uint32_t IOPMAssertionID;
enum{kAXErrorSuccess=0,kAXValueCGPointType=1,kAXValueCGSizeType=2,kCGHIDEventTap=0,kCGBlendModeSourceIn=18,NSApplicationActivateAllWindows=1,NSOrderedAscending=-1,NSDateFormatterShortStyle=1,NSDateFormatterMediumStyle=2};
enum:uint64_t{kCGEventFlagMaskShift=0x20000,kCGEventFlagMaskControl=0x40000,kCGEventFlagMaskCommand=0x100000,kCGEventFlagMaskNumericPad=0x200000,kCGEventFlagMaskSecondaryFn=0x800000};
extern CFStringRef const kAXTrustedCheckOptionPrompt; extern CFTypeRef const kCFBooleanTrue,kCFBooleanFalse; extern NSString*const NSPasteboardTypeString; extern const CGFloat NSFontWeightMedium;
typedef const void*CFDictionaryRef; bool AXIsProcessTrustedWithOptions(const void*);
CGEventRef CGEventCreateKeyboardEvent(void*,CGKeyCode,bool);void CGEventSetFlags(CGEventRef,CGEventFlags);void CGEventPost(int,CGEventRef);
AXError AXUIElementCopyAttributeValue(AXUIElementRef,CFStringRef,CFTypeRef*);AXUIElementRef AXUIElementCreateApplication(int);AXError AXUIElementSetMessagingTimeout(AXUIElementRef,float);AXError AXUIElementSetAttributeValue(AXUIElementRef,CFStringRef,CFTypeRef);AXError AXUIElementPerformAction(AXUIElementRef,CFStringRef);bool AXValueGetValue(AXValueRef,int,void*);AXValueRef AXValueCreate(int,const void*);
double round(double);long lroundf(float);CFTypeRef CFRetain(CFTypeRef);void CGContextSetBlendMode(CGContextRef,int);bool CGPreflightScreenCaptureAccess(void);bool CGRequestScreenCaptureAccess(void);
 
CFTypeRef IOPSCopyPowerSourcesInfo(void);CFArrayRef IOPSCopyPowerSourcesList(CFTypeRef);const void*IOPSGetPowerSourceDescription(CFTypeRef,CFTypeRef);int IOPMAssertionCreateWithName(CFStringRef,uint32_t,CFStringRef,IOPMAssertionID*);int IOPMAssertionRelease(IOPMAssertionID);
#define NSMakePointQ
@interface NSCharacterSet:NSObject +(id)whitespaceAndNewlineCharacterSet;+(id)newlineCharacterSet;+(id)alphanumericCharacterSet;@end
@interface NSString(q) -(NSString*)stringByTrimmingCharactersInSet:(NSCharacterSet*)c;-(NSArray*)componentsSeparatedByCharactersInSet:(NSCharacterSet*)c;-(NSRange)rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)i;-(NSString*)lowercaseString;-(NSInteger)compare:(NSString*)s;-(NSString*)stringByAddingPercentEncodingWithAllowedCharacters:(NSCharacterSet*)c;@end
@interface NSArray(q) -(NSString*)componentsJoinedByString:(NSString*)s;-(id)firstObject;@end
@interface NSMutableArray(q) -(void)removeAllObjects;-(void)removeObject:(id)o;-(void)insertObject:(id)o atIndex:(NSUInteger)i;-(void)removeLastObject;@end
@interface NSDictionary(q) -(NSArray*)allKeys;@end
@interface NSMutableDictionary(q) -(void)removeObjectForKey:(id)k;@end
@interface NSDate(q) +(NSDate*)date;+(NSDate*)dateWithTimeIntervalSinceNow:(double)t;+(NSDate*)dateWithTimeIntervalSinceReferenceDate:(double)t;-(double)timeIntervalSinceNow;-(double)timeIntervalSinceReferenceDate;-(NSDate*)dateByAddingTimeInterval:(double)t;-(NSInteger)compare:(NSDate*)d;@end
@interface NSLocale:NSObject -(id)initWithLocaleIdentifier:(NSString*)s;@end
@interface NSDateFormatter:NSObject -(void)setDateFormat:(NSString*)f;-(NSString*)stringFromDate:(NSDate*)d;-(void)setLocale:(NSLocale*)l;-(void)setDoesRelativeDateFormatting:(BOOL)b;-(void)setDateStyle:(NSUInteger)s;-(void)setTimeStyle:(NSUInteger)s;@end
@interface NSImageSymbolConfiguration:NSObject +(id)configurationWithPointSize:(CGFloat)p weight:(CGFloat)w;@end
@interface NSImage(q) +(NSImage*)imageWithSystemSymbolName:(NSString*)n accessibilityDescription:(NSString*)d;-(NSImage*)imageWithSymbolConfiguration:(NSImageSymbolConfiguration*)c;-(NSSize)size;-(void)drawInRect:(NSRect)r;-(id)initWithContentsOfFile:(NSString*)f;@end
@interface NSGraphicsContext(q) +(void)saveGraphicsState;+(void)restoreGraphicsState;+(void)setCurrentContext:(NSGraphicsContext*)c;+(NSGraphicsContext*)graphicsContextWithCGContext:(CGContextRef)g flipped:(BOOL)b;@end
@interface NSRunningApplication(q) -(int)processIdentifier;-(BOOL)activateWithOptions:(NSUInteger)o;-(NSString*)localizedName;@end
@interface NSScreen(q) -(NSRect)visibleFrame;@end
@interface NSPasteboard:NSObject +(NSPasteboard*)generalPasteboard;-(NSInteger)changeCount;-(NSArray*)types;-(NSString*)stringForType:(NSString*)t;-(NSInteger)clearContents;-(BOOL)setString:(NSString*)s forType:(NSString*)t;-(BOOL)writeObjects:(NSArray*)a;@end
@interface NSTimer(q) +(NSTimer*)scheduledTimerWithTimeInterval:(double)t target:(id)a selector:(SEL)s userInfo:(id)u repeats:(BOOL)r;@end
@interface NSData(q) +(NSData*)dataWithContentsOfURL:(NSURL*)u;@end
@interface NSWorkspace(q) -(BOOL)openURL:(NSURL*)u;@end
@interface NSFileManager(q) -(NSArray*)subpathsAtPath:(NSString*)p;-(BOOL)fileExistsAtPath:(NSString*)p isDirectory:(BOOL*)d;@end
@interface NSSavePanel:NSObject +(NSSavePanel*)savePanel;-(void)setNameFieldStringValue:(NSString*)s;-(NSURL*)URL;-(void)beginSheetModalForWindow:(NSWindow*)w completionHandler:(void(^)(NSModalResponse))h;@end
@interface NSOpenPanel(q) -(NSURL*)URL;@end
