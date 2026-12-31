// Bords du trackpad : glisser un doigt le long d'un bord règle l'écran, le clavier, le son,
// la musique ou fait défiler les applications. Un seul programme, deux usages :
//   --fond   : tourne en arrière-plan (lancé par macOS au démarrage)
//   (rien)   : ouvre la fenêtre de réglages
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
#include <ApplicationServices/ApplicationServices.h>
#include <Carbon/Carbon.h>
#include <CoreAudio/CoreAudio.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOMessage.h>
#include <IOKit/ps/IOPSKeys.h>
#include <IOKit/ps/IOPowerSources.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <ctype.h>
#include <dlfcn.h>
#include <math.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define NOM_SERVICE "local.luminosite-trackpad"
#define NOTIF_REGLAGES @"local.luminosite-trackpad.reglages"
#define NOTIF_OK @"local.luminosite-trackpad.ok"
#define NOTIF_GESTE @"local.luminosite-trackpad.geste" /* un geste vient d'être fait (objet = fonction) */
#define NOTIF_DEMANDE @"local.luminosite-trackpad.demande" /* de la fenêtre vers le fond */
#define NOTIF_ETAT @"local.luminosite-trackpad.etat"       /* du fond vers la fenêtre */
#define PREFS CFSTR(NOM_SERVICE)

/* ======================== Réglages ======================== */

enum { GAUCHE, DROITE, BAS, HAUT, NB_ZONES };
enum { F_RIEN, F_ECRAN, F_CLAVIER, F_SON, F_MUSIQUE, F_APPS, F_SORTIE, F_MINUTEUR, F_CHALEUR,
       F_FENETRES, F_RANGER, F_BUREAUX, F_ONGLETS, F_ZOOM, F_COPIES, F_CAPTURE, F_RACCOURCIS, F_THEME,
       F_EVEIL, F_EXTERNE, F_VITESSE, F_INFOS, F_POMODORO, F_AMBIANCE, F_BRUIT, NB_FONCTIONS };
enum { A_GOUTTE, A_VERRE, A_FINE };
/* Trois familles d'affichage, plus la musique : jauge, liste d'icônes, carte (icône ou anneau + texte). */
static bool estJauge(int f) { return f == F_ECRAN || f == F_CLAVIER || f == F_SON || f == F_CHALEUR || f == F_EXTERNE; }
static bool estListe(int f) {
    return f == F_APPS || f == F_SORTIE || f == F_FENETRES || f == F_RANGER || f == F_COPIES || f == F_CAPTURE ||
           f == F_RACCOURCIS || f == F_THEME || f == F_AMBIANCE || f == F_BRUIT;
}
static bool estDuree(int f) { return f == F_MINUTEUR || f == F_EVEIL || f == F_POMODORO; }
static bool aClic(int f) { return estListe(f) || estDuree(f) || f == F_MUSIQUE || f == F_INFOS; }
#define VERTICALE(z) ((z) == GAUCHE || (z) == DROITE)

typedef struct { float r, v, b, taille, vitesse; } StyleVolet;

typedef struct {
    int   place[NB_ZONES][2]; /* moitié 0 = gauche ou bas du bord ; deux fois la même = bord entier */
    StyleVolet style[NB_FONCTIONS];
    bool  actif;       /* interrupteur général */
    bool  vibration;
    int   force;       /* 1 légère, 2 moyenne, 3 forte */
    bool  pourcentage; /* affiche le chiffre à côté des jauges */
    int   apparence;   /* A_GOUTTE, A_VERRE ou A_FINE */
    bool  mesApps;     /* barre des apps : ma liste au lieu du Dock */
    float zone;        /* largeur des zones sensibles, 1 = normale */
    int   travail, repos;        /* Pomodoro, en minutes */
    bool  aVille;
    float latitude, longitude;   /* météo */
    int   touche, modificateurs; /* raccourci clavier de l'interrupteur (codes Carbon), touche -1 = aucun */
} Config;

/* Ce qui ne tient pas dans une structure simple. */
@interface Listes : NSObject {
@public
    NSMutableSet *exclues;        /* identifiants des apps où tout est coupé */
    NSMutableDictionary *profils; /* identifiant -> NSData contenant int[NB_ZONES][2] */
    NSArray *apps;                /* ma liste : dictionnaires id / nom / chemin */
}
@end
@implementation Listes
- (id)init {
    if ((self = [super init])) {
        exclues = [[NSMutableSet alloc] init];
        profils = [[NSMutableDictionary alloc] init];
    }
    return self;
}
- (void)dealloc { [exclues release]; [profils release]; [apps release]; [super dealloc]; }
@end

