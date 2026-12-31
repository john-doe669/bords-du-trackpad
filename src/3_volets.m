/* ======================== Musique ======================== */
/* Depuis macOS 15.4, seuls les programmes d'Apple peuvent lire le morceau en cours :
   on passe donc par osascript, qui l'est. */

static NSString *const SCRIPT_MUSIQUE = @
"function run(args) {\n"
"  const lot = $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework');\n"
"  lot.load;\n"
"  const R = $.NSClassFromString('MRNowPlayingRequest');\n"
"  function lire() {\n"
"    const r = { app: null, joue: false };\n"
"    const chemin = R.localNowPlayingPlayerPath;\n"
"    if (!chemin || chemin.isNil() || chemin.client.isNil()) return r;\n"
"    const ident = chemin.client.bundleIdentifier, parent = chemin.client.parentApplicationBundleIdentifier;\n"
"    if (parent && !parent.isNil()) r.app = ObjC.unwrap(parent);\n"
"    else if (ident && !ident.isNil()) r.app = ObjC.unwrap(ident);\n"
"    r.joue = R.localIsPlaying === true;\n"
"    const m = R.localNowPlayingItem;\n"
"    if (!m || m.isNil() || m.nowPlayingInfo.isNil()) return r;\n"
"    const val = c => { const v = m.nowPlayingInfo.objectForKey('kMRMediaRemoteNowPlayingInfo' + c); return v.isNil() ? null : v; };\n"
"    const t = val('Title'), a = val('Artist'), d = val('Duration'), e = val('ElapsedTime'), h = val('Timestamp');\n"
"    if (t) r.titre = String(ObjC.unwrap(t));\n"
"    if (a) r.artiste = String(ObjC.unwrap(a));\n"
"    const q = val('PlaybackRate');\n"
"    if (q) r.vitesse = Number(ObjC.unwrap(q));\n"
"    if (d) r.duree = Number(ObjC.unwrap(d));\n"
"    if (e) r.ecoule = Number(ObjC.unwrap(e)) + (r.joue && h ? -h.timeIntervalSinceNow : 0);\n"
"    return r;\n"
"  }\n"
"  if (args[0] === 'aller' && lire().app !== null) {\n"
"    ObjC.bindFunction('MRMediaRemoteSetElapsedTime', ['void', ['double']]);\n"
"    $.MRMediaRemoteSetElapsedTime(Number(args[1]));\n"
"    $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.3));\n"
"  }\n"
"  if (args[0] === 'vitesse' && lire().app !== null) {\n" /* 19 = changer la vitesse ; toutes les apps ne l'acceptent pas */
"    const v = Number(args[1]);\n"
"    ObjC.bindFunction('MRMediaRemoteSendCommand', ['bool', ['int', 'id']]);\n"
"    $.MRMediaRemoteSendCommand(19, $({ kMRMediaRemoteOptionPlaybackRate: v }));\n"
"    for (let i = 0; i < 10 && lire().vitesse !== v; i++) $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.1));\n"
"    if (lire().vitesse !== v && Number.isInteger(v)) {\n"
"      ObjC.bindFunction('MRMediaRemoteSetPlaybackSpeed', ['void', ['int']]);\n"
"      $.MRMediaRemoteSetPlaybackSpeed(v);\n"
"      for (let i = 0; i < 8 && lire().vitesse !== v; i++) $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.1));\n"
"    }\n"
"  }\n"
"  const attendre = s => $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(s));\n"
"  const ordre = { lecture: 0, pause: 1, suivant: 4, precedent: 5 }[args[0]];\n"
"  if (ordre !== undefined) {\n"
"    const avant = lire();\n"
"    if (avant.app === null) return JSON.stringify(avant);\n" /* sinon macOS ouvrirait Musique */
"    ObjC.bindFunction('MRMediaRemoteSendCommand', ['bool', ['int', 'id']]);\n"
"    $.MRMediaRemoteSendCommand(ordre, $());\n"
"    for (let i = 0; i < 12; i++) {\n"
"      attendre(0.1);\n"
"      const m = lire();\n"
"      if (ordre > 1 ? m.titre !== avant.titre : m.joue === (ordre === 0)) break;\n"
"    }\n"
"  }\n"
"  return JSON.stringify(lire());\n"
"}\n";

/* Lance un outil du système (hors du thread principal) ; renvoie ce qu'il écrit, ou nil. */
static NSData *lancer(NSString *outil, NSArray *args, NSDictionary *env) {
    @try {
        NSTask *t = [[[NSTask alloc] init] autorelease];
        NSPipe *sortie = [NSPipe pipe];
        [t setExecutableURL:[NSURL fileURLWithPath:outil]];
        [t setArguments:args];
        if (env) [t setEnvironment:env];
        [t setStandardOutput:sortie];
        [t setStandardError:[NSFileHandle fileHandleWithNullDevice]];
        [t setStandardInput:[NSFileHandle fileHandleWithNullDevice]];
        if (![t launchAndReturnError:NULL]) return nil;
        NSData *d = [[sortie fileHandleForReading] readDataToEndOfFile];
        [t waitUntilExit];
        return [t terminationStatus] == 0 ? d : nil;
    } @catch (NSException *e) {
        return nil;
    }
}

/* ordre : lire, suivant, precedent, pause, lecture, ou aller + position en secondes. */
static NSDictionary *interrogerMusique(NSArray *ordre) {
    NSArray *args = [[NSArray arrayWithObjects:@"-l", @"JavaScript", @"-e", SCRIPT_MUSIQUE, nil] arrayByAddingObjectsFromArray:ordre];
    NSData *d = lancer(@"/usr/bin/osascript", args, nil);
    id r = [d length] ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    return [r isKindOfClass:[NSDictionary class]] ? r : nil;
}

/* La pochette, elle, n'est donnée qu'à un programme d'Apple par une autre porte : perl,
   qui charge notre petite bibliothèque pochette.dylib. Celle-ci écrit le titre du morceau,
   un octet nul, puis l'image. Renvoie nil si l'image n'est pas (encore) là. */
static NSData *lirePochette(NSString *titre) {
    NSString *lib = [dossierApp() stringByAppendingPathComponent:@"pochette.dylib"];
    if (![titre length] || ![[NSFileManager defaultManager] fileExistsAtPath:lib]) return nil;
    NSString *perl = @"require DynaLoader; my $l = DynaLoader::dl_load_file($ARGV[0], 0) or exit 1;"
                      " my $s = DynaLoader::dl_find_symbol($l, 'ecrire_pochette') or exit 2;"
                      " DynaLoader::dl_install_xsub('main::p', $s); &main::p();";
    NSData *d = lancer(@"/usr/bin/perl", [NSArray arrayWithObjects:@"-e", perl, lib, nil], nil);
    const char *o = [d bytes], *attendu = [titre UTF8String];
    size_t n = strlen(attendu) + 1;
    if ([d length] <= n || memcmp(o, attendu, n) != 0) return nil; /* image d'un autre morceau */
    return [d subdataWithRange:NSMakeRange(n, [d length] - n)];
}

static NSData *telecharger(NSString *adresse) { /* hors du thread principal */
    return [NSData dataWithContentsOfURL:[NSURL URLWithString:adresse]];
}
@protocol PressePapiers
- (NSInteger)accessBehavior; /* macOS 15.4 et suivants */
@end

/* ======================== Outils ======================== */

/* Symbole d'Apple (SF Symbols) dessiné en blanc, prêt à poser sur une tuile. */
static CGImageRef symbole(NSString *nom) {
    static NSMutableDictionary *cache = nil;
    if (!cache) cache = [[NSMutableDictionary alloc] init];
    id image = [cache objectForKey:nom];
    if (image) return (CGImageRef)image;
    NSImage *s = [NSImage imageWithSystemSymbolName:nom accessibilityDescription:nil];
    s = [s imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:64 weight:NSFontWeightMedium]];
    if (!s) return NULL;
    CGColorSpaceRef rvb = CGColorSpaceCreateDeviceRGB();
    CGContextRef g = CGBitmapContextCreate(NULL, 96, 96, 8, 0, rvb, (uint32_t)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rvb);
    if (!g) return NULL;
    CGFloat l = [s size].width, h = [s size].height, k = 92 / fmax(1, fmax(l, h));
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:g flipped:NO]];
    [s drawInRect:NSMakeRect(48 - l * k / 2, 48 - h * k / 2, l * k, h * k)];
    [NSGraphicsContext restoreGraphicsState];
    CGContextSetBlendMode(g, kCGBlendModeSourceIn);
    CGContextSetRGBFillColor(g, 1, 1, 1, 1);
    CGContextFillRect(g, CGRectMake(0, 0, 96, 96));
    CGImageRef i = CGBitmapContextCreateImage(g);
    CGContextRelease(g);
    if (!i) return NULL;
    [cache setObject:(id)i forKey:nom];
    CGImageRelease(i); /* gardée par le cache */
    return i;
}

/* Fichier d'une langue simple : { clé: valeur } en JSON. */
static NSMutableDictionary *lireJSON(NSString *chemin) {
    NSData *d = [NSData dataWithContentsOfFile:chemin];
    id r = d ? [NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingMutableContainers error:NULL] : nil;
    return [r isKindOfClass:[NSMutableDictionary class]] ? r : nil;
}
static bool ecrireJSON(id valeur, NSString *chemin) {
    NSData *d = valeur ? [NSJSONSerialization dataWithJSONObject:valeur options:NSJSONWritingPrettyPrinted error:NULL] : nil;
    return d && [d writeToFile:chemin atomically:YES];
}

/* ---- autorisation Accessibilité : fenêtres et touches simulées ---- */

static bool besoinAcces(int f) {
    return f == F_FENETRES || f == F_RANGER || f == F_BUREAUX || f == F_ONGLETS || f == F_ZOOM || f == F_COPIES;
}
static bool accesAccorde(bool demander) {
    NSDictionary *o = [NSDictionary dictionaryWithObject:[NSNumber numberWithBool:demander] forKey:(id)kAXTrustedCheckOptionPrompt];
    return AXIsProcessTrustedWithOptions((CFDictionaryRef)o);
}

enum { T_V = 9, T_TAB = 48, T_PLUS = 69, T_MOINS = 78, T_GAUCHE = 123, T_DROITE = 124 }; /* pavé numérique pour + et - : pareil sur tous les claviers */

static void taper(int touche, CGEventFlags avec) {
    if (modeTest) return;
    if (touche == T_GAUCHE || touche == T_DROITE) avec |= kCGEventFlagMaskSecondaryFn | kCGEventFlagMaskNumericPad; /* sans ça, macOS ignore Ctrl + flèche */
    for (int bas = 1; bas >= 0; bas--) {
        CGEventRef e = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)touche, bas);
        if (!e) return;
        CGEventSetFlags(e, avec);
        CGEventPost(kCGHIDEventTap, e);
        CFRelease(e);
    }
}

static id lireAX(AXUIElementRef e, NSString *quoi) {
    CFTypeRef v = NULL;
    if (!e || AXUIElementCopyAttributeValue(e, (CFStringRef)quoi, &v) != kAXErrorSuccess) return nil;
    return [(id)v autorelease];
}
static AXUIElementRef appAX(NSRunningApplication *app) {
    if (!app) return NULL;
    AXUIElementRef a = AXUIElementCreateApplication([app processIdentifier]);
    if (a) AXUIElementSetMessagingTimeout(a, 0.5); /* une app figée ne doit pas nous bloquer */
    return (AXUIElementRef)[(id)a autorelease];
}

static void activerFenetre(id fenetre, NSRunningApplication *app) {
    AXUIElementRef f = (AXUIElementRef)fenetre;
    if ([lireAX(f, @"AXMinimized") boolValue]) AXUIElementSetAttributeValue(f, CFSTR("AXMinimized"), kCFBooleanFalse);
    AXUIElementSetAttributeValue(f, CFSTR("AXMain"), kCFBooleanTrue);
    AXUIElementPerformAction(f, CFSTR("AXRaise"));
    [app activateWithOptions:NSApplicationActivateAllWindows];
}

/* Place la fenêtre de l'app dans une part de l'écran où elle se trouve (x, y depuis le haut). */
static bool rangerFenetre(NSRunningApplication *app, CGRect part) {
    AXUIElementRef f = (AXUIElementRef)lireAX(appAX(app), @"AXFocusedWindow");
    NSArray *ecrans = [NSScreen screens];
    if (!f || [ecrans count] == 0) return false;
    CGPoint o = { 0, 0 };
    CGSize t = { 0, 0 };
    id vo = lireAX(f, @"AXPosition"), vt = lireAX(f, @"AXSize");
    if (vo) AXValueGetValue((AXValueRef)vo, kAXValueCGPointType, &o);
    if (vt) AXValueGetValue((AXValueRef)vt, kAXValueCGSizeType, &t);
    CGFloat haut = NSMaxY([[ecrans objectAtIndex:0] frame]);
    NSPoint centre = NSMakePoint(o.x + t.width / 2, haut - o.y - t.height / 2);
    NSScreen *ecran = [ecrans objectAtIndex:0];
    for (NSScreen *s in ecrans)
        if (NSMouseInRect(centre, [s frame], NO)) ecran = s;
    NSRect v = [ecran visibleFrame];
    t = CGSizeMake(round(v.size.width * part.size.width), round(v.size.height * part.size.height));
    o.x = round(v.origin.x + v.size.width * part.origin.x);
    o.y = round(haut - NSMaxY(v) + v.size.height * part.origin.y);
    AXValueRef p = AXValueCreate(kAXValueCGPointType, &o), d = AXValueCreate(kAXValueCGSizeType, &t);
    /* Taille, place, taille : certaines apps limitent la taille selon l'endroit où elles sont. */
    AXUIElementSetAttributeValue(f, CFSTR("AXSize"), d);
    AXError e = AXUIElementSetAttributeValue(f, CFSTR("AXPosition"), p);
    AXUIElementSetAttributeValue(f, CFSTR("AXSize"), d);
    CFRelease(p);
    CFRelease(d);
    return e == kAXErrorSuccess;
}

/* ---- dernières copies : texte seulement, en mémoire, jamais sur le disque ---- */

@interface Copies : NSObject {
@public
    NSMutableArray *textes;
    bool refuse; /* réglage « Coller depuis d'autres apps » de macOS */
@private
    NSTimer *horloge;
    NSInteger compte;
}
- (void)activer:(bool)oui;
@end

