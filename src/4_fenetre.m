/* ======================== Fenêtre de réglages ======================== */
/* L'interface est une page (interface.html, dans l'app) ; ici, on fait le lien avec le Mac. */

/* L'app s'installe toute seule : à l'ouverture, elle vérifie que le programme en arrière-plan
   est en place et à jour, et le met en place sinon. Rien à taper. */

static NSString *cheminPlist(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents/" NOM_SERVICE ".plist"];
}
/* Une vraie petite app : macOS peut ainsi lui donner l'autorisation Accessibilité sous son nom. */
static NSString *cheminGestes(void) { return [dossierApp() stringByAppendingPathComponent:@"Gestes.app"]; }
static NSString *cheminFond(void) { return [cheminGestes() stringByAppendingPathComponent:@"Contents/MacOS/gestes"]; }

static int executer(NSString *outil, NSArray *args) {
    NSTask *t = [[[NSTask alloc] init] autorelease];
    [t setExecutableURL:[NSURL fileURLWithPath:outil]];
    [t setArguments:args];
    [t setStandardOutput:[NSFileHandle fileHandleWithNullDevice]];
    [t setStandardError:[NSFileHandle fileHandleWithNullDevice]];
    if (![t launchAndReturnError:NULL]) return -1;
    [t waitUntilExit];
    return [t terminationStatus];
}
static NSString *session(void) { return [NSString stringWithFormat:@"gui/%u", getuid()]; }
static NSString *service(void) { return [session() stringByAppendingString:@"/" NOM_SERVICE]; }
static bool fondCharge(void) { return executer(@"/bin/launchctl", [NSArray arrayWithObjects:@"print", service(), nil]) == 0; }

static void arreterFond(void) {
    executer(@"/bin/launchctl", [NSArray arrayWithObjects:@"bootout", service(), nil]);
    for (int i = 0; i < 20 && fondCharge(); i++) usleep(250000);
}

/* Copie un fichier de l'app ; false en cas d'échec. */
static bool poser(NSString *de, NSString *vers, int droits) {
    NSData *d = [NSData dataWithContentsOfFile:de];
    if (!d || ![d writeToFile:vers atomically:YES]) return false;
    return chmod([vers fileSystemRepresentation], droits) == 0;
}

/* Copie une app fichier par fichier. */
static bool poserApp(NSString *de, NSString *vers) {
    NSFileManager *f = [NSFileManager defaultManager];
    [f removeItemAtPath:vers error:NULL];
    for (NSString *p in [f subpathsAtPath:de]) {
        NSString *source = [de stringByAppendingPathComponent:p], *but = [vers stringByAppendingPathComponent:p];
        BOOL dossier = NO;
        [f fileExistsAtPath:source isDirectory:&dossier];
        if (dossier) { if (![f createDirectoryAtPath:but withIntermediateDirectories:YES attributes:nil error:NULL]) return false; }
        else if (!poser(source, but, [p hasPrefix:@"Contents/MacOS/"] ? 0755 : 0644)) return false;
    }
    return true;
}

