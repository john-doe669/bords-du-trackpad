#pragma once
#include <MacTypes.h>
 typedef UInt32 AudioObjectID;
typedef struct{UInt32 mSelector,mScope,mElement;} AudioObjectPropertyAddress;
Boolean AudioObjectHasProperty(AudioObjectID,const AudioObjectPropertyAddress*); OSStatus AudioObjectIsPropertySettable(AudioObjectID,const AudioObjectPropertyAddress*,Boolean*);
OSStatus AudioObjectGetPropertyData(AudioObjectID,const AudioObjectPropertyAddress*,UInt32,const void*,UInt32*,void*); OSStatus AudioObjectSetPropertyData(AudioObjectID,const AudioObjectPropertyAddress*,UInt32,const void*,UInt32,const void*);
OSStatus AudioObjectGetPropertyDataSize(AudioObjectID,const AudioObjectPropertyAddress*,UInt32,const void*,UInt32*);