@implementation Copies
- (void)activer:(bool)oui {
    if (oui == (horloge != nil)) return;
    if (!textes) textes = [[NSMutableArray alloc] init];
    if (!oui) {
        [horloge invalidate];
        [horloge release];
        horloge = nil;
        [textes removeAllObjects];
        return;
    }
    compte = -1;
    horloge = [[NSTimer scheduledTimerWithTimeInterval:0.6 target:self selector:@selector(regarder:) userInfo:nil repeats:YES] retain];
}
- (void)regarder:(NSTimer *)t {
    (void)t;
    NSPasteboard *p = [NSPasteboard generalPasteboard];
    if ([p changeCount] == compte) return;
    compte = [p changeCount];
    /* 1 = macOS demanderait à chaque copie, 3 = refusé : on ne lit rien. */
    if ([p respondsToSelector:@selector(accessBehavior)]) {
        NSInteger droit = [(id<PressePapiers>)p accessBehavior];
        refuse = droit == 1 || droit == 3;
        if (refuse) return;
    }
    /* Mots de passe : les gestionnaires marquent leurs copies, on les ignore. */
    for (NSString *type in [p types])
        if ([type isEqualToString:@"org.nspasteboard.ConcealedType"] || [type isEqualToString:@"org.nspasteboard.TransientType"] ||
            [type isEqualToString:@"org.nspasteboard.AutoGeneratedType"] || [type hasPrefix:@"com.agilebits."]) return;
    NSString *s = [p stringForType:NSPasteboardTypeString];
    if ([[s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] == 0 || [s length] > 100000) return;
    [textes removeObject:s];
    [textes insertObject:s atIndex:0];
    if ([textes count] > 20) [textes removeLastObject];
}
@end
static Copies *copies = nil;

static NSString *resume(NSString *s) { /* une ligne, pour l'affichage */
    s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([s length] > 80) s = [s substringToIndex:[s rangeOfComposedCharacterSequenceAtIndex:80].location];
    return [[s componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
}

/* ---- mode sombre ---- */

static bool (*LireSombre)(void);
static void (*MettreSombre)(bool);
static bool trouverTheme(void) {
    void *sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW);
    if (!sl) return false;
    *(void **)&LireSombre = dlsym(sl, "SLSGetAppearanceThemeLegacy");
    *(void **)&MettreSombre = dlsym(sl, "SLSSetAppearanceThemeLegacy");
    return LireSombre && MettreSombre;
}

/* ---- captures d'écran ---- */

enum { C_ZONE, C_FENETRE, C_ECRAN, C_BARRE };

/* Hors du thread principal. Renvoie le fichier créé, ou nil (annulé). */
static NSString *capturer(int quoi) {
    NSString *dossier = [NSHomeDirectory() stringByAppendingPathComponent:@"Pictures/Captures"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dossier withIntermediateDirectories:YES attributes:nil error:NULL];
    NSDateFormatter *f = [[[NSDateFormatter alloc] init] autorelease];
    [f setDateFormat:@"yyyy-MM-dd HH.mm.ss"];
    NSString *chemin = [dossier stringByAppendingPathComponent:[NSString stringWithFormat:@"Capture %@.png", [f stringFromDate:[NSDate date]]]];
    NSArray *args = quoi == C_ZONE ? [NSArray arrayWithObjects:@"-i", chemin, nil]
                  : quoi == C_FENETRE ? [NSArray arrayWithObjects:@"-i", @"-W", chemin, nil] : [NSArray arrayWithObject:chemin];
    lancer(@"/usr/sbin/screencapture", args, nil);
    return [[NSFileManager defaultManager] fileExistsAtPath:chemin] ? chemin : nil;
}

/* ---- luminosité d'un écran externe ---- */

typedef CFTypeRef ServiceAV;
static ServiceAV (*CreerServiceAV)(CFAllocatorRef, io_service_t);
static IOReturn (*LireI2C)(ServiceAV, uint32_t, uint32_t, void *, uint32_t);
static IOReturn (*EcrireI2C)(ServiceAV, uint32_t, uint32_t, void *, uint32_t);
static ServiceAV ecranDDC = NULL;       /* écran d'une autre marque, commandé par son câble */
static CGDirectDisplayID ecranApple = 0; /* écran Apple : même chemin que l'écran intégré */
static int maxDDC = 100;

/* Message DDC/CI : longueur, ordre, données, puis somme de contrôle. */
static void sceller(uint8_t *m, int n) {
    m[n] = 0x6E ^ 0x51;
    for (int i = 0; i < n; i++) m[n] ^= m[i];
}
static bool lireDDC(ServiceAV s, int *valeur, int *maxi) {
    for (int essai = 0; essai < 3; essai++) {
        uint8_t m[4] = { 0x82, 0x01, 0x10 }, r[12] = { 0 };
        sceller(m, 3);
        if (EcrireI2C(s, 0x37, 0x51, m, 4) != 0) return false;
        usleep(50000);
        if (LireI2C(s, 0x37, 0x51, r, 12) != 0) continue;
        if (r[2] != 0x02 || r[3] != 0 || r[4] != 0x10) continue; /* réponse vide, refus ou autre réglage */
        *maxi = r[6] << 8 | r[7];
        *valeur = r[8] << 8 | r[9];
        if (*maxi > 0) return true;
    }
    return false;
}
static void ecrireDDC(ServiceAV s, int valeur) {
    uint8_t m[6] = { 0x84, 0x03, 0x10, (uint8_t)(valeur >> 8), (uint8_t)(valeur & 255) };
    sceller(m, 5);
    for (int i = 0; i < 2; i++) { usleep(10000); EcrireI2C(s, 0x37, 0x51, m, 6); }
}

static bool lireExterne(float *niveau) {
    CGDirectDisplayID ids[16];
    uint32_t n = 0;
    ecranApple = 0;
    if (ecranDDC) { CFRelease(ecranDDC); ecranDDC = NULL; }
    if (CGGetOnlineDisplayList(16, ids, &n) != kCGErrorSuccess) return false;
    for (uint32_t i = 0; i < n; i++)
        if (!CGDisplayIsBuiltin(ids[i]) && LireLum(ids[i], niveau) == 0) { ecranApple = ids[i]; return true; }
    *(void **)&CreerServiceAV = dlsym(RTLD_DEFAULT, "IOAVServiceCreateWithService");
    *(void **)&LireI2C = dlsym(RTLD_DEFAULT, "IOAVServiceReadI2C");
    *(void **)&EcrireI2C = dlsym(RTLD_DEFAULT, "IOAVServiceWriteI2C");
    if (!CreerServiceAV || !LireI2C || !EcrireI2C) return false; /* Mac Intel */
    io_iterator_t it;
    if (IOServiceGetMatchingServices(MACH_PORT_NULL, IOServiceMatching("DCPAVServiceProxy"), &it) != KERN_SUCCESS) return false;
    io_object_t o;
    while ((o = IOIteratorNext(it))) {
        id ou = [(id)IORegistryEntryCreateCFProperty(o, CFSTR("Location"), NULL, 0) autorelease];
        int v;
        if (!ecranDDC && [ou isKindOfClass:[NSString class]] && [ou isEqualToString:@"External"]) {
            ServiceAV s = CreerServiceAV(NULL, o);
            if (s && lireDDC(s, &v, &maxDDC)) { ecranDDC = s; *niveau = fminf(1, (float)v / maxDDC); }
            else if (s) CFRelease(s);
        }
        IOObjectRelease(o);
    }
    IOObjectRelease(it);
    return ecranDDC != NULL;
}
/* L'écran répond lentement : une file à part, et on saute les valeurs déjà dépassées. */
static float externeVoulu;
static bool externeEnCours = false;
static void ecrireExterne(float niveau) {
    if (ecranApple) { EcrireLum(ecranApple, niveau); return; }
    if (!ecranDDC) return;
    externeVoulu = niveau;
    if (externeEnCours) return;
    externeEnCours = true;
    ServiceAV s = CFRetain(ecranDDC);
    int maxi = maxDDC;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        float fait = -1;
        for (;;) {
            __block float v;
            __block bool fini = false;
            float dernier = fait;
            dispatch_sync(dispatch_get_main_queue(), ^{ v = externeVoulu; if (v == dernier) { externeEnCours = false; fini = true; } });
            if (fini) break;
            ecrireDDC(s, (int)lroundf(v * maxi));
            fait = v;
        }
        CFRelease(s);
    });
}

/* ---- infos : batteries, prochain rendez-vous, météo ---- */

static NSDictionary *fiche(NSString *titre, NSString *detail, NSString *symb, NSString *ouvrir) {
    return [NSDictionary dictionaryWithObjectsAndKeys:titre, @"titre", detail, @"detail", symb, @"symbole", ouvrir, @"ouvrir", nil];
}

static NSDictionary *ficheBatterie(void) {
    CFTypeRef etat = IOPSCopyPowerSourcesInfo();
    NSDictionary *r = nil;
    NSArray *sources = etat ? [(id)IOPSCopyPowerSourcesList(etat) autorelease] : nil;
    for (id s in sources) {
        NSDictionary *d = (NSDictionary *)IOPSGetPowerSourceDescription(etat, (CFTypeRef)s);
        if (![objet(d, @"Type", [NSString class]) isEqualToString:@"InternalBattery"]) continue;
        int niveau = [objet(d, @"Current Capacity", [NSNumber class]) intValue];
        bool secteur = [objet(d, @"Power Source State", [NSString class]) isEqualToString:@"AC Power"];
        bool charge = [objet(d, @"Is Charging", [NSNumber class]) boolValue];
        int min = [objet(d, charge ? @"Time to Full Charge" : @"Time to Empty", [NSNumber class]) intValue];
        NSString *temps = secteur && !charge ? @"Mac, sur secteur" : min <= 0 ? (charge ? @"Mac, en charge" : @"Mac, sur batterie")
            : [NSString stringWithFormat:charge ? @"Mac, plein dans %d h %02d" : @"Mac, encore %d h %02d", min / 60, min % 60];
        r = fiche([NSString stringWithFormat:@"%d %%", niveau], temps, charge ? @"battery.100.bolt" : niveau < 25 ? @"battery.25" : @"battery.100",
                  @"x-apple.systempreferences:com.apple.Battery-Settings.extension");
    }
    if (etat) CFRelease(etat);
    return r;
}

static NSArray *fichesEcouteurs(void) {
    NSData *d = lancer(@"/usr/sbin/system_profiler", [NSArray arrayWithObjects:@"-json", @"SPBluetoothDataType", nil], nil);
    id racine = [d length] ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    NSMutableArray *l = [NSMutableArray array];
    for (id puce in objet(racine, @"SPBluetoothDataType", [NSArray class]))
        for (id entree in objet(puce, @"device_connected", [NSArray class])) {
            if (![entree isKindOfClass:[NSDictionary class]]) continue;
            for (NSString *nom in entree) {
                id i = objet(entree, nom, [NSDictionary class]);
                NSString *g = objet(i, @"device_batteryLevelLeft", [NSString class]), *dr = objet(i, @"device_batteryLevelRight", [NSString class]);
                NSString *m = objet(i, @"device_batteryLevelMain", [NSString class]), *b = objet(i, @"device_batteryLevelCase", [NSString class]);
                NSMutableArray *morceaux = [NSMutableArray array];
                if (m) [morceaux addObject:m];
                if (g) [morceaux addObject:[@"G " stringByAppendingString:g]];
                if (dr) [morceaux addObject:[@"D " stringByAppendingString:dr]];
                if (b) [morceaux addObject:[@"boîtier " stringByAppendingString:b]];
                NSString *type = objet(i, @"device_minorType", [NSString class]);
                bool casque_ = [type isEqualToString:@"Headphones"] || [type isEqualToString:@"Headset"];
                if ([morceaux count]) [l addObject:fiche([morceaux componentsJoinedByString:@" · "], nom, casque_ ? @"headphones" : @"dot.radiowaves.left.and.right",
                                                         @"x-apple.systempreferences:com.apple.BluetoothSettings")];
            }
        }
    return l;
}

@protocol Agenda
+ (NSInteger)authorizationStatusForEntityType:(NSUInteger)t;
- (void)requestFullAccessToEventsWithCompletion:(void (^)(BOOL, NSError *))fin;
- (void)requestAccessToEntityType:(NSUInteger)t completion:(void (^)(BOOL, NSError *))fin;
- (id)predicateForEventsWithStartDate:(NSDate *)a endDate:(NSDate *)b calendars:(NSArray *)c;
- (NSArray *)eventsMatchingPredicate:(id)p;
- (NSString *)title;
- (NSDate *)startDate;
- (NSDate *)endDate;
- (BOOL)isAllDay;
@end

/* Dans un processus à part, comme le Bluetooth. Écrit { titre, debut, fin } ou { refus }, en JSON. */
static int enfantAgenda(void) {
    dlopen("/System/Library/Frameworks/EventKit.framework/EventKit", RTLD_NOW);
    id<Agenda> magasin = [[NSClassFromString(@"EKEventStore") alloc] init];
    if (!magasin) return 1;
    __block int reponse = -1;
    void (^fin)(BOOL, NSError *) = ^(BOOL ok, NSError *e) { (void)e; reponse = ok; };
    if ([(NSObject *)magasin respondsToSelector:@selector(requestFullAccessToEventsWithCompletion:)]) [magasin requestFullAccessToEventsWithCompletion:fin];
    else [magasin requestAccessToEntityType:0 completion:fin];
    for (int i = 0; i < 240 && reponse < 0; i++) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.25, false);
    NSMutableDictionary *r = [NSMutableDictionary dictionary];
    if (reponse != 1) [r setObject:[NSNumber numberWithBool:YES] forKey:@"refus"];
    else {
        NSDate *la = [NSDate date];
        NSArray *l = [magasin eventsMatchingPredicate:[magasin predicateForEventsWithStartDate:la endDate:[la dateByAddingTimeInterval:7 * 86400] calendars:nil]];
        id<Agenda> premier = nil;
        for (id<Agenda> e in l)
            if (![e isAllDay] && [[e endDate] timeIntervalSinceNow] > 0 && (!premier || [[e startDate] compare:[premier startDate]] == NSOrderedAscending)) premier = e;
        if (premier) {
            [r setObject:[premier title] ?: @"Sans titre" forKey:@"titre"];
            [r setObject:[NSNumber numberWithDouble:[[premier startDate] timeIntervalSinceReferenceDate]] forKey:@"debut"];
        }
    }
    NSData *d = [NSJSONSerialization dataWithJSONObject:r options:0 error:NULL];
    fwrite([d bytes], 1, [d length], stdout);
    fflush(stdout);
    return 0;
}