/* Renvoie nil si tout est en place, sinon un message pour la personne. */
static NSString *mettreEnPlace(bool forcer, bool verifierMac) {
    NSFileManager *f = [NSFileManager defaultManager];
    NSString *gestes = [[NSBundle mainBundle] pathForResource:@"Gestes" ofType:@"app"];
    NSString *lib = [[NSBundle mainBundle] pathForResource:@"pochette" ofType:@"dylib"];
    NSString *libIci = [dossierApp() stringByAppendingPathComponent:@"pochette.dylib"];
    NSString *fond = [gestes stringByAppendingPathComponent:@"Contents/MacOS/gestes"];
    if (!gestes || ![f fileExistsAtPath:fond]) return @"L'app est incomplète. Télécharge-la de nouveau.";

    NSArray *commande = [NSArray arrayWithObjects:cheminFond(), @"--fond", nil];
    bool memeProgramme = [f contentsEqualAtPath:gestes andPath:cheminGestes()];
    bool pareil = memeProgramme && (!lib || [f contentsEqualAtPath:lib andPath:libIci]) &&
                  [[[NSDictionary dictionaryWithContentsOfFile:cheminPlist()] objectForKey:@"ProgramArguments"] isEqual:commande];
    if (pareil && !forcer && fondCharge()) return nil;

    if (verifierMac && executer([[NSBundle mainBundle] executablePath], [NSArray arrayWithObject:@"--verifier"]) != 0) /* même programme */
        return @"Ce Mac n'est pas compatible : trackpad ou réglage de l'écran introuvable.";
    arreterFond();
    [f createDirectoryAtPath:dossierApp() withIntermediateDirectories:YES attributes:nil error:NULL];
    [f createDirectoryAtPath:[cheminPlist() stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:NULL];
    if (!memeProgramme) {
        /* macOS lie ses autorisations à la version exacte du programme : après une mise à jour, les
           anciennes restent affichées mais ne marchent plus. On les efface pour qu'il redemande. */
        if ([f fileExistsAtPath:cheminGestes()]) executer(@"/usr/bin/tccutil", [NSArray arrayWithObjects:@"reset", @"All", @"local.bords-du-trackpad.fond", nil]);
        if (!poserApp(gestes, cheminGestes())) return @"Impossible de copier le programme sur ce Mac.";
    }
    if (lib) poser(lib, libIci, 0755); /* facultatif : pochettes d'album */
    [f removeItemAtPath:[dossierApp() stringByAppendingPathComponent:@"luminosite-trackpad"] error:NULL]; /* anciennes versions */
    [f removeItemAtPath:[dossierApp() stringByAppendingPathComponent:@"luminosite-trackpad.m"] error:NULL];

    NSNumber *oui = [NSNumber numberWithBool:YES], *non = [NSNumber numberWithBool:NO];
    NSDictionary *plist = [NSDictionary dictionaryWithObjectsAndKeys:
        @NOM_SERVICE, @"Label", commande, @"ProgramArguments", oui, @"RunAtLoad",
        [NSDictionary dictionaryWithObject:non forKey:@"SuccessfulExit"], @"KeepAlive",
        @"Interactive", @"ProcessType", @"Aqua", @"LimitLoadToSessionType", nil];
    if (![plist writeToFile:cheminPlist() atomically:YES]) return @"Impossible d'enregistrer le démarrage automatique.";
    NSArray *charger_ = [NSArray arrayWithObjects:@"bootstrap", session(), cheminPlist(), nil];
    if (executer(@"/bin/launchctl", charger_) != 0) {
        sleep(2);
        if (executer(@"/bin/launchctl", charger_) != 0 && !fondCharge()) return @"Le programme en arrière-plan n'a pas démarré. Redémarre ton Mac, puis rouvre l'app.";
    }
    return nil;
}

@interface Fenetre : NSObject <NSApplicationDelegate, WKScriptMessageHandler> {
    NSWindow *fenetre;
    WKWebView *page;
    int essai; /* attente de la réponse du programme en arrière-plan ; 0 = aucune */
}
@end

@implementation Fenetre

- (void)appeler:(NSString *)fonction avec:(id)valeur {
    NSData *d = [NSJSONSerialization dataWithJSONObject:[NSArray arrayWithObject:valeur ? valeur : [NSNull null]] options:0 error:NULL];
    NSString *json = [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease];
    [page evaluateJavaScript:[NSString stringWithFormat:@"%@.apply(null, %@)", fonction, json] completionHandler:nil];
}

- (NSString *)imageDe:(NSURL *)url {
    CGImageRef i = url ? iconeDe([url path]) : NULL;
    if (!i) return @"";
    NSBitmapImageRep *b = [[[NSBitmapImageRep alloc] initWithCGImage:i] autorelease];
    NSData *d = [b representationUsingType:NSBitmapImageFileTypePNG properties:[NSDictionary dictionary]];
    return [@"data:image/png;base64," stringByAppendingString:[d base64EncodedStringWithOptions:0]];
}

- (NSDictionary *)avecIcones:(NSDictionary *)r { /* partout où une app est citée, on joint son icône */
    NSMutableArray *toutes = [NSMutableArray array];
    [toutes addObjectsFromArray:objet(r, @"exclues", [NSArray class]) ?: [NSArray array]];
    [toutes addObjectsFromArray:objet(r, @"profils", [NSArray class]) ?: [NSArray array]];
    [toutes addObjectsFromArray:objet(objet(r, @"apps", [NSDictionary class]), @"liste", [NSArray class]) ?: [NSArray array]];
    for (id app in toutes) {
        NSString *ident = objet(app, @"id", [NSString class]);
        NSURL *url = ident ? [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:ident] : nil;
        if ([app isKindOfClass:[NSMutableDictionary class]]) [app setObject:[self imageDe:url] forKey:@"icone"];
    }
    return r;
}
- (void)envoyerReglagesPour:(NSString *)fonctionPage { [self appeler:fonctionPage avec:[self avecIcones:lireJSON(cheminReglages())]]; }
- (void)envoyerReglages { [self envoyerReglagesPour:@"recevoirReglages"]; }

- (void)userContentController:(WKUserContentController *)u didReceiveScriptMessage:(WKScriptMessage *)m {
    (void)u;
    NSString *action = objet([m body], @"action", [NSString class]);
    if ([action isEqualToString:@"pret"]) {
        [self envoyerReglages];
        [self appeler:@"demarrer" avec:[NSDictionary dictionaryWithObjectsAndKeys:
            [NSNumber numberWithBool:![[NSUserDefaults standardUserDefaults] boolForKey:@"accueilVu"]], @"premiere",
            [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"?", @"version", nil]];
        [self installer:false];
    }
    else if ([action isEqualToString:@"demande"]) [self demander:objet([m body], @"quoi", [NSString class]) ?: @"etat"];
    else if ([action isEqualToString:@"exporter"]) [self exporter:objet([m body], @"reglages", [NSDictionary class])];
    else if ([action isEqualToString:@"importer"]) [self importer];
    else if ([action isEqualToString:@"ville"]) [self chercherVille:objet([m body], @"nom", [NSString class]) ?: @""];
    else if ([action isEqualToString:@"sorties"]) [self listerPourPage];
    else if ([action isEqualToString:@"choisirSortie"]) [self choisirSortieNommee:objet([m body], @"cle", [NSString class])];
    else if ([action isEqualToString:@"accueilVu"]) [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"accueilVu"];
    else if ([action isEqualToString:@"relancer"]) [self installer:true];
    else if ([action isEqualToString:@"desinstaller"]) [self desinstaller];
    else if ([action isEqualToString:@"ajouterApp"]) [self choisirApps:objet([m body], @"but", [NSString class])];
    else if ([action isEqualToString:@"vibrer"]) [self essayerVibration:objet([m body], @"force", [NSNumber class])];
    else if ([action isEqualToString:@"appliquer"]) [self enregistrer:objet([m body], @"reglages", [NSDictionary class])];
}

static NSString *cleSortie(const Sortie *s) { /* reconnaît la même sortie d'une liste à l'autre */
    return s->adresse[0] ? [NSString stringWithUTF8String:s->adresse] : [NSString stringWithFormat:@"%u", s->id];
}
static NSArray *sortiesPourPage(void) {
    Sortie s[32];
    int courante, n = toutesSorties(s, 32, &courante, lireJumeles());
    NSMutableArray *l = [NSMutableArray array];
    for (int i = 0; i < n; i++)
        [l addObject:[NSDictionary dictionaryWithObjectsAndKeys:[NSString stringWithUTF8String:s[i].nom], @"nom", cleSortie(&s[i]), @"cle",
            i == courante ? @"active" : s[i].id ? @"prete" : @"absente", @"etat", nil]];
    return l;
}
- (void)listerPourPage {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool { [self performSelectorOnMainThread:@selector(sortiesLues:) withObject:sortiesPourPage() waitUntilDone:NO]; }
    });
}
- (void)sortiesLues:(NSArray *)l { [self appeler:@"recevoirSorties" avec:[NSDictionary dictionaryWithObjectsAndKeys:l, @"liste", nil]]; }
- (void)choisirSortieNommee:(NSString *)cle {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            Sortie s[32];
            int courante, n = toutesSorties(s, 32, &courante, lireJumeles()), code = R_INTROUVABLE;
            for (int i = 0; i < n; i++)
                if ([cleSortie(&s[i]) isEqualToString:cle]) { code = i == courante ? R_OK_ : changerSortie(s[i]); break; }
            static NSString *const mots[] = { @"ok", @"gardee", @"introuvable", @"refus" };
            NSDictionary *r = [NSDictionary dictionaryWithObjectsAndKeys:sortiesPourPage(), @"liste", mots[code], @"resultat", nil];
            [self performSelectorOnMainThread:@selector(sortieChoisie:) withObject:r waitUntilDone:NO];
        }
    });
}
- (void)sortieChoisie:(NSDictionary *)r { [self appeler:@"recevoirSorties" avec:r]; }

