// Petite bibliothèque chargée par /usr/bin/perl : macOS ne donne la pochette du morceau
// en cours qu'à ses propres programmes. Écrit sur la sortie : titre, octet nul, image.
#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef void (*LireInfos)(dispatch_queue_t, void (^)(CFDictionaryRef));

__attribute__((visibility("default"))) void ecrire_pochette(void) {
    void *mr = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
    LireInfos lire = NULL;
    if (mr) *(void **)&lire = dlsym(mr, "MRMediaRemoteGetNowPlayingInfo");
    if (!lire) exit(3);
    __block int code = 4;
    dispatch_semaphore_t fini = dispatch_semaphore_create(0);
    lire(dispatch_get_global_queue(0, 0), ^(CFDictionaryRef d) {
        NSString *titre = [(NSDictionary *)d objectForKey:@"kMRMediaRemoteNowPlayingInfoTitle"];
        NSData *image = [(NSDictionary *)d objectForKey:@"kMRMediaRemoteNowPlayingInfoArtworkData"];
        if ([titre isKindOfClass:[NSString class]] && [image isKindOfClass:[NSData class]] && [image length] > 0) {
            const char *t = [titre UTF8String];
            fwrite(t, 1, strlen(t) + 1, stdout);
            fwrite([image bytes], 1, [image length], stdout);
            fflush(stdout);
            code = 0;
        }
        dispatch_semaphore_signal(fini);
    });
    dispatch_semaphore_wait(fini, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
    exit(code);
}