static NSDictionary *ficheAgenda(void) {
    NSString *app = @"x-apple-ical-ouvrir", *icone = @"calendar";
    NSData *d = lancer([[NSBundle mainBundle] executablePath], [NSArray arrayWithObject:@"--agenda"], nil);
    id r = [d length] ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    if (!r || objet(r, @"refus", [NSNumber class])) return fiche(@"Calendrier non autorisé", @"Clique pour ouvrir les réglages", icone,
        @"x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars");
    NSString *titre = objet(r, @"titre", [NSString class]);
    if (!titre) return fiche(@"Rien de prévu", @"Dans les 7 prochains jours", icone, app);
    NSDate *debut = [NSDate dateWithTimeIntervalSinceReferenceDate:[objet(r, @"debut", [NSNumber class]) doubleValue]];
    NSDateFormatter *f = [[[NSDateFormatter alloc] init] autorelease];
    [f setLocale:[[[NSLocale alloc] initWithLocaleIdentifier:@"fr_FR"] autorelease]];
    [f setDoesRelativeDateFormatting:YES];
    [f setDateStyle:NSDateFormatterMediumStyle];
    [f setTimeStyle:NSDateFormatterShortStyle];
    double dans = [debut timeIntervalSinceNow];
    NSString *quand = dans <= 0 ? @"En ce moment" : dans < 3600 ? [NSString stringWithFormat:@"Dans %d min", (int)ceil(dans / 60)] : [f stringFromDate:debut];
    return fiche(titre, quand, icone, app);
}

static NSDictionary *ficheMeteo(bool aVille, float lat, float lon) {
    if (!aVille) return fiche(@"Météo", @"Choisis ta ville dans l'app", @"cloud.sun.fill", @"app");
    NSString *u = [NSString stringWithFormat:@"https://api.open-meteo.com/v1/forecast?latitude=%.2f&longitude=%.2f"
        "&current=temperature_2m,weather_code&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max&timezone=auto&forecast_days=1", lat, lon];
    NSData *d = telecharger(u);
    id r = [d length] ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    id la = objet(r, @"current", [NSDictionary class]), jour = objet(r, @"daily", [NSDictionary class]);
    NSNumber *t = objet(la, @"temperature_2m", [NSNumber class]);
    if (!t) return fiche(@"Météo", @"Pas de connexion", @"cloud.slash", @"");
    int c = [objet(la, @"weather_code", [NSNumber class]) intValue];
    NSString *mot = c == 0 ? @"Ciel dégagé" : c <= 2 ? @"Éclaircies" : c == 3 ? @"Couvert" : c <= 48 ? @"Brouillard" : c <= 57 ? @"Bruine"
                  : c <= 67 ? @"Pluie" : c <= 77 ? @"Neige" : c <= 82 ? @"Averses" : c <= 86 ? @"Averses de neige" : @"Orage";
    NSString *ico = c == 0 ? @"sun.max.fill" : c <= 2 ? @"cloud.sun.fill" : c == 3 ? @"cloud.fill" : c <= 48 ? @"cloud.fog.fill" : c <= 57 ? @"cloud.drizzle.fill"
                  : c <= 67 || (c >= 80 && c <= 82) ? @"cloud.rain.fill" : c <= 86 ? @"cloud.snow.fill" : @"cloud.bolt.fill";
#define JOUR(cle) [[objet(jour, cle, [NSArray class]) firstObject] isKindOfClass:[NSNumber class]] ? [[objet(jour, cle, [NSArray class]) firstObject] doubleValue] : 0
    double maxi = JOUR(@"temperature_2m_max"), mini = JOUR(@"temperature_2m_min"), pluie = JOUR(@"precipitation_probability_max");
#undef JOUR
    return fiche([NSString stringWithFormat:@"%.0f°, %@", [t doubleValue], [mot lowercaseString]],
                 [NSString stringWithFormat:@"De %.0f° à %.0f°, pluie %.0f %%", mini, maxi, pluie], ico, @"meteo");
}

/* ---- statistiques : combien de fois chaque geste sert, par jour, sur ce Mac seulement ---- */

static NSString *cheminStats(void) { return [dossierApp() stringByAppendingPathComponent:@"statistiques.json"]; }
static NSMutableDictionary *stats = nil;

static void compter(NSString *nom) {
    if (!stats) stats = [(lireJSON(cheminStats()) ?: [NSMutableDictionary dictionary]) retain];
    NSDateFormatter *f = [[[NSDateFormatter alloc] init] autorelease];
    [f setLocale:[[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"] autorelease]];
    [f setDateFormat:@"yyyy-MM-dd"];
    NSString *jour = [f stringFromDate:[NSDate date]], *limite = [f stringFromDate:[NSDate dateWithTimeIntervalSinceNow:-90 * 86400]];
    NSMutableDictionary *j = objet(stats, jour, [NSMutableDictionary class]);
    if (!j) {
        for (NSString *vieux in [stats allKeys])
            if ([vieux compare:limite] == NSOrderedAscending) [stats removeObjectForKey:vieux];
        j = [NSMutableDictionary dictionary];
        [stats setObject:j forKey:jour];
    }
    [j setObject:[NSNumber numberWithInt:[objet(j, nom, [NSNumber class]) intValue] + 1] forKey:nom];
}

/* ---- ambiances : un jeu complet d'emplacements et de style, sous un nom ---- */

static NSArray *clesAmbiance(void) { return [NSArray arrayWithObjects:@"bords", @"apparence", @"pourcentage", @"vibration", @"force", @"zone", nil]; }

/* Même règle que dans l'app : on range les réglages actuels sous l'ancienne, puis on sort la nouvelle. */
static bool passerAmbiance(NSMutableDictionary *r, NSString *nouvelle) {
    NSMutableDictionary *toutes = objet(r, @"ambiances", [NSMutableDictionary class]);
    NSDictionary *voulue = objet(toutes, nouvelle, [NSDictionary class]);
    NSString *avant = objet(r, @"ambiance", [NSString class]);
    if (!voulue || [avant isEqualToString:nouvelle]) return voulue != nil;
    NSMutableDictionary *rangee = [NSMutableDictionary dictionary];
    for (NSString *c in clesAmbiance()) if ([r objectForKey:c]) [rangee setObject:[r objectForKey:c] forKey:c];
    if (avant) [toutes setObject:rangee forKey:avant];
    for (NSString *c in clesAmbiance()) if ([voulue objectForKey:c]) [r setObject:[voulue objectForKey:c] forKey:c];
    [r setObject:nouvelle forKey:@"ambiance"];
    return true;
}

/* ======================== Changer de sortie audio ======================== */
/* Deux pièges de macOS :
   - des AirPods non connectés ne sont pas des sorties : il faut d'abord les connecter ;
   - quand des AirPods sont dans les oreilles, macOS annule au bout d'une demi-seconde tout
     changement qui ne vient pas de ses propres réglages : il faut alors les déconnecter. */

enum { R_OK_, R_GARDEE, R_INTROUVABLE, R_REFUS };

static NSArray *jumeles = nil; /* thread principal : dictionnaires nom / adresse / casque */

/* Écouteurs et enceintes Bluetooth connus du Mac. Ne demande aucune autorisation. */
static NSArray *lireJumeles(void) {
    NSData *d = lancer(@"/usr/sbin/system_profiler", [NSArray arrayWithObjects:@"-json", @"SPBluetoothDataType", nil], nil);
    id racine = [d length] ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    NSMutableArray *liste = [NSMutableArray array];
    for (id puce in objet(racine, @"SPBluetoothDataType", [NSArray class]))
        for (NSString *cle in [NSArray arrayWithObjects:@"device_connected", @"device_not_connected", nil])
            for (id entree in objet(puce, cle, [NSArray class])) {
                if (![entree isKindOfClass:[NSDictionary class]]) continue;
                for (NSString *nom in entree) {
                    id infos = objet(entree, nom, [NSDictionary class]);
                    NSString *type = objet(infos, @"device_minorType", [NSString class]);
                    NSString *adresse = objet(infos, @"device_address", [NSString class]);
                    bool casque_ = [type isEqualToString:@"Headphones"] || [type isEqualToString:@"Headset"];
                    if (!adresse || !(casque_ || [type isEqualToString:@"Speaker"] || [type isEqualToString:@"Loudspeaker"])) continue;
                    [liste addObject:[NSDictionary dictionaryWithObjectsAndKeys:nom, @"nom",
                        [[adresse uppercaseString] stringByReplacingOccurrencesOfString:@":" withString:@"-"], @"adresse",
                        [NSNumber numberWithBool:casque_], @"casque", nil]];
                }
            }
    return liste;
}

/* Sorties présentes, puis appareils Bluetooth à connecter. */
static int toutesSorties(Sortie *s, int max, int *courante, NSArray *bt) {
    int n = listerSorties(s, max, courante);
    for (id b in bt) {
        const char *adresse = [objet(b, @"adresse", [NSString class]) UTF8String], *nom = [objet(b, @"nom", [NSString class]) UTF8String];
        bool deja = !adresse || !nom || n >= max;
        for (int i = 0; !deja && i < n; i++) deja = strcasecmp(s[i].adresse, adresse) == 0;
        if (deja) continue;
        memset(&s[n], 0, sizeof s[n]);
        snprintf(s[n].nom, sizeof s[n].nom, "%s", nom);
        snprintf(s[n].adresse, sizeof s[n].adresse, "%s", adresse);
        s[n].genre = [objet(b, @"casque", [NSNumber class]) boolValue] ? G_CASQUE : G_HAUT_PARLEUR;
        n++;
    }
    return n;
}

@protocol AppareilBT
+ (id)deviceWithAddressString:(NSString *)adresse;
+ (NSArray *)pairedDevices;
+ (NSInteger)authorization; /* CBManager : 0 pas encore demandé, 1 et 2 refusé, 3 accordé */
- (int)openConnection;
- (int)closeConnection;
- (BOOL)isConnected;
@end

/* Dans un processus à part : si macOS le coupe faute d'autorisation, les gestes continuent.
   Codes : 0 réussi, 3 Bluetooth non autorisé, 1 échec. */
static int enfantBluetooth(const char *ordre, const char *adresse) {
    dlopen("/System/Library/Frameworks/CoreBluetooth.framework/CoreBluetooth", RTLD_NOW);
    dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_NOW);
    id gestion = (id)NSClassFromString(@"CBManager"), appareils = (id)NSClassFromString(@"IOBluetoothDevice");
    if (!appareils) return 1;
    if (gestion && [gestion authorization] == 0) {
        [appareils pairedDevices]; /* fait apparaître la question de macOS */
        for (int i = 0; i < 160 && [gestion authorization] == 0; i++) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.25, false);
    }
    if (gestion && [gestion authorization] != 3) return 3;
    id a = [appareils deviceWithAddressString:[NSString stringWithUTF8String:adresse]];
    if (!a) return 1;
    bool connecter = !strcmp(ordre, "connecter");
    int e = connecter ? [a openConnection] : [a closeConnection];
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1.0, false);
    return e == 0 || [a isConnected] == connecter ? 0 : 1;
}

static int bluetooth(const char *ordre, const char *adresse) {
    @try {
        NSTask *t = [[[NSTask alloc] init] autorelease];
        [t setExecutableURL:[NSURL fileURLWithPath:[[NSBundle mainBundle] executablePath]]];
        [t setArguments:[NSArray arrayWithObjects:@"--bluetooth", [NSString stringWithUTF8String:ordre], [NSString stringWithUTF8String:adresse], nil]];
        if (![t launchAndReturnError:NULL]) return 1;
        [t waitUntilExit];
        return [t terminationReason] == NSTaskTerminationReasonExit ? [t terminationStatus] : 3;
    } @catch (NSException *e) {
        return 1;
    }
}

static AudioObjectID sortieEnService(void) { return lireEntier(1, 'dOut', 'glob', 0); }

static AudioObjectID sortieParAdresse(const char *adresse) {
    Sortie s[32];
    int c, n = listerSorties(s, 32, &c);
    for (int i = 0; i < n; i++)
        if (strcasecmp(s[i].adresse, adresse) == 0) return s[i].id;
    return 0;
}

/* Choisit la sortie et vérifie que macOS ne revient pas dessus. */
static bool imposer(AudioObjectID id_) {
    choisirSortie(id_);
    bool prise = false;
    for (int i = 0; i < 15; i++) {
        usleep(100000);
        bool la = sortieEnService() == id_;
        if (prise && !la) return false; /* macOS est revenu dessus */
        prise = prise || la;
    }
    return prise;
}

/* À lancer hors du thread principal : peut durer plusieurs secondes. */
static int changerSortie(Sortie s) {
    AudioObjectID id_ = s.id;
    if (!id_) {
        int e = bluetooth("connecter", s.adresse);
        if (e == 3) return R_REFUS;
        for (int i = 0; i < 40 && !(id_ = sortieParAdresse(s.adresse)); i++) usleep(250000);
        if (!id_) return R_INTROUVABLE;
    }
    if (imposer(id_)) return R_OK_;
    AudioObjectID gardee = sortieEnService();
    char adresse[20];
    lireAdresse(gardee, adresse);
    if (!adresse[0]) return imposer(id_) ? R_OK_ : R_GARDEE;
    if (bluetooth("deconnecter", adresse) == 3) return R_REFUS;
    for (int i = 0; i < 24 && sortieEnService() == gardee; i++) usleep(250000);
    return imposer(id_) ? R_OK_ : R_GARDEE;
}

static NSString *messageSortie(int code, NSString *nom) {
    switch (code) {
    case R_OK_:         return nom;
    case R_REFUS:       return @"Bluetooth non autorisé";
    case R_INTROUVABLE: return [NSString stringWithFormat:@"%@ introuvable", nom];
    default:            return @"macOS a refusé";
    }
}

/* ======================== Applications du Dock ======================== */

@interface Appli : NSObject {
@public
    NSURL *url;
    NSString *nom, *cle; /* cle = identifiant de l'app, sinon son chemin */
    bool active;
    int code;  /* choix d'une liste d'outils ; -1 = simple message */
    id charge; /* ce que le choix désigne : fenêtre, texte copié, nom de raccourci... */
}
@end
@implementation Appli
- (void)dealloc { [url release]; [nom release]; [cle release]; [charge release]; [super dealloc]; }
@end

static NSString *cleDe(NSURL *url, NSString *ident) {
    if ([ident length] == 0) ident = [[NSBundle bundleWithURL:url] bundleIdentifier];
    return [ident length] ? ident : [url path];
}

static NSString *nomApp(NSURL *url) {
    NSString *nom = [[NSFileManager defaultManager] displayNameAtPath:[url path]];
    return [nom hasSuffix:@".app"] ? [nom substringToIndex:[nom length] - 4] : nom;
}

static void ajouter(NSMutableArray *liste, NSURL *url, NSString *ident) {
    if (!url || ![[NSFileManager defaultManager] fileExistsAtPath:[url path]]) return;
    NSString *cle = cleDe(url, ident);
    for (Appli *a in liste)
        if ([a->cle isEqualToString:cle]) return;
    Appli *a = [[[Appli alloc] init] autorelease];
    a->url = [url retain];
    a->cle = [cle retain];
    a->nom = [nomApp(url) retain];
    [liste addObject:a];
}