static const Config CONFIG_DEFAUT = {
    .place = { { F_ECRAN, F_ECRAN }, { F_CLAVIER, F_CLAVIER }, { F_APPS, F_APPS }, { F_SON, F_MUSIQUE } },
    .style = {
        [F_ECRAN]   = { 1.00f, 0.82f, 0.30f, 1, 1 },
        [F_CLAVIER] = { 0.62f, 0.86f, 1.00f, 1, 1 },
        [F_SON]     = { 0.48f, 0.89f, 0.58f, 1, 1 },
        [F_MUSIQUE] = { 1.00f, 0.48f, 0.60f, 1, 1 },
        [F_APPS]     = { 1.00f, 1.00f, 1.00f, 1, 1 },
        [F_SORTIE]   = { 0.48f, 0.89f, 0.58f, 1, 1 },
        [F_MINUTEUR] = { 0.73f, 0.64f, 1.00f, 1, 1 },
        [F_CHALEUR]  = { 1.00f, 0.60f, 0.36f, 1, 1 },
        [F_FENETRES] = { 0.62f, 0.86f, 1.00f, 1, 1 }, [F_RANGER]     = { 0.62f, 0.86f, 1.00f, 1, 1 },
        [F_BUREAUX]  = { 0.62f, 0.86f, 1.00f, 1, 1 }, [F_ONGLETS]    = { 0.62f, 0.86f, 1.00f, 1, 1 },
        [F_ZOOM]     = { 0.62f, 0.86f, 1.00f, 1, 1 }, [F_COPIES]     = { 1.00f, 0.82f, 0.30f, 1, 1 },
        [F_CAPTURE]  = { 1.00f, 0.82f, 0.30f, 1, 1 }, [F_RACCOURCIS] = { 1.00f, 0.60f, 0.36f, 1, 1 },
        [F_THEME]    = { 0.73f, 0.64f, 1.00f, 1, 1 }, [F_EVEIL]      = { 1.00f, 0.82f, 0.30f, 1, 1 },
        [F_EXTERNE]  = { 1.00f, 0.82f, 0.30f, 1, 1 }, [F_VITESSE]    = { 1.00f, 0.48f, 0.60f, 1, 1 },
        [F_INFOS]    = { 0.48f, 0.89f, 0.58f, 1, 1 }, [F_POMODORO]   = { 1.00f, 0.48f, 0.60f, 1, 1 },
        [F_AMBIANCE] = { 0.73f, 0.64f, 1.00f, 1, 1 }, [F_BRUIT]      = { 0.48f, 0.89f, 0.58f, 1, 1 },
    },
    .actif = true,
    .vibration = true,
    .force = 2,
    .zone = 1,
    .travail = 25,
    .repos = 5,
    .touche = -1,
};

static NSString *dossierApp(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/LuminositeTrackpad"];
}
static NSString *cheminReglages(void) { return [dossierApp() stringByAppendingPathComponent:@"reglages.json"]; }

static NSArray *nomsFonctions(void) {
    return [NSArray arrayWithObjects:@"rien", @"ecran", @"clavier", @"son", @"musique", @"apps",
                                              @"sortie", @"minuteur", @"chaleur",
                                     @"fenetres", @"ranger", @"bureaux", @"onglets", @"zoom", @"copies", @"capture",
                                     @"raccourcis", @"theme", @"eveil", @"externe", @"vitesse", @"infos", @"pomodoro",
                                     @"ambiance", @"bruit", nil];
}

static int fonctionNommee(id nom) {
    NSArray *noms = nomsFonctions();
    NSUInteger i = nom ? [noms indexOfObject:nom] : NSNotFound;
    return i == NSNotFound ? F_RIEN : (int)i;
}

static float nombre(id v, float mini, float maxi, float defaut) {
    if (![v isKindOfClass:[NSNumber class]]) return defaut;
    float f = [v floatValue];
    return f < mini ? mini : f > maxi ? maxi : f;
}

static id objet(id dico, NSString *cle, Class type) {
    id v = [dico isKindOfClass:[NSDictionary class]] ? [dico objectForKey:cle] : nil;
    return [v isKindOfClass:type] ? v : nil;
}

/* Remplit les places à partir de { "gauche": ["ecran", "ecran"], ... }. */
static void lirePlaces(id bords, int place[NB_ZONES][2]) {
    NSArray *noms = [NSArray arrayWithObjects:@"gauche", @"droite", @"bas", @"haut", nil];
    bool prise[NB_FONCTIONS] = { false };
    for (int z = 0; bords && z < NB_ZONES; z++) {
        NSArray *p = objet(bords, [noms objectAtIndex:z], [NSArray class]);
        if ([p count] != 2) continue;
        int a = fonctionNommee([p objectAtIndex:0]), b = fonctionNommee([p objectAtIndex:1]);
        if (prise[a]) a = F_RIEN; /* une fonction n'est qu'à un seul endroit */
        if (prise[b]) b = F_RIEN;
        if (a) prise[a] = true;
        if (b) prise[b] = true;
        place[z][0] = a;
        place[z][1] = b;
    }
}

static bool lireBool(id racine, NSString *cle, bool defaut) {
    NSNumber *v = objet(racine, cle, [NSNumber class]);
    return v ? [v boolValue] : defaut;
}