- (void)installer:(bool)forcer {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            NSString *erreur = mettreEnPlace(forcer, true);
            [self performSelectorOnMainThread:@selector(installationFinie:) withObject:erreur waitUntilDone:NO];
        }
    });
}
- (void)installationFinie:(NSString *)erreur { [self appeler:@"etatFond" avec:erreur]; } /* nil = en marche */

/* Demandé et confirmé dans la fenêtre : enlève tout, puis met l'app à la corbeille. */
- (void)desinstaller {
    arreterFond();
    NSFileManager *f = [NSFileManager defaultManager];
    [f removeItemAtPath:cheminPlist() error:NULL];
    for (NSString *nom in [NSArray arrayWithObjects:@"Gestes.app", @"pochette.dylib", @"reglages.json", @"statistiques.json", nil])
        [f removeItemAtPath:[dossierApp() stringByAppendingPathComponent:nom] error:NULL];
    rmdir([dossierApp() fileSystemRepresentation]); /* seulement s'il est vide */
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"accueilVu"];
    [[NSWorkspace sharedWorkspace] recycleURLs:[NSArray arrayWithObject:[[NSBundle mainBundle] bundleURL]]
                             completionHandler:^(NSDictionary *d, NSError *e) {
        (void)d; (void)e;
        [NSApp performSelectorOnMainThread:@selector(terminate:) withObject:nil waitUntilDone:NO];
    }];
}