static void marquerOuvertes(NSMutableArray *liste, bool ajouterManquantes) {
    for (NSRunningApplication *app in [[NSWorkspace sharedWorkspace] runningApplications]) {
        if ([app activationPolicy] != NSApplicationActivationPolicyRegular || ![app bundleURL]) continue;
        if (ajouterManquantes) ajouter(liste, [app bundleURL], [app bundleIdentifier]);
        NSString *cle = cleDe([app bundleURL], [app bundleIdentifier]);
        for (Appli *a in liste)
            if ([a->cle isEqualToString:cle]) a->active = true;
    }
}

/* La liste choisie dans les réglages, dans son ordre. */
static NSMutableArray *lireMesApps(NSArray *choix) {
    NSMutableArray *liste = [NSMutableArray array];
    for (id c in choix) {
        NSString *ident = objet(c, @"id", [NSString class]), *chemin = objet(c, @"chemin", [NSString class]);
        NSURL *url = ident ? [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:ident] : nil;
        if (!url && chemin) url = [NSURL fileURLWithPath:chemin];
        ajouter(liste, url, ident);
    }
    marquerOuvertes(liste, false);
    return liste;
}

/* Même ordre que le Dock : Finder, apps épinglées, puis apps ouvertes non épinglées. */
static NSMutableArray *lireDock(void) {
    NSMutableArray *liste = [NSMutableArray array];
    ajouter(liste, [NSURL fileURLWithPath:@"/System/Library/CoreServices/Finder.app"], @"com.apple.finder");

    CFPreferencesAppSynchronize(CFSTR("com.apple.dock"));
    id epinglees = [(id)CFPreferencesCopyAppValue(CFSTR("persistent-apps"), CFSTR("com.apple.dock")) autorelease];
    if ([epinglees isKindOfClass:[NSArray class]])
        for (id tuile in epinglees) {
            @try {
                NSDictionary *d = [tuile objectForKey:@"tile-data"];
                NSString *chemin = [[d objectForKey:@"file-data"] objectForKey:@"_CFURLString"];
                if ([chemin length] == 0) continue; /* séparateur */
                NSURL *url = [chemin hasPrefix:@"file:"] ? [NSURL URLWithString:chemin] : [NSURL fileURLWithPath:chemin];
                ajouter(liste, url, [d objectForKey:@"bundle-identifier"]);
            } @catch (NSException *e) {
            }
        }

    marquerOuvertes(liste, true);
    return liste;
}

static CGImageRef iconeDe(NSString *chemin) {
    static NSMutableDictionary *cache = nil;
    if (!chemin) return NULL;
    if (!cache) cache = [[NSMutableDictionary alloc] init];
    id image = [cache objectForKey:chemin];
    if (!image) {
        NSRect r = NSMakeRect(0, 0, 160, 160);
        image = (id)[[[NSWorkspace sharedWorkspace] iconForFile:chemin] CGImageForProposedRect:&r context:nil hints:nil];
        if (!image) return NULL;
        [cache setObject:image forKey:chemin];
    }
    return (CGImageRef)image;
}

static void garder(NSString **ou, NSString *t) {
    if (*ou == t) return;
    [*ou release];
    *ou = [t retain];
}

/* ======================== Volets ======================== */
/* Un volet = l'animation d'une fonction, sur le bord choisi. */

static Listes *listes = nil; /* thread principal */

static double maintenant(void) { return [NSDate timeIntervalSinceReferenceDate]; }

static NSString *duree(double s) {
    int t = (int)fmax(0, s);
    return t >= 3600 ? [NSString stringWithFormat:@"%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60]
                     : [NSString stringWithFormat:@"%d:%02d", t / 60, t % 60];
}

static NSPanel *creerPanneau(NSRect r, NSView *vue) {
    NSPanel *p = [[NSPanel alloc] initWithContentRect:r
                                            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
    [p setReleasedWhenClosed:NO];
    [p setOpaque:NO];
    [p setBackgroundColor:[NSColor clearColor]];
    [p setHasShadow:NO];
    [p setHidesOnDeactivate:NO];
    [p setLevel:NSScreenSaverWindowLevel]; /* au-dessus des menus, du Dock et des apps en plein écran */
    [p setAnimationBehavior:NSWindowAnimationBehaviorNone];
    [p setCollectionBehavior:NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorStationary |
                             NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorIgnoresCycle];
    [p setContentView:vue];
    return p;
}

static void detruirePanneau(NSPanel **p) {
    [*p orderOut:nil];
    [*p setContentView:nil];
    [*p close];
    [*p release];
    *p = nil;
}

@interface VueVolet : NSView {
@public
    Etat etat;
}
@end
@implementation VueVolet
- (BOOL)isOpaque { return NO; }
- (void)drawRect:(NSRect)r {
    (void)r;
    dessiner([[NSGraphicsContext currentContext] CGContext], &etat);
}
@end

@class Volet;

/* Petite fenêtre invisible posée sous le curseur (immobile pendant le geste) :
   elle reçoit le clic à la place de ce qui se trouve dessous. */
@interface VueClic : NSView {
@public
    Volet *volet;
}
@end

#define MAX_APPS 128
static const int MINUTES[] = { 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 15, 20, 25, 30, 40, 45, 50, 60, 75, 90, 120 };
#define NB_MINUTES 22
static const int VEILLES[] = { 15, 30, 45, 60, 90, 120, 180, 240, 360, 480, 0 }; /* 0 = sans limite */
#define NB_VEILLES 11
#define SANS_FIN 1e12
static const double VITESSES[] = { 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2 };
#define NB_VITESSES 7

static NSArray *fiches = nil;     /* infos déjà lues, thread principal */
static double fichesA = 0;
static NSArray *raccourcis = nil; /* noms des raccourcis Apple, thread principal */
static void prevenirApp(NSString *quoi);
static void demanderAmbiance(NSString *nom);

@interface Volet : NSObject {
@public
    int fonction, place; /* place = zone * 2 + moitié, ou -1 */
    bool entier;         /* occupe tout le bord */
    NSTimer *horloge;    /* non nil = visible */
@protected
    NSPanel *panneau, *attrape;
    VueVolet *vue;
    VueClic *vueClic;
    NSRect cadre;
    int essais;
    Anim anim;
    bool tenu, valide, parti;
    double dernier, cacherA, dernierGeste, dernierClic, debutGeste;
    NSPoint depart;
    /* jauges */
    float niveau, ecrit;
    CGDirectDisplayID ecran;
    /* applications et sorties audio */
    NSMutableArray *apps;
    CGImageRef icones[MAX_APPS];
    bool actives[MAX_APPS];
    int genres[MAX_APPS];
    Sortie sorties[32];
    bool changement; /* une sortie audio est en train de changer */
    double pos, ouvertA;
    /* musique */
    NSDictionary *info;
    NSString *titrePochette; /* morceau de l'image affichée */
    double infoA, course, cible; /* cible = position visée en secondes, ou -1 */
    bool declenche, demandeEnCours;
    /* minuteur */
    double fin, total; /* fin = heure de la sonnerie, 0 = arrêté */
    NSTimer *sonnerie;
    bool termine;
    int phase;                   /* Pomodoro : 0, 2, 4, 6 = travail ; impair = pause */
    IOPMAssertionID eveil;       /* empêche la mise en veille */
    /* cartes et listes d'outils */
    double reserve;
    int page, dernierSens;
    NSRunningApplication *devant; /* app au premier plan au début du geste */
    NSString *annonce, *annonceDetail;
    CGImageRef annonceIcone;
    /* textes affichés, gardés en vie ici */
    NSString *texte1, *texte2;
}
- (id)initAvecFonction:(int)f;
- (void)appliquer:(Demande)d;
- (void)clic;
- (void)cacher;
- (void)precharger;
- (void)actualiserMusique:(NSString *)ordre;
- (void)reprendreMinuteur;
- (void)proclamer:(NSString *)t detail:(NSString *)d symbole:(NSString *)symb;
@end

@implementation VueClic
- (BOOL)acceptsFirstMouse:(NSEvent *)e { (void)e; return YES; }
- (void)mouseDown:(NSEvent *)e { (void)e; [volet clic]; }
- (void)rightMouseDown:(NSEvent *)e { (void)e; }
@end

@implementation Volet

- (id)initAvecFonction:(int)f {
    if (!(self = [super init])) return nil;
    fonction = f;
    place = -1;
    cible = -1;
    pos = f == F_MINUTEUR ? 4 : f == F_EVEIL ? 3 : 0; /* 5 minutes, 1 heure */
    vue = [[VueVolet alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    vue->etat.fonction = f;
    vue->etat.icones = icones;
    vue->etat.actives = actives;
    if (estListe(f) && f != F_APPS && f != F_FENETRES) vue->etat.genres = genres;
    if (aClic(f)) {
        vueClic = [[VueClic alloc] initWithFrame:NSMakeRect(0, 0, 90, 90)];
        vueClic->volet = self;
    }
    return self;
}

/* ---- fenêtres ---- */

/* macOS « oublie » une fenêtre cachée sur le bureau où elle a disparu : réutilisée, elle
   n'apparaît pas toujours sur un autre bureau ou une app en plein écran. On en crée donc
   une neuve à chaque apparition. */
- (void)ouvrirPanneaux {
    detruirePanneau(&panneau);
    detruirePanneau(&attrape);
    panneau = creerPanneau(cadre, vue);
    [panneau setIgnoresMouseEvents:YES]; /* on clique à travers */
    [panneau orderFrontRegardless];
    if (!vueClic || parti || termine) return;
    attrape = creerPanneau(NSMakeRect(depart.x - 45, depart.y - 45, 90, 90), vueClic);
    /* Presque transparente : une fenêtre totalement vide laisserait passer les clics. */
    [attrape setBackgroundColor:[NSColor colorWithCalibratedWhite:0 alpha:0.01]];
    [attrape setIgnoresMouseEvents:NO];
    [attrape orderFrontRegardless];
}

/* Filet de sécurité : si la fenêtre n'est pas sur le bureau affiché, on recommence. */
- (void)verifierPanneau {
    if (!horloge || !panneau || [panneau isOnActiveSpace] || essais >= 4) return;
    essais++;
    [self ouvrirPanneaux];
    [self performSelector:@selector(verifierPanneau) withObject:nil afterDelay:0.08];
}

- (void)montrer {
    [self placer];
    bool nouveau = horloge == nil;
    if (nouveau || ![panneau isOnActiveSpace] || vueClic) [self ouvrirPanneaux];
    else [panneau setFrame:cadre display:NO];
    if (nouveau) {
        dernier = maintenant();
        horloge = [[NSTimer timerWithTimeInterval:1.0 / 120 target:self selector:@selector(image:) userInfo:nil repeats:YES] retain];
        [[NSRunLoop currentRunLoop] addTimer:horloge forMode:NSRunLoopCommonModes];
    }
    essais = 0;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(verifierPanneau) object:nil];
    [self performSelector:@selector(verifierPanneau) withObject:nil afterDelay:0.05];
}

- (void)cacher {
    [horloge invalidate];
    [horloge release];
    horloge = nil;
    detruirePanneau(&panneau);
    detruirePanneau(&attrape);
    valide = tenu = termine = false;
    garder(&annonce, nil);
}

- (NSScreen *)ecranCible {
    NSScreen *souris = [NSScreen mainScreen];
    for (NSScreen *s in [NSScreen screens]) {
        CGDirectDisplayID id_ = [[[s deviceDescription] objectForKey:@"NSScreenNumber"] unsignedIntValue];
        if (fonction == F_ECRAN && id_ == ecran) return s;
        if (fonction == F_CLAVIER && CGDisplayIsBuiltin(id_)) return s;
        if (NSMouseInRect(depart, [s frame], NO)) souris = s;
    }
    return souris;
}

- (void)placer {
    NSScreen *s = [self ecranCible];
    if (!s) return;
    int ici = place >= 0 ? place : HAUT * 2; /* minuteur retiré des bords : il sonne en haut */
    bool plein = entier || place < 0;
    int zone = ici / 2;
    StyleVolet style = config.style[fonction];
    Forme f = formeDe(fonction, zone);
    NSRect e = [s frame];
    bool vert = VERTICALE(zone);

    /* Centre le long du bord, sans dépasser de l'écran. */
    double longueurEcran = vert ? e.size.height : e.size.width, demi = (f.plat + PIED) * style.taille;
    double c = longueurEcran * (plein ? 0.5 : ici % 2 ? 0.75 : 0.25);
    if (c > longueurEcran - demi) c = longueurEcran - demi;
    if (c < demi) c = demi;
    if (2 * demi > longueurEcran) c = longueurEcran / 2;

    /* En haut, l'encoche de la caméra cacherait le contenu : on descend d'autant. */
    double marge = 0;
    if (zone == HAUT && [s respondsToSelector:@selector(safeAreaInsets)] &&
        fabs(c - longueurEcran / 2) < f.plat * style.taille + 110)
        marge = [s safeAreaInsets].top;

    double l = longueurDe(f) * style.taille, p = profondeurDe(f, marge / style.taille) * style.taille;
    cadre = vert ? NSMakeRect(zone == GAUCHE ? NSMinX(e) : NSMaxX(e) - p, NSMinY(e) + c - l / 2, p, l)
                 : NSMakeRect(NSMinX(e) + c - l / 2, zone == BAS ? NSMinY(e) : NSMaxY(e) - p, l, p);
    vue->etat.zone = zone;
    vue->etat.style = style;
    vue->etat.marge = marge;
    vue->etat.apparence = config.apparence;
}

/* ---- applications ---- */

- (void)chargerApps {
    vue->etat.nom = nil; /* appartient à l'ancienne liste */
    [apps release];
    apps = [(config.mesApps ? lireMesApps(listes->apps) : lireDock()) retain];
    int n = (int)MIN([apps count], (NSUInteger)MAX_APPS);
    for (int i = 0; i < n; i++) {
        Appli *a = [apps objectAtIndex:i];
        icones[i] = iconeDe([a->url path]);
        actives[i] = a->active;
    }
    vue->etat.n = n;
}

- (void)precharger { /* pour que la première ouverture soit immédiate */
    if (horloge || place < 0) return;
    if (fonction == F_APPS) [self chargerApps];
    if (fonction == F_MUSIQUE) [self actualiserMusique:@"lire"];
    if (fonction == F_SORTIE) [self relireJumeles];
    if (fonction == F_INFOS) [self relireFiches];
    if (fonction == F_RACCOURCIS) [self relireRaccourcis];
}

- (void)choisir {
    vue->etat.choix = (int)lround(pos);
    vue->etat.nom = ((Appli *)[apps objectAtIndex:vue->etat.choix])->nom;
}

- (bool)preparerApps {
    [self chargerApps];
    int n = vue->etat.n;
    if (n == 0) return false;
    /* Deuxième glissement juste après le premier : on continue où on en était.
       Sinon on part de l'application au premier plan. */
    if (ouvertA == 0 && maintenant() - dernierGeste < 2) pos = fmin(n - 1, vue->etat.choix);
    else {
        NSString *cle = [devant bundleURL] ? cleDe([devant bundleURL], [devant bundleIdentifier]) : nil;
        pos = 0;
        for (int i = 0; i < n; i++)
            if ([((Appli *)[apps objectAtIndex:i])->cle isEqualToString:cle]) pos = i;
        anim.affiche = pos;
    }
    [self choisir];
    ouvertA = 0;
    vue->etat.saut = 0;
    return true;
}

/* ---- sorties audio ---- */

- (void)relireJumeles {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            [self performSelectorOnMainThread:@selector(jumelesRecus:) withObject:lireJumeles() waitUntilDone:NO];
        }
    });
}
- (void)jumelesRecus:(NSArray *)l {
    [jumeles release];
    jumeles = [l retain];
}