/* Lit reglages.json ; tout ce qui manque ou est invalide garde sa valeur par défaut. */
static Config lireConfig(Listes *listes) {
    Config c = CONFIG_DEFAUT;
    NSData *d = [NSData dataWithContentsOfFile:cheminReglages()];
    id racine = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    if (![racine isKindOfClass:[NSDictionary class]]) return c;

    lirePlaces(objet(racine, @"bords", [NSDictionary class]), c.place);
    for (id p in objet(racine, @"profils", [NSArray class])) {
        NSString *ident = objet(p, @"id", [NSString class]);
        id bords = objet(p, @"bords", [NSDictionary class]);
        if (!ident || !bords) continue;
        int place[NB_ZONES][2];
        memcpy(place, c.place, sizeof place);
        lirePlaces(bords, place);
        [listes->profils setObject:[NSData dataWithBytes:place length:sizeof place] forKey:ident];
    }
    id fonctions = objet(racine, @"fonctions", [NSDictionary class]);
    for (NSString *nom in fonctions) {
        int f = fonctionNommee(nom);
        id s = objet(fonctions, nom, [NSDictionary class]);
        if (!f || !s) continue;
        NSString *hex = objet(s, @"couleur", [NSString class]);
        unsigned r, v, b;
        if ([hex length] == 7 && sscanf([hex UTF8String], "#%2x%2x%2x", &r, &v, &b) == 3) {
            c.style[f].r = r / 255.0f;
            c.style[f].v = v / 255.0f;
            c.style[f].b = b / 255.0f;
        }
        c.style[f].taille = nombre([s objectForKey:@"taille"], 0.7f, 1.3f, 1);
        c.style[f].vitesse = nombre([s objectForKey:@"vitesse"], 0.4f, 2.5f, 1);
    }
    c.zone = nombre([racine objectForKey:@"zone"], 0.5f, 1.8f, 1);
    c.actif = lireBool(racine, @"actif", true);
    c.vibration = lireBool(racine, @"vibration", true);
    c.force = (int)nombre([racine objectForKey:@"force"], 1, 3, 2);
    c.pourcentage = lireBool(racine, @"pourcentage", false);
    NSString *style = objet(racine, @"apparence", [NSString class]);
    c.apparence = [style isEqualToString:@"verre"] ? A_VERRE : [style isEqualToString:@"fine"] ? A_FINE : A_GOUTTE;
    id apps = objet(racine, @"apps", [NSDictionary class]);
    listes->apps = [objet(apps, @"liste", [NSArray class]) retain];
    id pomo = objet(racine, @"pomodoro", [NSDictionary class]);
    c.travail = (int)nombre([pomo objectForKey:@"travail"], 5, 90, 25);
    c.repos = (int)nombre([pomo objectForKey:@"repos"], 1, 45, 5);
    id ville = objet(racine, @"ville", [NSDictionary class]);
    c.aVille = objet(ville, @"lat", [NSNumber class]) && objet(ville, @"lon", [NSNumber class]);
    c.latitude = nombre([ville objectForKey:@"lat"], -90, 90, 0);
    c.longitude = nombre([ville objectForKey:@"lon"], -180, 180, 0);
    id rac = objet(racine, @"raccourci", [NSDictionary class]);
    c.touche = (int)nombre([rac objectForKey:@"touche"], -1, 127, -1);
    c.modificateurs = (int)nombre([rac objectForKey:@"mods"], 0, 65535, 0);
    c.mesApps = [objet(apps, @"mode", [NSString class]) isEqualToString:@"liste"] && [listes->apps count] > 0;
    for (id app in objet(racine, @"exclues", [NSArray class])) {
        NSString *ident = objet(app, @"id", [NSString class]);
        if (ident) [listes->exclues addObject:ident];
    }
    return c;
}

static Config config;               /* thread principal */
static bool modeTest = false;

/* ======================== Interfaces privées d'Apple ======================== */

typedef struct { float x, y; } Point2;

typedef struct {
    int32_t image;
    double  temps;
    int32_t id;
    int32_t etat; /* 4 = se pose, 5 = posé */
    int32_t doigt, main_;
    Point2  pos, vit; /* normalisées ; (0,0) = coin bas gauche */
    float   taille;
    int32_t inconnu1;
    float   angle, grandAxe, petitAxe;
    Point2  posMm, vitMm;
    int32_t inconnu2, inconnu3;
    float   densite;
} Contact;
_Static_assert(sizeof(Contact) == 96, "taille de Contact inattendue");

typedef void *Appareil;
typedef void (*Rappel)(Appareil, Contact *, int32_t, double, int32_t);

static CFArrayRef (*MTDeviceCreateList_)(void);
static void (*MTRegisterContactFrameCallback_)(Appareil, Rappel);
static int32_t (*MTDeviceStart_)(Appareil, int32_t);
static int32_t (*MTDeviceGetSensorSurfaceDimensions_)(Appareil, int32_t *, int32_t *);
static int (*LireLum)(CGDirectDisplayID, float *);
static int (*EcrireLum)(CGDirectDisplayID, float);

@protocol ClientClavier
- (id)copyKeyboardBacklightIDs;
- (BOOL)isKeyboardBuiltIn:(unsigned long long)clavier;
- (float)brightnessForKeyboard:(unsigned long long)clavier;
- (BOOL)setBrightness:(float)niveau fadeSpeed:(int)ms commit:(BOOL)garder forKeyboard:(unsigned long long)clavier;
@end