- (void)geste:(NSNotification *)n { [self appeler:@"gesteFait" avec:[n object]]; }

/* Nouvelles du programme en arrière-plan. */
- (void)etat:(NSNotification *)n {
    NSString *quoi = [n object];
    if ([quoi hasPrefix:@"acces:"]) [self appeler:@"etatAcces" avec:[NSNumber numberWithBool:[quoi isEqualToString:@"acces:oui"]]];
    else if ([quoi isEqualToString:@"stats"]) [self appeler:@"recevoirStats" avec:lireJSON(cheminStats()) ?: [NSDictionary dictionary]];
    else if ([quoi isEqualToString:@"change"]) [self envoyerReglagesPour:@"rechargerReglages"]; /* raccourci clavier ou ambiance */
}
- (void)demander:(NSString *)quoi {
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:NOTIF_DEMANDE object:quoi userInfo:nil deliverImmediately:YES];
}

- (void)exporter:(NSDictionary *)r {
    NSSavePanel *p = [NSSavePanel savePanel];
    [p setNameFieldStringValue:@"Mes bords du trackpad.json"];
    [p beginSheetModalForWindow:fenetre completionHandler:^(NSModalResponse ok) {
        if (ok == NSModalResponseOK) [self appeler:@"dire" avec:ecrireJSON(r, [[p URL] path]) ? @"Réglages exportés." : @"L'export a échoué."];
    }];
}
- (void)importer {
    NSOpenPanel *p = [NSOpenPanel openPanel];
    [p setMessage:@"Choisis un fichier de réglages exporté depuis Bords du trackpad"];
    [p beginSheetModalForWindow:fenetre completionHandler:^(NSModalResponse ok) {
        if (ok != NSModalResponseOK) return;
        NSDictionary *r = lireJSON([[p URL] path]);
        if (objet(r, @"bords", [NSDictionary class]) && objet(r, @"fonctions", [NSDictionary class])) [self appeler:@"importerReglages" avec:[self avecIcones:r]];
        else [self appeler:@"dire" avec:@"Ce fichier ne contient pas de réglages."];
    }];
}
- (void)chercherVille:(NSString *)nom {
    NSString *q = [nom stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet alphanumericCharacterSet]];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        @autoreleasepool {
            NSData *d = telecharger([NSString stringWithFormat:@"https://geocoding-api.open-meteo.com/v1/search?count=5&language=fr&name=%@", q]);
            id r = [d length] ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
            [self performSelectorOnMainThread:@selector(villes:) withObject:r waitUntilDone:NO];
        }
    });
}
- (void)villes:(id)r { [self appeler:@"recevoirVilles" avec:r]; }

- (void)essayerVibration:(NSNumber *)force {
    /* Sans moteur accessible, on le dit au lieu de laisser croire que tout va bien. */
    [self appeler:@"resultatVibration" avec:[NSNumber numberWithBool:vibrerForce([force intValue])]];
}