- (bool)preparerSorties {
    int courante, n = toutesSorties(sorties, 32, &courante, jumeles);
    [self relireJumeles]; /* pour la prochaine fois */
    if (n == 0) return false;
    vue->etat.nom = nil;
    [apps release];
    apps = [[NSMutableArray alloc] init];
    for (int i = 0; i < n; i++) {
        Appli *a = [[[Appli alloc] init] autorelease];
        a->nom = [[NSString stringWithUTF8String:sorties[i].nom] retain];
        [apps addObject:a];
        genres[i] = sorties[i].genre;
        actives[i] = i == courante;
    }
    vue->etat.n = n;
    pos = courante < 0 ? 0 : courante;
    anim.affiche = pos;
    [self choisir];
    return true;
}

- (void)annoncer:(NSString *)t {
    garder(&texte1, t);
    vue->etat.nom = texte1;
}

/* On ne change de sortie qu'au lever du doigt (ou au clic), pas à chaque sortie traversée. */
- (void)validerSortie {
    int c = vue->etat.choix;
    if (fonction != F_SORTIE || actives[c] || changement) return;
    if (modeTest) { printf("   => sortie : %s\n", sorties[c].nom); return; }
    Sortie s = sorties[c];
    changement = true;
    [self annoncer:s.id ? @"Changement…" : @"Connexion…"];
    cacherA = maintenant() + 20; /* reste affiché jusqu'au résultat */
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            NSArray *r = [NSArray arrayWithObjects:[NSNumber numberWithInt:changerSortie(s)], [NSString stringWithUTF8String:s.nom], nil];
            [self performSelectorOnMainThread:@selector(sortieChangee:) withObject:r waitUntilDone:NO];
        }
    });
}

- (void)sortieChangee:(NSArray *)r {
    int code = [[r objectAtIndex:0] intValue];
    changement = false;
    if (code == R_OK_) vibrer();
    [self relireJumeles];
    if (!horloge || tenu) return;
    [self preparerSorties];
    [self annoncer:messageSortie(code, [r objectAtIndex:1])];
    cacherA = maintenant() + (code == R_OK_ ? 1.2 : 3.5);
}

/* ---- listes d'outils ---- */

- (void)nouvelleListe {
    vue->etat.nom = nil;
    [apps release];
    apps = [[NSMutableArray alloc] init];
    vue->etat.n = 0;
}
- (void)choix:(NSString *)nom image:(CGImageRef)im code:(int)c charge:(id)x actif:(bool)a {
    int n = vue->etat.n;
    if (n >= MAX_APPS) return;
    Appli *e = [[[Appli alloc] init] autorelease];
    e->nom = [nom retain];
    e->code = c;
    e->charge = [x retain];
    [apps addObject:e];
    icones[n] = im;
    genres[n] = G_SYMBOLE;
    actives[n] = a;
    vue->etat.n = n + 1;
}
- (void)choix:(NSString *)nom symbole:(NSString *)symb code:(int)c actif:(bool)a { [self choix:nom image:symbole(symb) code:c charge:nil actif:a]; }

- (bool)preparerOutils {
    int depart_ = 0;
    [self nouvelleListe];
    if (besoinAcces(fonction) && !accesAccorde(false) && fonction != F_COPIES) {
        [self choix:@"Autorise l'accès Accessibilité" symbole:@"lock.fill" code:-2 actif:false];
    } else switch (fonction) {
    case F_FENETRES: {
        CGImageRef im = iconeDe([[devant bundleURL] path]);
        for (id f in objet([NSDictionary dictionaryWithObjectsAndKeys:lireAX(appAX(devant), @"AXWindows"), @"l", nil], @"l", [NSArray class])) {
            NSString *titre = lireAX((AXUIElementRef)f, @"AXTitle"), *genre = lireAX((AXUIElementRef)f, @"AXSubrole");
            if (![genre isEqual:@"AXStandardWindow"] && ![genre isEqual:@"AXDialog"]) continue;
            [self choix:[titre isKindOfClass:[NSString class]] && [titre length] ? titre : [devant localizedName] ?: @"Fenêtre" image:im code:0 charge:f
                  actif:![lireAX((AXUIElementRef)f, @"AXMinimized") boolValue]];
        }
        if (vue->etat.n == 0) [self choix:@"Aucune fenêtre ouverte" image:im code:-1 charge:nil actif:false];
        break;
    }
    case F_RANGER:
        [self choix:@"Moitié gauche" symbole:@"rectangle.lefthalf.filled" code:0 actif:false];
        [self choix:@"Plein écran" symbole:@"rectangle.fill" code:1 actif:false];
        [self choix:@"Moitié droite" symbole:@"rectangle.righthalf.filled" code:2 actif:false];
        [self choix:@"Au centre" symbole:@"rectangle.center.inset.filled" code:3 actif:false];
        [self choix:@"Moitié haute" symbole:@"rectangle.tophalf.filled" code:4 actif:false];
        [self choix:@"Moitié basse" symbole:@"rectangle.bottomhalf.filled" code:5 actif:false];
        depart_ = 1;
        break;
    case F_COPIES:
        for (NSString *t in copies->textes) [self choix:resume(t) image:symbole(@"doc.on.clipboard") code:0 charge:t actif:false];
        if (vue->etat.n == 0)
            [self choix:copies->refuse ? @"Autorise la lecture des copies" : @"Rien de copié pour l'instant" symbole:@"doc.on.clipboard" code:copies->refuse ? -3 : -1 actif:false];
        break;
    case F_CAPTURE:
        [self choix:@"Une zone" symbole:@"crop" code:C_ZONE actif:false];
        [self choix:@"Une fenêtre" symbole:@"macwindow" code:C_FENETRE actif:false];
        [self choix:@"Tout l'écran" symbole:@"display" code:C_ECRAN actif:false];
        [self choix:@"Barre de capture" symbole:@"slider.horizontal.below.rectangle" code:C_BARRE actif:false];
        break;
    case F_RACCOURCIS:
        for (NSString *n in raccourcis) [self choix:n image:symbole(@"bolt.fill") code:0 charge:n actif:false];
        if (vue->etat.n == 0) [self choix:raccourcis ? @"Aucun raccourci dans l'app Raccourcis" : @"Chargement…" symbole:@"bolt.slash.fill" code:-1 actif:false];
        [self relireRaccourcis];
        break;
    case F_THEME: {
        if (!LireSombre) return false;
        bool sombre = LireSombre();
        [self choix:@"Mode clair" symbole:@"sun.max.fill" code:0 actif:!sombre];
        [self choix:@"Mode sombre" symbole:@"moon.fill" code:1 actif:sombre];
        depart_ = sombre;
        break;
    }
    case F_BRUIT: {
        AudioObjectID id_ = ecouteursBruit();
        if (!id_) { [self choix:@"Aucun écouteur compatible connecté" symbole:@"headphones" code:-1 actif:false]; break; }
        static const int modes[] = { M_TRANSPARENCE, M_ADAPTATIF, M_NORMAL, M_REDUCTION };
        NSArray *noms = [NSArray arrayWithObjects:@"Transparence", @"Adaptatif", @"Normal", @"Réduction de bruit", nil];
        NSArray *symb = [NSArray arrayWithObjects:@"ear", @"wand.and.stars", @"headphones", @"speaker.zzz.fill", nil];
        int la = modeBruit(id_);
        for (int i = 0; i < 4; i++) {
            if (!modeOffert(id_, modes[i])) continue;
            if (modes[i] == la) depart_ = vue->etat.n;
            [self choix:[noms objectAtIndex:i] symbole:[symb objectAtIndex:i] code:modes[i] actif:modes[i] == la];
        }
        break;
    }
    case F_AMBIANCE: {
        NSDictionary *rg = lireJSON(cheminReglages());
        NSString *ici = objet(rg, @"ambiance", [NSString class]);
        NSArray *cles = [NSArray arrayWithObjects:@"travail", @"film", @"jeu", nil], *noms = [NSArray arrayWithObjects:@"Travail", @"Film", @"Jeu", nil];
        NSArray *symb = [NSArray arrayWithObjects:@"briefcase.fill", @"film", @"gamecontroller.fill", nil];
        for (int i = 0; i < 3; i++) {
            bool la = [ici isEqualToString:[cles objectAtIndex:i]];
            [self choix:[noms objectAtIndex:i] image:symbole([symb objectAtIndex:i]) code:0 charge:[cles objectAtIndex:i] actif:la];
            if (la) depart_ = i;
        }
        break;
    }
    }
    pos = depart_;
    anim.affiche = pos;
    ouvertA = 0;
    vue->etat.saut = 0;
    [self choisir];
    return vue->etat.n > 0;
}

/* Comme pour les sorties audio : au lever du doigt ou au clic. */
- (void)validerBruit {
    if (fonction != F_BRUIT || changement) return;
    int c = vue->etat.choix, mode = ((Appli *)[apps objectAtIndex:c])->code;
    if (mode < 0 || actives[c]) return;
    if (modeTest) { printf("   => écouteurs : %s\n", [vue->etat.nom UTF8String]); return; }
    changement = true;
    vibrer();
    cacherA = maintenant() + 6;
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            bool ok = mettreBruit(ecouteursBruit(), mode);
            [self performSelectorOnMainThread:@selector(bruitChange:) withObject:[NSNumber numberWithBool:ok] waitUntilDone:NO];
        }
    });
}
- (void)bruitChange:(NSNumber *)ok {
    changement = false;
    if (!horloge || tenu) return;
    [self preparerOutils]; /* relit le mode réel */
    if (![ok boolValue]) [self annoncer:@"Refusé par les écouteurs"];
    cacherA = maintenant() + ([ok boolValue] ? 0.9 : 2.5);
}

- (void)executerChoix {
    Appli *a = [[[apps objectAtIndex:vue->etat.choix] retain] autorelease];
    double m = maintenant();
    if (modeTest) { printf("   => clic : %s\n", [a->nom UTF8String]); return; }
    vibrer();
    if (a->code == -1) return;
    if (fonction == F_BRUIT) { [self validerBruit]; return; }
    valide = tenu = false;
    ouvertA = m;
    cacherA = m + 0.45;
    if (a->code == -2) { accesAccorde(true); return; } /* macOS pose la question */
    if (a->code == -3) {
        [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"]];
        return;
    }
    switch (fonction) {
    case F_FENETRES: activerFenetre(a->charge, devant); break;
    case F_RANGER: {
        static const CGRect parts[] = { { { 0, 0 }, { 0.5, 1 } }, { { 0, 0 }, { 1, 1 } }, { { 0.5, 0 }, { 0.5, 1 } },
                                        { { 0.15, 0.1 }, { 0.7, 0.8 } }, { { 0, 0 }, { 1, 0.5 } }, { { 0, 0.5 }, { 1, 0.5 } } };
        if (!rangerFenetre(devant, parts[a->code])) [self annoncer:@"Cette fenêtre ne se déplace pas"];
        break;
    }
    case F_COPIES: {
        NSPasteboard *p = [NSPasteboard generalPasteboard];
        [p clearContents];
        [p setString:a->charge forType:NSPasteboardTypeString];
        if (accesAccorde(false)) [self performSelector:@selector(coller) withObject:nil afterDelay:0.15];
        else { [self annoncer:@"Copié. Colle avec ⌘V"]; cacherA = m + 2; accesAccorde(true); }
        break;
    }
    case F_CAPTURE: [self performSelector:@selector(lancerCapture:) withObject:[NSNumber numberWithInt:a->code] afterDelay:0.8]; break; /* une fois la barre rentrée */
    case F_RACCOURCIS: {
        NSString *nom = a->charge;
        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            @autoreleasepool { lancer(@"/usr/bin/shortcuts", [NSArray arrayWithObjects:@"run", nom, nil], nil); }
        });
        break;
    }
    case F_THEME: MettreSombre(a->code == 1); break;
    case F_AMBIANCE: demanderAmbiance(a->charge); break;
    }
}
- (void)coller { taper(T_V, kCGEventFlagMaskCommand); }

- (void)lancerCapture:(NSNumber *)n {
    int quoi = [n intValue];
    if (quoi == C_BARRE) {
        [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:@"/System/Applications/Utilities/Screenshot.app"]];
        return;
    }
    if (!CGPreflightScreenCaptureAccess()) { CGRequestScreenCaptureAccess(); return; }
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool { [self performSelectorOnMainThread:@selector(captureFaite:) withObject:capturer(quoi) waitUntilDone:NO]; }
    });
}
- (void)captureFaite:(NSString *)chemin {
    if (!chemin) return; /* annulée avec Échap */
    NSImage *i = [[[NSImage alloc] initWithContentsOfFile:chemin] autorelease];
    if (i) {
        NSPasteboard *p = [NSPasteboard generalPasteboard];
        [p clearContents];
        [p writeObjects:[NSArray arrayWithObject:i]];
    }
}

- (void)relireRaccourcis {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            NSData *d = lancer(@"/usr/bin/shortcuts", [NSArray arrayWithObject:@"list"], nil);
            NSString *t = d ? [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease] : @"";
            NSMutableArray *l = [NSMutableArray array];
            for (NSString *n in [t componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) if ([n length]) [l addObject:n];
            [self performSelectorOnMainThread:@selector(raccourcisLus:) withObject:l waitUntilDone:NO];
        }
    });
}
- (void)raccourcisLus:(NSArray *)l {
    bool premiere = raccourcis == nil;
    [raccourcis release];
    raccourcis = [l retain];
    if (premiere && horloge && valide) [self preparerOutils]; /* remplace « Chargement… » */
}

/* ---- cartes : une icône ou un anneau, un titre, un détail ---- */

- (void)carte:(NSString *)titre detail:(NSString *)detail image:(CGImageRef)im {
    garder(&texte1, titre);
    garder(&texte2, detail);
    vue->etat.duree = texte1;
    vue->etat.consigne = texte2;
    vue->etat.logo = im;
    vue->etat.reste = -1;
}