static NSObject<ClientClavier> *clientClavier = nil; /* à n'utiliser que sur le thread principal */
static unsigned long long idClavier = 0;

static bool charger(void) {
    void *mt = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW);
    void *ds = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW);
    if (!mt || !ds) return false;
    *(void **)&MTDeviceCreateList_ = dlsym(mt, "MTDeviceCreateList");
    *(void **)&MTRegisterContactFrameCallback_ = dlsym(mt, "MTRegisterContactFrameCallback");
    *(void **)&MTDeviceStart_ = dlsym(mt, "MTDeviceStart");
    *(void **)&MTDeviceGetSensorSurfaceDimensions_ = dlsym(mt, "MTDeviceGetSensorSurfaceDimensions");
    *(void **)&LireLum = dlsym(ds, "DisplayServicesGetBrightness");
    *(void **)&EcrireLum = dlsym(ds, "DisplayServicesSetBrightness");
    return MTDeviceCreateList_ && MTRegisterContactFrameCallback_ && MTDeviceStart_ && LireLum && EcrireLum;
}

/* ======================== Écran, clavier, son ======================== */

/* Écran intégré en priorité, sinon le premier dont la luminosité est réglable. */
static bool trouverEcran(CGDirectDisplayID *ecran, float *lum) {
    CGDirectDisplayID ids[16];
    uint32_t n = 0;
    if (CGGetOnlineDisplayList(16, ids, &n) != kCGErrorSuccess) return false;
    for (int passe = 0; passe < 2; passe++)
        for (uint32_t i = 0; i < n; i++)
            if ((passe == 0) == (CGDisplayIsBuiltin(ids[i]) != 0) && LireLum(ids[i], lum) == 0) {
                *ecran = ids[i];
                return true;
            }
    return false;
}

static bool lireClavier(float *niveau) {
    if (!clientClavier) return false;
    @try {
        *niveau = [clientClavier brightnessForKeyboard:idClavier];
    } @catch (NSException *e) {
        return false;
    }
    return *niveau >= 0; /* -1 = pas de rétroéclairage */
}

static void ecrireClavier(float niveau) {
    @try {
        [clientClavier setBrightness:niveau fadeSpeed:0 commit:YES forKeyboard:idClavier];
    } @catch (NSException *e) {
    }
}

static bool trouverClavier(float *niveau) {
    dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW);
    @try {
        if (!clientClavier) clientClavier = [[NSClassFromString(@"KeyboardBrightnessClient") alloc] init];
        if (!clientClavier || ![clientClavier respondsToSelector:@selector(copyKeyboardBacklightIDs)] ||
            ![clientClavier respondsToSelector:@selector(brightnessForKeyboard:)] ||
            ![clientClavier respondsToSelector:@selector(setBrightness:fadeSpeed:commit:forKeyboard:)])
            return false;
        NSArray *ids = [[clientClavier copyKeyboardBacklightIDs] autorelease];
        if ([ids count] == 0) return false;
        idClavier = [[ids objectAtIndex:0] unsignedLongLongValue];
        if ([clientClavier respondsToSelector:@selector(isKeyboardBuiltIn:)])
            for (NSNumber *n in ids)
                if ([clientClavier isKeyboardBuiltIn:[n unsignedLongLongValue]]) {
                    idClavier = [n unsignedLongLongValue];
                    break;
                }
    } @catch (NSException *e) {
        return false;
    }
    return lireClavier(niveau);
}

/* Volume de la sortie audio en cours (haut-parleurs, casque...). */
static AudioObjectID sortieSon = 0;
static AudioObjectPropertyAddress adresseSon(UInt32 quoi, UInt32 canal) {
    return (AudioObjectPropertyAddress){ quoi, 'outp', canal };
}

static bool lireSon(float *niveau) {
    AudioObjectPropertyAddress a = { 'dOut', 'glob', 0 };
    UInt32 t = sizeof sortieSon;
    if (AudioObjectGetPropertyData(1 /* système */, &a, 0, NULL, &t, &sortieSon) != 0 || !sortieSon) return false;
    UInt32 muet = 0;
    a = adresseSon('mute', 0);
    t = sizeof muet;
    if (AudioObjectHasProperty(sortieSon, &a)) AudioObjectGetPropertyData(sortieSon, &a, 0, NULL, &t, &muet);
    /* 'vmvc' = curseur de volume du système ; 'volm' = volume brut, canal par canal */
    UInt32 essais[3][2] = { { 'vmvc', 0 }, { 'volm', 0 }, { 'volm', 1 } };
    for (int i = 0; i < 3; i++) {
        a = adresseSon(essais[i][0], essais[i][1]);
        t = sizeof *niveau;
        if (AudioObjectHasProperty(sortieSon, &a) && AudioObjectGetPropertyData(sortieSon, &a, 0, NULL, &t, niveau) == 0) {
            if (muet) *niveau = 0;
            return true;
        }
    }
    return false; /* ex. écran HDMI : le volume se règle sur l'écran */
}