- (void)choisirApps:(NSString *)but {
    NSOpenPanel *p = [NSOpenPanel openPanel];
    [p setDirectoryURL:[NSURL fileURLWithPath:@"/Applications"]];
    [p setAllowsMultipleSelection:YES];
    [p setMessage:[but isEqualToString:@"exclues"] ? @"Choisis les apps dans lesquelles couper les gestes"
                 : [but isEqualToString:@"profils"] ? @"Choisis l'app qui aura ses propres emplacements"
                 : @"Choisis les apps à mettre dans la barre"];
    [p setPrompt:@"Ajouter"];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [p setAllowedFileTypes:[NSArray arrayWithObject:@"app"]];
#pragma clang diagnostic pop
    [p beginSheetModalForWindow:fenetre completionHandler:^(NSModalResponse r) {
        if (r != NSModalResponseOK) return;
        NSMutableArray *liste = [NSMutableArray array];
        for (NSURL *url in [p URLs]) {
            NSString *ident = [[NSBundle bundleWithURL:url] bundleIdentifier];
            if (!ident) continue;
            [liste addObject:[NSDictionary dictionaryWithObjectsAndKeys:ident, @"id", nomApp(url), @"nom", [url path], @"chemin", [self imageDe:url], @"icone", nil]];
        }
        [self appeler:@"appsChoisies" avec:[NSDictionary dictionaryWithObjectsAndKeys:liste, @"apps", but ? but : @"exclues", @"but", nil]];
    }];
}

- (void)resultat:(NSString *)texteErreur { /* nil = réussi */
    essai = 0;
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [self appeler:@"resultatApplication" avec:texteErreur];
}

- (void)prevenirArrierePlan {
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:NOTIF_REGLAGES object:nil userInfo:nil deliverImmediately:YES];
}

- (void)enregistrer:(NSDictionary *)r {
    NSData *d = r ? [NSJSONSerialization dataWithJSONObject:r options:NSJSONWritingPrettyPrinted error:NULL] : nil;
    [[NSFileManager defaultManager] createDirectoryAtPath:dossierApp() withIntermediateDirectories:YES attributes:nil error:NULL];
    if (!d || ![d writeToFile:cheminReglages() atomically:YES]) {
        [self resultat:@"Impossible d'enregistrer les réglages."];
        return;
    }
    essai = 1;
    [self prevenirArrierePlan];
    [self performSelector:@selector(relance) withObject:nil afterDelay:1.5];
}

/* Pas de réponse : le programme en arrière-plan est peut-être arrêté, on le démarre. */
- (void)relance {
    if (essai == 2) {
        [self resultat:@"Réglages enregistrés, mais le programme en arrière-plan ne répond pas. Ouvre Aide, puis Relancer."];
        return;
    }
    essai = 2;
    [self installer:true];
    [self performSelector:@selector(relance) withObject:nil afterDelay:12];
}

- (void)enPlace:(NSNotification *)n {
    (void)n;
    if (essai) [self resultat:nil];
}

static void menu(NSMenu *barre, NSString *titre, NSArray *lignes) {
    NSMenuItem *racine = [barre addItemWithTitle:titre action:NULL keyEquivalent:@""];
    NSMenu *m = [[[NSMenu alloc] initWithTitle:titre] autorelease];
    for (NSArray *l in lignes)
        [m addItemWithTitle:[l objectAtIndex:0] action:NSSelectorFromString([l objectAtIndex:1]) keyEquivalent:[l objectAtIndex:2]];
    [racine setSubmenu:m];
}