- (void)montrerCarte {
    if (annonce) { [self carte:annonce detail:annonceDetail image:annonceIcone]; return; }
    if (besoinAcces(fonction) && !accesAccorde(false)) {
        [self carte:@"À autoriser" detail:@"Réglages > Accessibilité" image:symbole(@"lock.fill")];
        return;
    }
    NSString *app = [devant localizedName] ?: @"";
    int s_ = dernierSens;
    switch (fonction) {
    case F_BUREAUX: [self carte:s_ > 0 ? @"Suivant" : s_ < 0 ? @"Précédent" : @"Bureaux" detail:@"Changer de bureau"
                          image:symbole(s_ < 0 ? @"arrow.left" : s_ > 0 ? @"arrow.right" : @"rectangle.on.rectangle")]; break;
    case F_ONGLETS: [self carte:s_ > 0 ? @"Suivant" : s_ < 0 ? @"Précédent" : @"Onglets" detail:app
                          image:symbole(s_ < 0 ? @"arrow.left" : s_ > 0 ? @"arrow.right" : @"square.on.square")]; break;
    case F_ZOOM: [self carte:s_ > 0 ? @"Plus grand" : s_ < 0 ? @"Plus petit" : @"Zoom" detail:app
                       image:symbole(s_ < 0 ? @"minus.magnifyingglass" : @"plus.magnifyingglass")]; break;
    case F_VITESSE: {
        NSString *t = [[NSString stringWithFormat:@"%g×", VITESSES[(int)lround(pos)]] stringByReplacingOccurrencesOfString:@"." withString:@","];
        [self carte:t detail:info ? objet(info, @"titre", [NSString class]) ?: @"Rien en cours de lecture" : @"…" image:symbole(@"speedometer")];
        break;
    }
    case F_INFOS: {
        int n = (int)[fiches count];
        if (n == 0) { [self carte:@"Un instant…" detail:@"Lecture des infos" image:symbole(@"info.circle.fill")]; break; }
        if (page >= n) page = n - 1;
        NSDictionary *f = [fiches objectAtIndex:page];
        [self carte:[f objectForKey:@"titre"] detail:[f objectForKey:@"detail"] image:symbole([f objectForKey:@"symbole"])];
        break;
    }
    }
}

/* Un cran du geste : +1 vers la droite ou le haut. */
- (void)cran:(int)sens {
    bool vert = VERTICALE(place / 2);
    if (vert && (fonction == F_BUREAUX || fonction == F_ONGLETS || fonction == F_INFOS)) sens = -sens; /* vers le bas = suivant */
    if (besoinAcces(fonction) && !accesAccorde(false)) return;
    dernierSens = sens;
    if (fonction == F_BUREAUX) taper(sens > 0 ? T_DROITE : T_GAUCHE, kCGEventFlagMaskControl);
    else if (fonction == F_ONGLETS) taper(T_TAB, kCGEventFlagMaskControl | (sens < 0 ? kCGEventFlagMaskShift : 0));
    else if (fonction == F_ZOOM) taper(sens > 0 ? T_PLUS : T_MOINS, kCGEventFlagMaskCommand);
    else {
        int avant = fonction == F_INFOS ? page : (int)pos;
        if (fonction == F_INFOS) page = (int)fmax(0, fmin((int)[fiches count] - 1, page + sens));
        else pos = fmax(0, fmin(NB_VITESSES - 1, lround(pos) + sens));
        if ((fonction == F_INFOS ? page : (int)pos) == avant) return;
    }
    vibrer();
    [self montrerCarte];
    if (modeTest) printf("   => %s (%s)\n", [texte1 UTF8String], [texte2 UTF8String]);
}

- (void)relireFiches {
    if (maintenant() - fichesA < 30) return;
    fichesA = maintenant();
    bool aVille = config.aVille;
    float lat = config.latitude, lon = config.longitude;
    static dispatch_queue_t file = NULL;
    if (!file) file = dispatch_queue_create("infos", DISPATCH_QUEUE_SERIAL);
    dispatch_async(file, ^{
        @autoreleasepool {
            static NSDictionary *meteo = nil; /* une demande par quart d'heure au plus */
            static double meteoA = 0;
            static float meteoLat, meteoLon;
            if (!meteo || !aVille || maintenant() - meteoA > 900 || lat != meteoLat || lon != meteoLon) {
                [meteo release];
                meteo = [ficheMeteo(aVille, lat, lon) retain];
                meteoA = maintenant();
                meteoLat = lat;
                meteoLon = lon;
            }
            NSMutableArray *l = [NSMutableArray array];
            NSDictionary *b = ficheBatterie();
            if (b) [l addObject:b];
            [l addObject:ficheAgenda()];
            [l addObject:meteo];
            [l addObjectsFromArray:fichesEcouteurs()];
            [self performSelectorOnMainThread:@selector(fichesLues:) withObject:l waitUntilDone:NO];
        }
    });
}
- (void)fichesLues:(NSArray *)l {
    [fiches release];
    fiches = [l retain];
    if (horloge && !annonce) [self montrerCarte];
}

- (void)ouvrirFiche {
    NSString *quoi = [fiches count] ? [[fiches objectAtIndex:page] objectForKey:@"ouvrir"] : @"";
    NSWorkspace *w = [NSWorkspace sharedWorkspace];
    NSString *ident = [quoi isEqualToString:@"app"] ? @"local.bords-du-trackpad" : [quoi isEqualToString:@"meteo"] ? @"com.apple.weather"
                    : [quoi isEqualToString:@"x-apple-ical-ouvrir"] ? @"com.apple.iCal" : nil;
    NSURL *url = ident ? [w URLForApplicationWithBundleIdentifier:ident] : [quoi length] ? [NSURL URLWithString:quoi] : nil;
    if (url && ident) [w openApplicationAtURL:url configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
    else if (url) [w openURL:url];
}

- (void)lireVitesse:(NSString *)ordre {
    NSArray *mots = [ordre componentsSeparatedByString:@" "];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            NSDictionary *r = interrogerMusique(mots);
            NSArray *l = [NSArray arrayWithObjects:[NSNumber numberWithBool:[mots count] > 1], r, nil];
            [self performSelectorOnMainThread:@selector(vitesseLue:) withObject:l waitUntilDone:NO];
        }
    });
}
- (void)vitesseLue:(NSArray *)l {
    if ([l count] < 2) return;
    bool demandee = [[l objectAtIndex:0] boolValue];
    [info release];
    info = [[l objectAtIndex:1] retain];
    if (!horloge || (tenu && !demandee && dernierSens)) return;
    double v = [objet(info, @"vitesse", [NSNumber class]) doubleValue];
    if (demandee && fabs(v - VITESSES[(int)lround(pos)]) > 0.01) {
        [self carte:@"Refusé" detail:@"Cette app ne le permet pas" image:symbole(@"speedometer")];
        cacherA = maintenant() + 2.5;
        return;
    }
    if (v > 0) for (int i = 0; i < NB_VITESSES; i++) if (fabs(VITESSES[i] - v) < fabs(VITESSES[(int)lround(pos)] - v)) pos = i;
    [self montrerCarte];
}

/* Message court, hors de tout geste (ex. raccourci clavier). */
- (void)proclamer:(NSString *)t detail:(NSString *)d symbole:(NSString *)symb {
    [self cacher];
    garder(&annonce, t);
    garder(&annonceDetail, d);
    annonceIcone = symbole(symb);
    termine = true;
    depart = [NSEvent mouseLocation];
    memset(&anim, 0, sizeof anim);
    if (estDuree(fonction)) [self montrerMinuteur];
    else [self montrerCarte];
    cacherA = maintenant() + 1.6;
    [self montrer];
}

/* ---- musique ---- */

- (double)dureeMorceau { return [objet(info, @"duree", [NSNumber class]) doubleValue]; }

- (double)positionMorceau {
    NSNumber *e = objet(info, @"ecoule", [NSNumber class]);
    if (!e || !([self dureeMorceau] > 0)) return -1; /* ex. radio en direct */
    return fmin([self dureeMorceau], [e doubleValue] + (vue->etat.joue ? maintenant() - infoA : 0));
}

- (void)avancerProgres {
    double p = cible >= 0 ? cible : [self positionMorceau];
    vue->etat.progres = p < 0 ? -1 : fmax(0, fmin(1, p / [self dureeMorceau]));
}

- (void)montrerMusique {
    NSString *titre = objet(info, @"titre", [NSString class]), *artiste = objet(info, @"artiste", [NSString class]);
    NSString *app = objet(info, @"app", [NSString class]);
    NSURL *url = app ? [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:app] : nil;
    garder(&texte1, [titre length] ? titre : app ? @"Titre inconnu" : info ? @"Rien en cours de lecture" : @"…");
    if (cible >= 0) garder(&texte2, [NSString stringWithFormat:@"%@ / %@", duree(cible), duree([self dureeMorceau])]);
    else garder(&texte2, [artiste length] ? artiste : url ? nomApp(url) : nil);
    vue->etat.titre = texte1;
    vue->etat.artiste = texte2;
    vue->etat.logo = url ? iconeDe([url path]) : NULL;
    vue->etat.joue = [objet(info, @"joue", [NSNumber class]) boolValue];
    [self avancerProgres];

    if ([titrePochette isEqualToString:titre]) return;
    garder(&titrePochette, titre); /* nouveau morceau : on oublie l'ancienne image et on demande la nouvelle */
    CGImageRelease(vue->etat.pochette);
    vue->etat.pochette = NULL;
    if ([titre length]) [self demanderPochette:titre essai:0];
}

static dispatch_queue_t fileMusique(void) { /* une demande à la fois, dans l'ordre */
    static dispatch_queue_t file = NULL;
    if (!file) file = dispatch_queue_create("musique", DISPATCH_QUEUE_SERIAL);
    return file;
}

- (void)demanderPochette:(NSString *)titre essai:(int)n {
    dispatch_async(fileMusique(), ^{
        @autoreleasepool {
            NSData *d = lirePochette(titre);
            NSArray *r = [NSArray arrayWithObjects:titre, [NSNumber numberWithInt:n], d, nil]; /* d peut manquer */
            [self performSelectorOnMainThread:@selector(pochetteRecue:) withObject:r waitUntilDone:NO];
        }
    });
}

- (void)pochetteRecue:(NSArray *)r {
    NSString *titre = [r objectAtIndex:0];
    int n = [[r objectAtIndex:1] intValue];
    if (![titrePochette isEqualToString:titre]) return; /* le morceau a changé entre-temps */
    if ([r count] < 3) { /* l'app met parfois un moment à fournir l'image */
        if (n < 3) [self performSelector:@selector(reessayerPochette:) withObject:[NSArray arrayWithObjects:titre, [NSNumber numberWithInt:n + 1], nil] afterDelay:1.2];
        return;
    }
    NSBitmapImageRep *b = [NSBitmapImageRep imageRepWithData:[r objectAtIndex:2]];
    CGImageRelease(vue->etat.pochette);
    vue->etat.pochette = CGImageRetain([b CGImage]);
}
- (void)reessayerPochette:(NSArray *)r {
    if ([titrePochette isEqualToString:[r objectAtIndex:0]]) [self demanderPochette:[r objectAtIndex:0] essai:[[r objectAtIndex:1] intValue]];
}

- (void)musiqueRecue:(NSDictionary *)r {
    demandeEnCours = false;
    if (r) {
        [info release];
        info = [r retain];
        infoA = maintenant();
        if (!tenu) cible = -1;
        [self montrerMusique];
    }
    /* Tant que le volet est visible, on suit les changements de morceau. */
    if (horloge) [self performSelector:@selector(suivreMusique) withObject:nil afterDelay:1.5];
}
- (void)suivreMusique { if (horloge) [self actualiserMusique:@"lire"]; }

- (void)actualiserMusique:(NSString *)ordre {
    if (demandeEnCours && [ordre isEqualToString:@"lire"]) return;
    demandeEnCours = true;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(suivreMusique) object:nil];
    NSArray *mots = [ordre componentsSeparatedByString:@" "];
    dispatch_async(fileMusique(), ^{
        @autoreleasepool {
            NSDictionary *r = interrogerMusique(mots);
            [self performSelectorOnMainThread:@selector(musiqueRecue:) withObject:r waitUntilDone:NO];
        }
    });
}

/* Glissement vif : morceau suivant ou précédent. Glissement lent : on se déplace dans le morceau. */
- (void)glisser:(float)delta {
    if (declenche) return; /* un seul changement de morceau par geste */
    course += delta * config.style[fonction].vitesse;
    double d = [self dureeMorceau], p = [self positionMorceau];
    bool lent = p >= 0 && maintenant() - debutGeste > 0.32;
    if (cible >= 0 || (lent && fabs(course) < 0.16) ) {
        if (cible < 0) cible = p;
        /* Tout le bord = 3 minutes, ou davantage pour un long morceau. */
        cible = fmax(0, fmin(d - 1, cible + delta * config.style[fonction].vitesse * fmax(fmin(d, 180), d / 4)));
        cacherA = maintenant() + 1.5;
        [self montrerMusique];
        return;
    }
    anim.elan = fmax(-30, fmin(30, course * 190));
    if (fabs(course) < 0.16) return;
    declenche = true;
    vue->etat.sens = course > 0 ? 1 : -1;
    vibrer();
    if (modeTest) printf("   => morceau %s\n", course > 0 ? "suivant" : "précédent");
    else [self actualiserMusique:course > 0 ? @"suivant" : @"precedent"];
}

- (void)validerPosition { /* au lever du doigt */
    if (fonction != F_MUSIQUE || cible < 0) return;
    if (modeTest) { printf("   => aller à %s\n", [duree(cible) UTF8String]); cible = -1; return; }
    vibrer();
    [self actualiserMusique:[NSString stringWithFormat:@"aller %.1f", cible]];
}

/* ---- minuteur ---- */

- (int)nombreDeDurees { return fonction == F_MINUTEUR ? NB_MINUTES : fonction == F_EVEIL ? NB_VEILLES : 1; }
- (int)minutes { return fonction == F_MINUTEUR ? MINUTES[(int)lround(pos)] : fonction == F_EVEIL ? VEILLES[(int)lround(pos)] : config.travail; }
- (int)minutesPhase { return phase % 2 == 0 ? config.travail : phase == 7 ? config.repos * 3 : config.repos; } /* pause longue à la fin */