static void ecrireSon(float niveau) {
    AudioObjectPropertyAddress a = adresseSon('mute', 0);
    Boolean reglable = false;
    UInt32 muet = niveau <= 0;
    if (AudioObjectHasProperty(sortieSon, &a) && AudioObjectIsPropertySettable(sortieSon, &a, &reglable) == 0 && reglable)
        AudioObjectSetPropertyData(sortieSon, &a, 0, NULL, sizeof muet, &muet);
    a = adresseSon('vmvc', 0);
    if (AudioObjectHasProperty(sortieSon, &a) &&
        AudioObjectSetPropertyData(sortieSon, &a, 0, NULL, sizeof niveau, &niveau) == 0)
        return;
    for (UInt32 canal = 0; canal <= 2; canal++) {
        a = adresseSon('volm', canal);
        if (AudioObjectHasProperty(sortieSon, &a)) AudioObjectSetPropertyData(sortieSon, &a, 0, NULL, sizeof niveau, &niveau);
    }
}

/* ---- sorties audio ---- */

/* id = 0 : écouteurs Bluetooth jumelés mais pas connectés. adresse : « AA-BB-CC-DD-EE-FF » ou vide. */
typedef struct { AudioObjectID id; int genre; char nom[128], adresse[20]; } Sortie;
enum { G_HAUT_PARLEUR, G_CASQUE, G_ECRAN, G_SANS_FIL, G_SYMBOLE };

static UInt32 lireEntier(AudioObjectID objet_, UInt32 quoi, UInt32 portee, UInt32 defaut) {
    AudioObjectPropertyAddress a = { quoi, portee, 0 };
    UInt32 v = 0, t = sizeof v;
    return AudioObjectHasProperty(objet_, &a) && AudioObjectGetPropertyData(objet_, &a, 0, NULL, &t, &v) == 0 ? v : defaut;
}

/* L'identifiant d'une sortie Bluetooth commence par son adresse : « AA-BB-CC-DD-EE-FF:output ». */
static void lireAdresse(AudioObjectID id_, char adresse[20]) {
    AudioObjectPropertyAddress a = { 'uid ', 'glob', 0 };
    CFStringRef uid = NULL;
    UInt32 t = sizeof uid;
    adresse[0] = 0;
    if (AudioObjectGetPropertyData(id_, &a, 0, NULL, &t, &uid) != 0 || !uid) return;
    const char *u = [(NSString *)uid UTF8String];
    bool ok = u && strlen(u) >= 17;
    for (int i = 0; ok && i < 17; i++) ok = i % 3 == 2 ? u[i] == '-' : isxdigit((unsigned char)u[i]) != 0;
    if (ok) snprintf(adresse, 20, "%.17s", u);
    CFRelease(uid);
}

/* Liste les sorties utilisables ; courante = indice de celle en service, ou -1. */
static int listerSorties(Sortie *s, int max, int *courante) {
    AudioObjectPropertyAddress a = { 'dev#', 'glob', 0 };
    AudioObjectID ids[64], actuelle = lireEntier(1, 'dOut', 'glob', 0);
    UInt32 t = sizeof ids;
    int n = 0;
    *courante = -1;
    if (AudioObjectGetPropertyData(1, &a, 0, NULL, &t, ids) != 0) return 0;
    for (UInt32 i = 0; i < t / sizeof ids[0] && n < max; i++) {
        UInt32 flux = 0, genre = lireEntier(ids[i], 'tran', 'glob', 0);
        a = (AudioObjectPropertyAddress){ 'stm#', 'outp', 0 };
        if (AudioObjectGetPropertyDataSize(ids[i], &a, 0, NULL, &flux) != 0 || flux == 0) continue;
        if (ids[i] != actuelle && (genre == 'virt' || genre == 'grup' || lireEntier(ids[i], 'hidn', 'outp', 0) ||
                                   !lireEntier(ids[i], 'dflt', 'outp', 1)))
            continue; /* périphériques virtuels ou cachés */
        CFStringRef nom = NULL;
        UInt32 tn = sizeof nom;
        a = (AudioObjectPropertyAddress){ 'lnam', 'glob', 0 };
        if (AudioObjectGetPropertyData(ids[i], &a, 0, NULL, &tn, &nom) != 0 || !nom) continue;
        snprintf(s[n].nom, sizeof s[n].nom, "%s", [(NSString *)nom UTF8String]);
        CFRelease(nom);
        s[n].id = ids[i];
        lireAdresse(ids[i], s[n].adresse);
        s[n].genre = genre == 'blue' || genre == 'blea' ? G_CASQUE : genre == 'hdmi' || genre == 'dprt' ? G_ECRAN
                   : genre == 'airp' ? G_SANS_FIL : lireEntier(ids[i], 'ssrc', 'outp', 0) == 'hdpn' ? G_CASQUE : G_HAUT_PARLEUR;
        if (ids[i] == actuelle) *courante = n;
        n++;
    }
    return n;
}