- (void)applicationDidFinishLaunching:(NSNotification *)n {
    (void)n;
    NSMenu *barre = [[[NSMenu alloc] init] autorelease];
    menu(barre, @"Bords du trackpad", [NSArray arrayWithObjects:
        [NSArray arrayWithObjects:@"Masquer", @"hide:", @"h", nil],
        [NSArray arrayWithObjects:@"Quitter les réglages", @"terminate:", @"q", nil], nil]);
    menu(barre, @"Édition", [NSArray arrayWithObjects:
        [NSArray arrayWithObjects:@"Couper", @"cut:", @"x", nil], [NSArray arrayWithObjects:@"Copier", @"copy:", @"c", nil],
        [NSArray arrayWithObjects:@"Coller", @"paste:", @"v", nil], [NSArray arrayWithObjects:@"Tout sélectionner", @"selectAll:", @"a", nil], nil]);
    menu(barre, @"Fenêtre", [NSArray arrayWithObjects:
        [NSArray arrayWithObjects:@"Fermer", @"performClose:", @"w", nil],
        [NSArray arrayWithObjects:@"Réduire", @"performMiniaturize:", @"m", nil], nil]);
    [NSApp setMainMenu:barre];

    [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                        selector:@selector(enPlace:)
                                                            name:NOTIF_OK
                                                          object:nil
                                              suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];

    [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                        selector:@selector(geste:)
                                                            name:NOTIF_GESTE
                                                          object:nil
                                              suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];

    [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                        selector:@selector(etat:)
                                                            name:NOTIF_ETAT
                                                          object:nil
                                              suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];

    WKWebViewConfiguration *c = [[[WKWebViewConfiguration alloc] init] autorelease];
    [[c userContentController] addScriptMessageHandler:self name:@"mac"];
    NSRect r = NSMakeRect(0, 0, 1040, 800);
    page = [[WKWebView alloc] initWithFrame:r configuration:c];
    fenetre = [[NSWindow alloc] initWithContentRect:r
                                          styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                    NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    [fenetre setReleasedWhenClosed:NO];
    [fenetre setTitle:@"Bords du trackpad"];
    [fenetre setContentMinSize:NSMakeSize(860, 600)];
    [fenetre setContentView:page];
    [fenetre center];
    NSURL *html = [[NSBundle mainBundle] URLForResource:@"interface" withExtension:@"html"];
    if (html) [page loadFileURL:html allowingReadAccessToURL:[html URLByDeletingLastPathComponent]];
    [fenetre makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)a { (void)a; return YES; }
@end

/* Écrit les images de l'icône dans un dossier .iconset (utilisé par l'installeur). */
static int ecrireIcones(NSString *dossier) {
    [[NSFileManager defaultManager] createDirectoryAtPath:dossier withIntermediateDirectories:YES attributes:nil error:NULL];
    static const int tailles[] = { 16, 32, 128, 256, 512 };
    CGColorSpaceRef rvb = CGColorSpaceCreateDeviceRGB();
    for (int i = 0; i < 5; i++)
        for (int k = 1; k <= 2; k++) {
            int t = tailles[i] * k;
            CGContextRef g = CGBitmapContextCreate(NULL, t, t, 8, 0, rvb, (uint32_t)kCGImageAlphaPremultipliedLast);
            if (!g) return 1;
            CGContextScaleCTM(g, t / 1024.0, t / 1024.0);
            dessinerIcone(g);
            CGImageRef image = CGBitmapContextCreateImage(g);
            NSBitmapImageRep *b = [[[NSBitmapImageRep alloc] initWithCGImage:image] autorelease];
            NSString *nom = [NSString stringWithFormat:@"icon_%dx%d%@.png", tailles[i], tailles[i], k == 2 ? @"@2x" : @""];
            [[b representationUsingType:NSBitmapImageFileTypePNG properties:[NSDictionary dictionary]]
                writeToFile:[dossier stringByAppendingPathComponent:nom] atomically:YES];
            CGImageRelease(image);
            CGContextRelease(g);
        }
    CGColorSpaceRelease(rvb);
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IOLBF, 0);
        const char *mode = argc > 1 ? argv[1] : "";
        if (!strcmp(mode, "--icone") && argc > 2) return ecrireIcones([NSString stringWithUTF8String:argv[2]]);
        if (!strcmp(mode, "--bluetooth") && argc > 3) return enfantBluetooth(argv[2], argv[3]);
        if (!strcmp(mode, "--agenda")) return enfantAgenda();
        if (!strcmp(mode, "--installer")) { /* appelé par l'installeur, depuis l'app en place */
            NSString *erreur = mettreEnPlace(false, false);
            if (erreur) printf("%s\n", [erreur UTF8String]);
            return erreur ? 1 : 0;
        }
        bool verif = !strcmp(mode, "--verifier");
        modeTest = !strcmp(mode, "--test");
        if (verif || modeTest || !strcmp(mode, "--fond")) {
            /* Code 0 = arrêt définitif (launchd ne relance pas en boucle). */
            if (!charger()) {
                fprintf(stderr, "Cette version de macOS ne fournit pas les fonctions nécessaires.\n");
                return verif ? 1 : 0;
            }
            if (verif) return verifier();
            arrierePlan();
            return 0;
        }
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp setDelegate:[[Fenetre alloc] init]];
        [NSApp run];
    }
    return 0;
}