- (void)montrerMinuteur {
    double reste = fin - maintenant();
    vue->etat.logo = NULL;
    if (termine) {
        garder(&texte1, annonce ?: fonction == F_EVEIL ? @"Veille normale" : @"Terminé");
        garder(&texte2, annonce ? annonceDetail : fonction == F_EVEIL ? @"Le Mac peut de nouveau s'endormir" : [NSString stringWithFormat:@"Minuteur de %.0f min", total / 60]);
        vue->etat.reste = 1;
    } else if (fin > 0) {
        bool infini = fin >= SANS_FIN;
        garder(&texte1, infini ? @"Sans limite" : duree(ceil(reste)));
        garder(&texte2, fonction == F_EVEIL ? @"Mac éveillé, clique pour arrêter"
                      : fonction == F_POMODORO ? (phase % 2 ? @"Pause, clique pour arrêter" : [NSString stringWithFormat:@"Travail %d sur 4, clique pour arrêter", phase / 2 + 1])
                      : @"Clique pour arrêter");
        vue->etat.reste = infini ? 1 : fmax(0, fmin(1, reste / fmax(1, total)));
    } else {
        int m = [self minutes];
        garder(&texte1, m == 0 ? @"Sans limite" : m < 60 ? [NSString stringWithFormat:@"%d min", m]
                       : m % 60 ? [NSString stringWithFormat:@"%d h %02d", m / 60, m % 60] : [NSString stringWithFormat:@"%d h", m / 60]);
        garder(&texte2, fonction == F_EVEIL ? @"Clique : le Mac reste éveillé"
                      : fonction == F_POMODORO ? [NSString stringWithFormat:@"Clique : travail, puis %d min de pause", config.repos] : @"Clique pour lancer");
        vue->etat.reste = m == 0 ? 1 : fmin(1, m / (fonction == F_EVEIL ? 480.0 : 60.0));
    }
    if (fin > 0 && !termine && place >= 0 && VERTICALE(place / 2)) /* peu de place sur les côtés */
        garder(&texte2, fonction == F_POMODORO ? (phase % 2 ? @"Pause" : [NSString stringWithFormat:@"Travail %d sur 4", phase / 2 + 1]) : @"Clique pour arrêter");
    vue->etat.duree = texte1;
    vue->etat.consigne = texte2;
}

/* La fin est notée sur le disque : elle survit à une veille ou à un redémarrage. */
- (CFStringRef)cle:(NSString *)quoi {
    NSString *nom = fonction == F_MINUTEUR ? @"Minuteur" : fonction == F_EVEIL ? @"Eveil" : @"Pomodoro";
    return (CFStringRef)[quoi stringByAppendingString:nom];
}
- (void)programmer:(double)quand duree:(double)d {
    fin = quand;
    total = d;
    CFPreferencesSetAppValue([self cle:@"fin"], quand > 0 ? (CFTypeRef)[NSNumber numberWithDouble:quand] : NULL, PREFS);
    CFPreferencesSetAppValue([self cle:@"duree"], quand > 0 ? (CFTypeRef)[NSNumber numberWithDouble:d] : NULL, PREFS);
    CFPreferencesSetAppValue([self cle:@"phase"], quand > 0 ? (CFTypeRef)[NSNumber numberWithInt:phase] : NULL, PREFS);
    CFPreferencesAppSynchronize(PREFS);
    [self armer];
}

- (void)armer {
    [sonnerie invalidate];
    [sonnerie release];
    sonnerie = nil;
    if (fonction == F_EVEIL) {
        if (fin > 0 && !eveil) {
            if (IOPMAssertionCreateWithName(CFSTR("PreventUserIdleDisplaySleep"), 255, CFSTR("Bords du trackpad : garder le Mac éveillé"), &eveil) != 0) eveil = 0;
        } else if (fin <= 0 && eveil) {
            IOPMAssertionRelease(eveil);
            eveil = 0;
        }
    }
    if (fin <= 0 || fin >= SANS_FIN) return;
    sonnerie = [[NSTimer timerWithTimeInterval:fmax(0.5, fin - maintenant()) target:self selector:@selector(sonner:) userInfo:nil repeats:NO] retain];
    [[NSRunLoop currentRunLoop] addTimer:sonnerie forMode:NSRunLoopCommonModes];
}

- (void)reprendreMinuteur {
    id f = [(id)CFPreferencesCopyAppValue([self cle:@"fin"], PREFS) autorelease];
    id d = [(id)CFPreferencesCopyAppValue([self cle:@"duree"], PREFS) autorelease];
    id p = [(id)CFPreferencesCopyAppValue([self cle:@"phase"], PREFS) autorelease];
    if (![f isKindOfClass:[NSNumber class]] || ![d isKindOfClass:[NSNumber class]]) return;
    if (maintenant() - [f doubleValue] > 3600) { [self programmer:0 duree:0]; return; } /* trop vieux */
    fin = [f doubleValue];
    total = [d doubleValue];
    phase = [p isKindOfClass:[NSNumber class]] ? [p intValue] & 7 : 0;
    [self armer];
}

- (void)sonner:(NSTimer *)t {
    (void)t;
    double d = total;
    if (fonction == F_POMODORO) { /* travail et pause s'enchaînent, jusqu'à un clic */
        phase = (phase + 1) & 7;
        int m = [self minutesPhase];
        [self programmer:maintenant() + m * 60 duree:m * 60];
        [self proclamer:phase % 2 ? (phase == 7 ? @"Longue pause" : @"Pause") : @"Au travail" detail:[NSString stringWithFormat:@"%d minutes", m] symbole:@"timer"];
    } else {
        [self programmer:0 duree:0];
        [self cacher];
        total = d;
        termine = true;
        depart = [NSEvent mouseLocation];
        memset(&anim, 0, sizeof anim);
        [self montrerMinuteur];
        [self montrer];
    }
    cacherA = maintenant() + (fonction == F_EVEIL ? 4 : 8);
    if (fonction == F_EVEIL) return;
    for (int i = 0; i < (fonction == F_POMODORO ? 2 : 3); i++) [self performSelector:@selector(tinter) withObject:nil afterDelay:i * 1.4];
}
- (void)tinter {
    [[NSSound soundNamed:@"Glass"] stop];
    [[NSSound soundNamed:@"Glass"] play];
    vibrer();
}

/* ---- gestes ---- */

- (bool)preparer {
    switch (fonction) {
    case F_ECRAN:    valide = trouverEcran(&ecran, &niveau); break;
    case F_CLAVIER:  valide = lireClavier(&niveau); break;
    case F_SON:      valide = lireSon(&niveau); break;
    case F_CHALEUR:  valide = lireChaleur(&niveau); break;
    case F_APPS:     return [self preparerApps];
    case F_EXTERNE:  valide = lireExterne(&niveau); break;
    case F_SORTIE:   return [self preparerSorties];
    case F_FENETRES: case F_RANGER: case F_COPIES: case F_CAPTURE: case F_RACCOURCIS: case F_THEME: case F_AMBIANCE: case F_BRUIT:
        return [self preparerOutils];
    case F_BUREAUX: case F_ONGLETS: case F_ZOOM: case F_VITESSE: case F_INFOS:
        termine = false;
        dernierSens = 0;
        reserve = 0;
        if (besoinAcces(fonction) && !accesAccorde(false)) accesAccorde(true); /* macOS pose la question */
        if (fonction == F_VITESSE) { pos = 2; [self lireVitesse:@"lire"]; }
        if (fonction == F_INFOS) [self relireFiches];
        [self montrerCarte];
        return true;
    case F_MINUTEUR: case F_EVEIL: case F_POMODORO:
        termine = false;
        garder(&annonce, nil);
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(tinter) object:nil];
        [self montrerMinuteur];
        return true;
    case F_MUSIQUE:
        course = 0;
        cible = -1;
        declenche = false;
        vue->etat.sens = 0;
        [self montrerMusique];
        [self actualiserMusique:@"lire"];
        return true;
    }
    ecrit = niveau;
    [self chiffrer];
    return valide;
}

- (void)chiffrer {
    garder(&texte1, config.pourcentage ? [NSString stringWithFormat:@"%.0f %%", niveau * 100] : nil);
    vue->etat.chiffre = texte1;
}

- (void)appliquer:(Demande)d {
    if (d.debut) {
        /* Quartz compte depuis le haut de l'écran principal, AppKit depuis le bas. */
        NSArray *ecrans = [NSScreen screens];
        if ([ecrans count] == 0) return;
        depart = NSMakePoint(d.curseur.x, NSMaxY([[ecrans objectAtIndex:0] frame]) - d.curseur.y);
        debutGeste = maintenant();
        [devant release];
        devant = [[[NSWorkspace sharedWorkspace] frontmostApplication] retain];
        garder(&annonce, nil);
        bool nouveau = horloge == nil;
        if (nouveau) memset(&anim, 0, sizeof anim);
        parti = false;
        valide = [self preparer];
        if (valide && !modeTest) {
            /* L'écran d'accueil coche les gestes réussis. */
            [[NSDistributedNotificationCenter defaultCenter] postNotificationName:NOTIF_GESTE
                                                                           object:[nomsFonctions() objectAtIndex:fonction]
                                                                         userInfo:nil
                                                               deliverImmediately:YES];
            compter([nomsFonctions() objectAtIndex:fonction]);
            if (nouveau && estJauge(fonction)) anim.affiche = niveau;
            [self montrer];
        }
    }
    if (!valide) { tenu = false; return; }
    if (d.debut || d.tenu || tenu) {
        dernierGeste = maintenant();
        cacherA = dernierGeste + (vueClic ? 1.5 : 0.7); /* le temps de cliquer après avoir levé le doigt */
    }
    if (d.delta != 0) {
        if (estJauge(fonction)) [self regler:d.delta];
        else if (fonction == F_MUSIQUE) [self glisser:d.delta];
        else [self defiler:d.delta];
    }
    bool leve = (tenu || d.debut) && !d.tenu;
    tenu = d.tenu;
    if (leve && fonction == F_VITESSE && dernierSens && !modeTest) {
        cacherA = maintenant() + 4;
        [self lireVitesse:[NSString stringWithFormat:@"vitesse %g", VITESSES[(int)lround(pos)]]];
    }
    if (leve) {
        [self validerSortie];
        [self validerBruit];
        [self validerPosition];
    }
    if (d.clic) [self clic];
}

- (void)regler:(float)delta {
    delta *= 1.25f * config.style[fonction].vitesse;
    float mini = fonction == F_ECRAN || fonction == F_EXTERNE ? 0.02f : 0; /* n'éteint jamais complètement l'écran */
    float pas = fonction == F_CHALEUR ? 0.012f : 0.004f;
    niveau = fminf(1, fmaxf(mini, niveau + delta));
    anim.elan = fmax(-14, fmin(14, anim.elan + delta * 60));
    bool bout = niveau == 1 || niveau == mini;
    if (niveau == ecrit || (fabsf(niveau - ecrit) < pas && !bout)) return;
    if (modeTest) printf("   => niveau %.0f %%\n", niveau * 100);
    else if (fonction == F_ECRAN) EcrireLum(ecran, niveau);
    else if (fonction == F_CLAVIER) ecrireClavier(niveau);
    else if (fonction == F_CHALEUR) ecrireChaleur(niveau);
    else if (fonction == F_EXTERNE) ecrireExterne(niveau);
    else ecrireSon(niveau);
    if (bout) vibrer();
    ecrit = niveau;
    [self chiffrer];
}

- (void)defiler:(float)delta {
    bool vert = VERTICALE(place / 2);
    if (!estListe(fonction) && !estDuree(fonction)) { /* carte : des crans réguliers */
        double cran = fonction == F_ZOOM ? 0.08 : fonction == F_BUREAUX || fonction == F_INFOS ? 0.16 : 0.10;
        reserve += delta * config.style[fonction].vitesse;
        while (fabs(reserve) >= cran) {
            int sens = reserve > 0 ? 1 : -1;
            reserve -= sens * cran;
            [self cran:sens];
        }
        return;
    }
    if (estDuree(fonction)) {
        if (fin > 0) return; /* déjà lancé : on ne fait que regarder */
        int avant = (int)lround(pos);
        pos = fmax(0, fmin([self nombreDeDurees] - 1, pos + delta * (vert ? 13 : 20) * config.style[fonction].vitesse));
        if ((int)lround(pos) == avant) return;
        vibrer();
        [self montrerMinuteur];
        if (modeTest) printf("   => %s\n", [texte1 UTF8String]);
        return;
    }
    /* Le trackpad est moins haut que large : même distance pour le doigt, même défilement. */
    double vitesse = fonction != F_APPS && vue->etat.n < 9 ? (vert ? -8 : 12) : (vert ? -14 : 22);
    int avant = vue->etat.choix;
    pos = fmax(0, fmin(vue->etat.n - 1, pos + delta * vitesse * config.style[fonction].vitesse));
    /* Marge autour de la frontière entre deux icônes, pour éviter les hésitations. */
    if (fabs(pos - avant) > 0.6) [self choisir];
    if (vue->etat.choix == avant) return;
    vibrer();
    if (modeTest) printf("   => %s\n", [vue->etat.nom UTF8String]);
}

- (void)clic {
    double m = maintenant();
    if (!valide || m - dernierClic < 0.35) return; /* le même clic peut arriver par deux chemins */
    dernierClic = m;
    if (fonction == F_MUSIQUE) {
        if (!objet(info, @"app", [NSString class])) return;
        bool joue = vue->etat.joue;
        cacherA = m + 1.5;
        vibrer();
        if (modeTest) { printf("   => %s\n", joue ? "pause" : "lecture"); return; }
        [self actualiserMusique:joue ? @"pause" : @"lecture"];
        vue->etat.joue = !joue; /* réponse immédiate ; confirmé par la lecture qui suit */
        return;
    }
    if (estDuree(fonction)) {
        cacherA = m + 1.5;
        vibrer();
        if (modeTest) { printf("   => %s\n", fin > 0 ? "arrêté" : "lancé"); return; }
        phase = 0;
        double d = [self minutes] * 60;
        [self programmer:fin > 0 ? 0 : d > 0 ? m + d : SANS_FIN duree:d];
        [self montrerMinuteur];
        return;
    }
    if (fonction == F_INFOS) {
        vibrer();
        if (modeTest) return;
        valide = tenu = false;
        cacherA = m + 0.3;
        [self ouvrirFiche];
        return;
    }
    if (fonction == F_SORTIE) { [self validerSortie]; return; }
    if (fonction != F_APPS) { [self executerChoix]; return; }
    vibrer();
    valide = tenu = false; /* une seule ouverture par geste */
    Appli *a = [apps objectAtIndex:vue->etat.choix];
    if (modeTest) { printf("   => ouvrirait %s\n", [a->nom UTF8String]); return; }
    ouvertA = m;
    cacherA = m + 0.45;
    [[NSWorkspace sharedWorkspace] openApplicationAtURL:a->url
                                          configuration:[NSWorkspaceOpenConfiguration configuration]
                                      completionHandler:nil];
}