static bool choisirSortie(AudioObjectID id_) {
    AudioObjectPropertyAddress a = { 'dOut', 'glob', 0 }, b = { 'sOut', 'glob', 0 };
    AudioObjectSetPropertyData(1, &b, 0, NULL, sizeof id_, &id_); /* sons du système */
    return AudioObjectSetPropertyData(1, &a, 0, NULL, sizeof id_, &id_) == 0;
}

/* ---- réduction de bruit et transparence (AirPods et Beats compatibles) ---- */

enum { M_NORMAL = 1, M_REDUCTION, M_TRANSPARENCE, M_ADAPTATIF };

/* Seuls les écouteurs compatibles ont cette propriété. On préfère ceux qui sont en service. */
static AudioObjectID ecouteursBruit(void) {
    AudioObjectPropertyAddress a = { 'dev#', 'glob', 0 }, m = { 'lstm', 'glob', 0 };
    AudioObjectID ids[64], trouve = 0, actuelle = lireEntier(1, 'dOut', 'glob', 0);
    UInt32 t = sizeof ids;
    if (AudioObjectGetPropertyData(1, &a, 0, NULL, &t, ids) != 0) return 0;
    for (UInt32 i = 0; i < t / sizeof ids[0]; i++)
        if (AudioObjectHasProperty(ids[i], &m) && (!trouve || ids[i] == actuelle)) trouve = ids[i];
    return trouve;
}
/* Le masque ne liste que les modes actifs : 1 réduction, 2 transparence, 4 adaptatif. */
static bool modeOffert(AudioObjectID id_, int mode) {
    UInt32 masque = lireEntier(id_, 'lsms', 'glob', 0);
    return mode == M_NORMAL || (masque ? (masque >> (mode - M_REDUCTION) & 1) != 0 : mode != M_ADAPTATIF);
}
static int modeBruit(AudioObjectID id_) { return (int)lireEntier(id_, 'lstm', 'glob', 0); }
static bool mettreBruit(AudioObjectID id_, int mode) { /* hors du thread principal : attend la réponse des écouteurs */
    AudioObjectPropertyAddress a = { 'lstm', 'glob', 0 };
    UInt32 v = (UInt32)mode;
    if (AudioObjectSetPropertyData(id_, &a, 0, NULL, sizeof v, &v) != 0) return false;
    usleep(700000); /* un refus met un moment à revenir */
    for (int i = 0; i < 15 && modeBruit(id_) != mode; i++) usleep(100000);
    return modeBruit(id_) == mode;
}

/* ---- chaleur de l'écran (Night Shift) ---- */

@protocol ClientChaleur
- (BOOL)getStrength:(float *)force;
- (BOOL)setStrength:(float)force commit:(BOOL)garder;
- (BOOL)setEnabled:(BOOL)oui;
- (BOOL)getBlueLightStatus:(void *)etat;
@end
static NSObject<ClientChaleur> *clientChaleur = nil;

static bool lireChaleur(float *niveau) {
    @try {
        if (!clientChaleur) {
            dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW);
            NSObject<ClientChaleur> *c = [[NSClassFromString(@"CBBlueLightClient") alloc] init];
            if (![c respondsToSelector:@selector(getStrength:)] || ![c respondsToSelector:@selector(setStrength:commit:)] ||
                ![c respondsToSelector:@selector(setEnabled:)] || ![c respondsToSelector:@selector(getBlueLightStatus:)])
                return false;
            clientChaleur = c;
        }
        unsigned char etat[256] = { 0 }; /* octet 0 = actif, octet 1 = allumé */
        float force = 0;
        if (![clientChaleur getBlueLightStatus:etat] || ![clientChaleur getStrength:&force]) return false;
        *niveau = etat[1] ? fminf(1, fmaxf(0, force)) : 0;
        return true;
    } @catch (NSException *e) {
        return false;
    }
}

static void ecrireChaleur(float niveau) {
    @try {
        if (niveau > 0) [clientChaleur setStrength:niveau commit:YES];
        [clientChaleur setEnabled:niveau > 0];
    } @catch (NSException *e) {
    }
}

/* ======================== Vibration ======================== */
/* La fonction publique d'Apple ne vibre que pour l'app au premier plan : un programme
   en arrière-plan doit commander directement le moteur du trackpad. */

static CFTypeRef moteurs[4];
static int nbMoteurs = 0;
/* Les zéros remplissent les registres entiers et flottants, quelle que soit la version. */
static int32_t (*Actionner)(CFTypeRef, int32_t, uint32_t, uint32_t, uint32_t, float, float);
static int32_t (*OuvrirMoteur)(CFTypeRef, uint32_t);

