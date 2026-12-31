#pragma once
#include <CoreAudio/CoreAudio.h>
typedef struct Ehk*EventHotKeyRef;typedef struct Ehc*EventHandlerCallRef;typedef struct Er*EventRef;typedef struct Et*EventTargetRef;typedef struct{UInt32 eventClass,eventKind;}EventTypeSpec;typedef struct{UInt32 signature,id;}EventHotKeyID;
enum{kEventClassKeyboard='keyb',kEventHotKeyPressed=5};
EventTargetRef GetApplicationEventTarget(void);OSStatus InstallEventHandler(EventTargetRef,OSStatus(*)(EventHandlerCallRef,EventRef,void*),unsigned long,const EventTypeSpec*,void*,void*);OSStatus RegisterEventHotKey(UInt32,UInt32,EventHotKeyID,EventTargetRef,UInt32,EventHotKeyRef*);OSStatus UnregisterEventHotKey(EventHotKeyRef);