- (void)image:(NSTimer *)t {
    (void)t;
    double m = maintenant();
    if (vueClic && valide && !tenu) { /* doigt levé, puis curseur déplacé : on n'en veut plus */
        NSPoint p = [NSEvent mouseLocation];
        if (hypot(p.x - depart.x, p.y - depart.y) > 30) { valide = false; cacherA = 0; }
    }
    bool visible = tenu || m < cacherA;
    if (!visible && vueClic && !parti) { valide = false; parti = true; detruirePanneau(&attrape); }

    double elan = anim.elan;
    double but = estListe(fonction) ? vue->etat.choix : estJauge(fonction) ? niveau : 0;
    bool encore = avancer(&anim, visible, but, m - dernier);
    if (fonction == F_MUSIQUE) {
        if (tenu && !declenche && cible < 0) anim.elan = elan; /* le contenu reste sous le doigt */
        [self avancerProgres];
    }
    if (estDuree(fonction) && fin > 0 && !termine) [self montrerMinuteur]; /* compte à rebours */
    dernier = m;
    vue->etat.sortie = anim.sortie;
    vue->etat.affiche = anim.affiche;
    vue->etat.elan = anim.elan;
    vue->etat.saut = ouvertA > 0 ? fmin(1, (m - ouvertA) / 0.4) : 0;
    [vue setNeedsDisplay:YES];
    if (!encore) [self cacher];
}
@end

/* ======================== Arrière-plan ======================== */

@interface Chef : NSObject {
@public
    Volet *volets[NB_FONCTIONS];
    bool clavierDispo;
    NSString *devant; /* identifiant de l'app au premier plan */
}
- (void)demarrer;
- (void)traiterDemandes;
- (void)relireReglages:(NSNotification *)n;
- (void)basculer;
- (void)changerAmbiance:(NSString *)nom;
- (void)sauverStats;
@end

static Chef *chef = nil;

static void prevenirApp(NSString *quoi) {
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:NOTIF_ETAT object:quoi userInfo:nil deliverImmediately:YES];
}
static void demanderAmbiance(NSString *nom) { /* après que la barre est rentrée */
    [chef performSelector:@selector(changerAmbiance:) withObject:nom afterDelay:0.8];
}

static void prevenir(void) {
    [chef performSelectorOnMainThread:@selector(traiterDemandes) withObject:nil waitUntilDone:NO];
}

@implementation Chef

- (void)demarrer {
    float k;
    clavierDispo = trouverClavier(&k);
    trouverMoteurs();
    for (int f = 1; f < NB_FONCTIONS; f++) volets[f] = [[Volet alloc] initAvecFonction:f];
    for (int f = 1; f < NB_FONCTIONS; f++) if (estDuree(f)) [volets[f] reprendreMinuteur];
    copies = [[Copies alloc] init];
    trouverTheme();
    [self ecouterClavier];
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                        selector:@selector(demandeApp:)
                                                            name:NOTIF_DEMANDE
                                                          object:nil
                                              suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    [self appDevant:nil];
    [self relireReglages:nil];
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                        selector:@selector(relireReglages:)
                                                            name:NOTIF_REGLAGES
                                                          object:nil
                                              suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                           selector:@selector(appDevant:)
                                                               name:NSWorkspaceDidActivateApplicationNotification
                                                             object:nil];
}

- (void)relireReglages:(NSNotification *)n {
    (void)n;
    [listes release];
    listes = [[Listes alloc] init];
    config = lireConfig(listes);
    for (int f = 1; f < NB_FONCTIONS; f++) [volets[f] cacher];
    pthread_mutex_lock(&verrou);
    memset(demandes, 0, sizeof demandes);
    largeurZone = config.zone;
    pthread_mutex_unlock(&verrou);
    [self majPlaces];
    [self poserRaccourci];
    [copies activer:[self sert:F_COPIES]]; /* on ne regarde les copies que si la fonction est utilisée */
    fichesA = 0;
    /* Prévient la fenêtre de réglages que c'est en place. */
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:NOTIF_OK object:nil userInfo:nil deliverImmediately:YES];
}

/* Cette fonction est-elle placée quelque part, ne serait-ce que dans une app ? */
- (bool)sert:(int)f {
    for (int i = 0; i < NB_ZONES * 2; i++) if (((int *)config.place)[i] == f) return true;
    for (NSString *ident in listes->profils) {
        NSData *d = [listes->profils objectForKey:ident];
        for (int i = 0; i < NB_ZONES * 2; i++) if (((const int *)[d bytes])[i] == f) return true;
    }
    return false;
}

/* Questions de la fenêtre de réglages. */
- (void)demandeApp:(NSNotification *)n {
    NSString *quoi = [n object];
    if ([quoi isEqualToString:@"acces"]) accesAccorde(true);
    if ([quoi isEqualToString:@"effacerStats"]) { [stats release]; stats = [[NSMutableDictionary alloc] init]; ecrireJSON(stats, cheminStats()); }
    if ([quoi isEqualToString:@"stats"]) { if (stats) ecrireJSON(stats, cheminStats()); prevenirApp(@"stats"); return; }
    prevenirApp(accesAccorde(false) ? @"acces:oui" : @"acces:non");
}

- (void)sauverStats { if (stats) ecrireJSON(stats, cheminStats()); }

/* ---- raccourci clavier de l'interrupteur (aucune autorisation nécessaire) ---- */

static EventHotKeyRef raccourciPose = NULL;
static OSStatus surRaccourci(EventHandlerCallRef suite, EventRef e, void *ref) {
    (void)suite; (void)e; (void)ref;
    [chef performSelector:@selector(basculer) withObject:nil afterDelay:0];
    return noErr;
}
- (void)ecouterClavier {
    EventTypeSpec quoi = { kEventClassKeyboard, kEventHotKeyPressed };
    InstallEventHandler(GetApplicationEventTarget(), surRaccourci, 1, &quoi, NULL, NULL);
}
- (void)poserRaccourci {
    if (raccourciPose) { UnregisterEventHotKey(raccourciPose); raccourciPose = NULL; }
    if (config.touche < 0 || !config.modificateurs || modeTest) return;
    EventHotKeyID ident = { 'bord', 1 };
    if (RegisterEventHotKey((UInt32)config.touche, (UInt32)config.modificateurs, ident, GetApplicationEventTarget(), 0, &raccourciPose) != noErr) raccourciPose = NULL;
}
- (void)basculer {
    NSMutableDictionary *r = lireJSON(cheminReglages());
    if (!r) return;
    [r setObject:[NSNumber numberWithBool:!config.actif] forKey:@"actif"];
    if (!ecrireJSON(r, cheminReglages())) return;
    [self relireReglages:nil];
    prevenirApp(@"change");
    [volets[F_INFOS] proclamer:config.actif ? @"Gestes activés" : @"Gestes coupés" detail:@"Bords du trackpad" symbole:config.actif ? @"hand.draw.fill" : @"hand.raised.fill"];
}
- (void)changerAmbiance:(NSString *)nom {
    NSMutableDictionary *r = lireJSON(cheminReglages());
    if (!r || !passerAmbiance(r, nom) || !ecrireJSON(r, cheminReglages())) {
        [volets[F_INFOS] proclamer:@"Ambiance à préparer" detail:@"Ouvre l'app et clique sur Appliquer" symbole:@"slider.horizontal.3"];
        return;
    }
    [self relireReglages:nil];
    prevenirApp(@"change");
}

- (void)appDevant:(NSNotification *)n {
    NSRunningApplication *app = [[n userInfo] objectForKey:NSWorkspaceApplicationKey];
    if (!app) app = [[NSWorkspace sharedWorkspace] frontmostApplication];
    garder(&devant, [app bundleIdentifier]);
    if (listes) [self majPlaces];
}

/* Met en service les emplacements de l'app au premier plan, ou ceux de partout. */
- (void)majPlaces {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(majPlaces) object:nil];
    bool pause = !config.actif || (devant && [listes->exclues containsObject:devant]);
    pthread_mutex_lock(&verrou);
    enPause = pause;
    pthread_mutex_unlock(&verrou);

    int voulu[NB_ZONES][2];
    memcpy(voulu, config.place, sizeof voulu);
    NSData *profil = devant ? [listes->profils objectForKey:devant] : nil;
    if ([profil length] == sizeof voulu) memcpy(voulu, [profil bytes], sizeof voulu);
    for (int z = 0; z < NB_ZONES; z++)
        for (int m = 0; m < 2; m++)
            if (voulu[z][m] == F_CLAVIER && !clavierDispo) voulu[z][m] = F_RIEN;

    pthread_mutex_lock(&verrou);
    bool pareil = memcmp(placesActives, voulu, sizeof voulu) == 0;
    pthread_mutex_unlock(&verrou);
    if (pareil) return;
    /* Une animation est en cours (ex. l'app qu'on vient d'ouvrir) : on attend qu'elle finisse. */
    for (int f = 1; f < NB_FONCTIONS; f++)
        if (volets[f]->horloge) {
            [self performSelector:@selector(majPlaces) withObject:nil afterDelay:0.2];
            return;
        }

    for (int f = 1; f < NB_FONCTIONS; f++) volets[f]->place = -1;
    for (int z = 0; z < NB_ZONES; z++)
        for (int m = 0; m < 2; m++) {
            Volet *v = volets[voulu[z][m]]; /* volets[F_RIEN] vaut nil */
            if (!v || v->place >= 0) continue;
            v->entier = voulu[z][0] == voulu[z][1];
            v->place = z * 2 + (v->entier ? 0 : m);
        }
    pthread_mutex_lock(&verrou);
    memcpy(placesActives, voulu, sizeof placesActives);
    memset(demandes, 0, sizeof demandes);
    pthread_mutex_unlock(&verrou);
    for (int f = 1; f < NB_FONCTIONS; f++) [volets[f] performSelector:@selector(precharger) withObject:nil afterDelay:0.5];
}

- (void)traiterDemandes {
    Demande d[NB_ZONES * 2];
    pthread_mutex_lock(&verrou);
    memcpy(d, demandes, sizeof d);
    for (int i = 0; i < NB_ZONES * 2; i++) {
        demandes[i].debut = demandes[i].clic = false;
        demandes[i].delta = 0;
    }
    pthread_mutex_unlock(&verrou);
    for (int f = 1; f < NB_FONCTIONS; f++)
        if (volets[f]->place >= 0) [volets[f] appliquer:d[volets[f]->place]];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(sauverStats) object:nil];
    [self performSelector:@selector(sauverStats) withObject:nil afterDelay:5];
}
@end

/* ---- Réveil et branchement : on quitte, macOS relance le programme aussitôt ---- */

static io_connect_t portEnergie;

static void relancer(void) {
    if (modeTest) return;
    [chef sauverStats];
    sleep(2);
    exit(1);
}

static void surEnergie(void *ref, io_service_t service, natural_t type, void *arg) {
    (void)ref; (void)service;
    if (type == kIOMessageCanSystemSleep || type == kIOMessageSystemWillSleep)
        IOAllowPowerChange(portEnergie, (long)arg);
    else if (type == kIOMessageSystemHasPoweredOn)
        relancer();
}

static int vider(io_iterator_t it) {
    int n = 0;
    io_object_t o;
    while ((o = IOIteratorNext(it))) { IOObjectRelease(o); n++; }
    return n;
}

static void surBranchement(void *ref, io_iterator_t it) {
    (void)ref;
    if (vider(it) > 0) relancer();
}

static int verifier(void) {
    CGDirectDisplayID e;
    float l, k, v;
    int trackpads = 0;
    CFArrayRef liste = MTDeviceCreateList_();
    for (CFIndex i = 0; liste && i < CFArrayGetCount(liste); i++)
        trackpads += estTrackpad((Appareil)CFArrayGetValueAtIndex(liste, i));
    bool ok = trouverEcran(&e, &l);
    printf("  Trackpad détecté     : %s\n", trackpads ? "oui" : "NON");
    if (ok) printf("  Écran réglable       : oui (actuellement %.0f %%)\n", l * 100);
    else printf("  Écran réglable       : NON\n");
    if (trouverClavier(&k)) printf("  Clavier rétroéclairé : oui (actuellement %.0f %%)\n", k * 100);
    else printf("  Clavier rétroéclairé : NON\n");
    if (lireSon(&v)) printf("  Son réglable         : oui (actuellement %.0f %%)\n", v * 100);
    else printf("  Son réglable         : NON pour la sortie audio actuelle\n");
    int courante, nb;
    Sortie sorties[32];
    nb = toutesSorties(sorties, 32, &courante, lireJumeles());
    printf("  Sorties audio        : %d\n", nb);
    for (int i = 0; i < nb; i++)
        printf("      %s%s\n", sorties[i].nom, i == courante ? " (en service)" : sorties[i].id ? "" : " (Bluetooth, à connecter)");
    AudioObjectID ec = ecouteursBruit();
    printf("  Réduction de bruit   : %s\n", ec ? "oui" : "aucun écouteur compatible connecté");
    if (lireChaleur(&v)) printf("  Chaleur de l'écran   : oui (actuellement %.0f %%)\n", v * 100);
    else printf("  Chaleur de l'écran   : NON sur ce Mac\n");
    printf("  Écran externe        : %s\n", lireExterne(&v) ? (ecranApple ? "oui (Apple)" : "oui (par le câble)") : "aucun réglable");
    printf("  Mode sombre          : %s\n", trouverTheme() ? "oui" : "NON");
    printf("  Vibration            : %s\n", trouverMoteurs() ? "oui" : "moteur du trackpad introuvable");
    printf("  Applications du Dock : %lu\n", (unsigned long)[lireDock() count]);
    NSDictionary *m = interrogerMusique([NSArray arrayWithObject:@"lire"]);
    NSString *titre = objet(m, @"titre", [NSString class]);
    printf("  Musique              : %s\n", !m ? "NON (lecture impossible)" : titre ? [titre UTF8String] : "oui (rien en cours)");
    if (titre) printf("  Pochette             : %s\n", lirePochette(titre) ? "oui" : "non fournie pour ce morceau");
    return trackpads && ok ? 0 : 1;
}

static void arrierePlan(void) {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory]; /* pas d'icône dans le Dock */
    /* Empêche macOS de ralentir le programme ; n'empêche pas la mise en veille. */
    [[[NSProcessInfo processInfo] beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
                                                   reason:@"Gestes du trackpad"] retain];
    chef = [[Chef alloc] init];
    [chef demarrer];

    IONotificationPortRef port = IONotificationPortCreate(MACH_PORT_NULL);
    io_iterator_t it;
    CFRunLoopAddSource(CFRunLoopGetCurrent(), IONotificationPortGetRunLoopSource(port), kCFRunLoopDefaultMode);
    if (IOServiceAddMatchingNotification(port, kIOFirstMatchNotification, IOServiceMatching("AppleMultitouchDevice"),
                                         surBranchement, NULL, &it) == KERN_SUCCESS)
        vider(it); /* appareils déjà présents ; arme aussi la notification */

    IONotificationPortRef portE;
    io_object_t notif;
    portEnergie = IORegisterForSystemPower(NULL, &portE, surEnergie, &notif);
    if (portEnergie != MACH_PORT_NULL)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), IONotificationPortGetRunLoopSource(portE), kCFRunLoopDefaultMode);

    demarrerTrackpads();
    if (modeTest) printf("Mode test : rien n'est modifié. Glisse un doigt sur un bord. Ctrl-C pour quitter.\n");
    [NSApp run];
}