static int trouverMoteurs(void) {
    if (nbMoteurs) return nbMoteurs;
    void *mt = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW);
    if (!mt) return 0;
    CFTypeRef (*Creer)(uint64_t);
    *(void **)&Creer = dlsym(mt, "MTActuatorCreateFromDeviceID");
    *(void **)&OuvrirMoteur = dlsym(mt, "MTActuatorOpen");
    *(void **)&Actionner = dlsym(mt, "MTActuatorActuate");
    if (!Creer || !OuvrirMoteur || !Actionner) return 0;

    uint64_t vus[16];
    int n = 0;
    io_iterator_t it;
    if (IOServiceGetMatchingServices(MACH_PORT_NULL, IOServiceMatching("AppleMultitouchDevice"), &it) == KERN_SUCCESS) {
        io_object_t o;
        while ((o = IOIteratorNext(it))) {
            CFStringRef cles[2] = { CFSTR("Multitouch ID"), CFSTR("mt-device-id") };
            for (int i = 0; i < 2; i++) {
                id v = [(id)IORegistryEntryCreateCFProperty(o, cles[i], NULL, 0) autorelease];
                if ([v isKindOfClass:[NSNumber class]] && n < 16) vus[n++] = [v unsignedLongLongValue];
            }
            IOObjectRelease(o);
        }
        IOObjectRelease(it);
    }
    for (int i = 0; i < n && nbMoteurs < 4; i++) {
        bool deja = false;
        for (int k = 0; k < i; k++) deja = deja || vus[k] == vus[i];
        CFTypeRef m = deja ? NULL : Creer(vus[i]);
        if (!m) continue;
        if (OuvrirMoteur(m, 0) == 0) moteurs[nbMoteurs++] = m;
        else CFRelease(m);
    }
    return nbMoteurs;
}

/* Renvoie true si au moins un trackpad a accepté l'ordre. */
static bool vibrerForce(int force) {
    static const int32_t formes[] = { 3, 4, 6 }; /* légère, moyenne, forte */
    int32_t forme = formes[force < 1 ? 0 : force > 3 ? 2 : force - 1];
    bool ok = false;
    trouverMoteurs();
    for (int i = 0; i < nbMoteurs; i++) {
        int32_t e = Actionner(moteurs[i], forme, 0, 0, 0, 0, 0);
        if (e != 0 && OuvrirMoteur(moteurs[i], 0) == 0) e = Actionner(moteurs[i], forme, 0, 0, 0, 0, 0);
        ok = ok || e == 0;
    }
    if (!ok)
        [[NSHapticFeedbackManager defaultPerformer] performFeedbackPattern:NSHapticFeedbackPatternAlignment
                                                           performanceTime:NSHapticFeedbackPerformanceTimeNow];
    return ok;
}

static void vibrer(void) {
    if (config.vibration && !modeTest) vibrerForce(config.force);
}

/* ======================== Geste (thread du trackpad) ======================== */

#define MAX_APPAREILS 8
#define SEUIL_V 0.04 /* distance à glisser avant que le geste soit reconnu */
#define SEUIL_H 0.05

typedef enum { REPOS, CANDIDAT, ACTIF, IGNORE } Phase;

typedef struct {
    Appareil app;
    Phase    phase;
    int      pv, ph; /* places possibles (verticale, horizontale) ou -1 */
    int      place;  /* place retenue une fois le geste reconnu : zone * 2 + moitié */
    bool     bouton;
    int32_t  id;
    float    x0, y0, x, y;
    CGPoint  curseur;
} Suivi;

/* Ce que le geste demande ; repris par le thread principal. */
typedef struct { bool debut, tenu, clic; float delta; CGPoint curseur; } Demande;

static Suivi suivis[MAX_APPAREILS];
static int nbSuivis = 0;
/* Protégés par le verrou : */
static Demande demandes[NB_ZONES * 2];
static int placesActives[NB_ZONES][2];
static float largeurZone = 1;
static bool enPause = false;
static pthread_mutex_t verrou = PTHREAD_MUTEX_INITIALIZER;

static void prevenir(void); /* demande au thread principal de traiter les demandes */

static float largeur(int zone) { return (VERTICALE(zone) ? 0.06f : 0.10f) * largeurZone; }

static float distance(int zone, float x, float y) {
    return zone == GAUCHE ? x : zone == DROITE ? 1 - x : zone == BAS ? y : 1 - y;
}

/* Place sous le doigt dans cette zone, ou -1. */
static int placeSous(int zone, float x, float y) {
    if (distance(zone, x, y) >= largeur(zone)) return -1;
    int m = (VERTICALE(zone) ? y : x) > 0.5f;
    if (placesActives[zone][0] == placesActives[zone][1]) m = 0;
    return placesActives[zone][m] == F_RIEN ? -1 : zone * 2 + m;
}

static bool avecClic(int place) {
    return aClic(placesActives[place / 2][place % 2]);
}

static void changerPhase(Suivi *s, Phase p) {
    if (s->phase == ACTIF && p != ACTIF) {
        demandes[s->place].tenu = false;
        if (!modeTest) CGAssociateMouseAndMouseCursorPosition(true); /* rend la main au curseur */
        prevenir();
    }
    s->phase = p;
}

static void traiter(Suivi *s, const Contact *c, int32_t n) {
    const Contact *seul = NULL;
    int poses = 0;
    for (int32_t i = 0; i < n; i++)
        if (c[i].etat == 4 || c[i].etat == 5) { seul = &c[i]; poses++; }

    if (poses == 0) { changerPhase(s, REPOS); return; }
    /* Plusieurs doigts = défilement, zoom... : on attend que tout soit levé. */
    if (poses > 1) { changerPhase(s, IGNORE); return; }

    float x = seul->pos.x, y = seul->pos.y;
    if (modeTest) printf("doigt : x=%5.1f %%  y=%5.1f %%\n", x * 100, y * 100);

    switch (s->phase) {
    case REPOS: { /* le doigt doit se poser DANS une zone, pas y arriver */
        s->pv = placeSous(GAUCHE, x, y);
        if (s->pv < 0) s->pv = placeSous(DROITE, x, y);
        s->ph = placeSous(BAS, x, y);
        if (s->ph < 0) s->ph = placeSous(HAUT, x, y);
        if (enPause || (s->pv < 0 && s->ph < 0)) { changerPhase(s, IGNORE); return; }
        CGEventRef ev = CGEventCreate(NULL);
        if (!ev) { changerPhase(s, IGNORE); return; }
        s->curseur = CGEventGetLocation(ev);
        CFRelease(ev);
        s->id = seul->id;
        s->x0 = x;
        s->y0 = y;
        changerPhase(s, CANDIDAT);
        return;
    }
    case CANDIDAT: {
        /* Dans un coin, deux places restent possibles : la direction tranche. */
        if (s->pv >= 0 && distance(s->pv / 2, x, y) > largeur(s->pv / 2) * 2) s->pv = -1;
        if (s->ph >= 0 && distance(s->ph / 2, x, y) > largeur(s->ph / 2) * 2) s->ph = -1;
        if (seul->id != s->id || (s->pv < 0 && s->ph < 0) ||
            CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft)) {
            changerPhase(s, IGNORE);
            return;
        }
        float dx = fabsf(x - s->x0), dy = fabsf(y - s->y0);
        if (s->pv >= 0 && dy >= SEUIL_V && dy > dx) s->place = s->pv;
        else if (s->ph >= 0 && dx >= SEUIL_H && dx > dy) s->place = s->ph;
        else return;
        s->x = x;
        s->y = y;
        s->bouton = false;
        demandes[s->place] = (Demande){ .debut = true, .tenu = true, .curseur = s->curseur };
        changerPhase(s, ACTIF);
        if (!modeTest) CGWarpMouseCursorPosition(s->curseur); /* revient où il était avant le geste */
        prevenir();
        return;
    }
    case ACTIF: {
        int zone = s->place / 2;
        if (seul->id != s->id || distance(zone, x, y) > largeur(zone) * 3) { changerPhase(s, IGNORE); return; }
        if (!modeTest) CGWarpMouseCursorPosition(s->curseur); /* curseur immobile */
        float d = VERTICALE(zone) ? y - s->y : x - s->x; /* + = vers le haut ou vers la droite */
        s->x = x;
        s->y = y;
        if (avecClic(s->place)) {
            /* Après un déplacement forcé, macOS ignore la souris un court instant :
               on lève ce blocage pour ne pas perdre le clic. */
            if (!modeTest) CGAssociateMouseAndMouseCursorPosition(true);
            bool bouton = CGEventSourceButtonState(kCGEventSourceStateHIDSystemState, kCGMouseButtonLeft);
            if (bouton && !s->bouton) {
                demandes[s->place].clic = true;
                prevenir();
            }
            s->bouton = bouton;
            if (bouton) return; /* pendant l'appui, la sélection ne bouge plus */
        }
        if (d != 0) {
            demandes[s->place].delta += d;
            prevenir();
        }
        return;
    }
    case IGNORE:
        return;
    }
}

static void surContact(Appareil app, Contact *c, int32_t n, double t, int32_t image) {
    (void)t; (void)image;
    @autoreleasepool {
        pthread_mutex_lock(&verrou);
        for (int i = 0; i < nbSuivis; i++)
            if (suivis[i].app == app) traiter(&suivis[i], c, n);
        pthread_mutex_unlock(&verrou);
    }
}

/* Écarte la Magic Mouse (plus haute que large) et la Touch Bar (très allongée). */
static bool estTrackpad(Appareil app) {
    int32_t l = 0, h = 0;
    if (!MTDeviceGetSensorSurfaceDimensions_ || MTDeviceGetSensorSurfaceDimensions_(app, &l, &h) != 0 || l <= 0 || h <= 0)
        return true;
    return l > h && l < 3 * h;
}

static void demarrerTrackpads(void) {
    CFArrayRef liste = MTDeviceCreateList_(); /* gardée exprès : les appareils doivent rester valides */
    if (!liste) return;
    for (CFIndex i = 0; i < CFArrayGetCount(liste) && nbSuivis < MAX_APPAREILS; i++) {
        Appareil app = (Appareil)CFArrayGetValueAtIndex(liste, i);
        if (!estTrackpad(app)) continue;
        pthread_mutex_lock(&verrou);
        suivis[nbSuivis++].app = app;
        pthread_mutex_unlock(&verrou);
        MTRegisterContactFrameCallback_(app, surContact);
        MTDeviceStart_(app, 0);
    }
}

