#!/bin/bash
#
# Bords du trackpad
# Glisser UN doigt le long d'un bord du trackpad règle l'écran, le clavier, le son, la musique
# ou fait défiler les apps. Ce script fabrique l'app « Bords du trackpad », l'installe, et prépare
# un fichier .dmg à donner à d'autres personnes.
#
#   Installer / mettre à jour :     bash installer-luminosite.sh
#   Diagnostic (sans rien régler) : bash installer-luminosite.sh test
#   Désinstaller :                  bash installer-luminosite.sh desinstaller

set -u
NOM="local.luminosite-trackpad"
DOSSIER="$HOME/Library/Application Support/LuminositeTrackpad"
PROG="$DOSSIER/Gestes.app/Contents/MacOS/gestes"
PLIST="$HOME/Library/LaunchAgents/$NOM.plist"
CIBLE="gui/$(id -u)"
NOM_APP="Bords du trackpad.app"
APPS="${APPS_TEST:-/Applications}"
[ -w "$APPS" ] || APPS="$HOME/Applications"
APP="$APPS/$NOM_APP"
SORTIE="${SORTIE_TEST:-$HOME/Downloads}"
[ -d "$SORTIE" ] || SORTIE="$HOME"

arreter() {
  launchctl bootout "$CIBLE/$NOM" >/dev/null 2>&1
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    launchctl print "$CIBLE/$NOM" >/dev/null 2>&1 || return 0
    sleep 0.5
  done
}

if [ "$(uname)" != "Darwin" ]; then
  echo "Ce programme ne fonctionne que sur macOS."; exit 1
fi

case "${1:-installer}" in
  desinstaller)
    arreter
    rm -f "$PLIST" "$DOSSIER/luminosite-trackpad" "$DOSSIER/luminosite-trackpad.m" "$DOSSIER/luminosite-trackpad.c" \
      "$DOSSIER/pochette.dylib" "$DOSSIER/reglages.json" "$DOSSIER/statistiques.json"
    # Les autorisations d'abord : macOS a besoin de l'app pour les retrouver.
    tccutil reset All local.bords-du-trackpad.fond >/dev/null 2>&1
    rm -rf "${DOSSIER:?}/Gestes.app"
    defaults delete "$NOM" >/dev/null 2>&1
    defaults delete local.bords-du-trackpad >/dev/null 2>&1
    rmdir "$DOSSIER" 2>/dev/null
    rm -rf "${APPS:?}/$NOM_APP"
    echo "Désinstallé."; exit 0 ;;
  test)
    [ -x "$PROG" ] || { echo "Installe d'abord : bash \"$0\""; exit 1; }
    exec "$PROG" --test ;;
  installer) ;;
  *) echo "Usage : bash $0 [test|desinstaller]"; exit 1 ;;
esac

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Il manque les outils de compilation d'Apple (gratuits)."
  echo "Une fenêtre va s'ouvrir : clique sur Installer, attends la fin, puis relance ce script."
  xcode-select --install
  exit 1
fi

mkdir -p "$APPS" || exit 1
TMP=$(mktemp -d) || exit 1
trap 'rm -rf "${TMP:?}"' EXIT
SOURCE="$TMP/luminosite-trackpad.m"
NEUF="$TMP/luminosite-trackpad"

cat > "$SOURCE" <<'FIN_DU_CODE'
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

/* ======================== Texte ======================== */

typedef NSString *Chaine;

static NSDictionary *styleTexte(CGFloat taille, bool gras, CGFloat alpha, int cote) {
    NSMutableParagraphStyle *p = [[[NSMutableParagraphStyle alloc] init] autorelease];
    [p setLineBreakMode:NSLineBreakByTruncatingTail];
    [p setAlignment:cote < 0 ? NSTextAlignmentLeft : NSTextAlignmentCenter];
    return [NSDictionary dictionaryWithObjectsAndKeys:
        [NSFont systemFontOfSize:taille weight:gras ? NSFontWeightSemibold : NSFontWeightRegular], NSFontAttributeName,
        [NSColor colorWithCalibratedWhite:1 alpha:alpha], NSForegroundColorAttributeName,
        p, NSParagraphStyleAttributeName, nil];
}
static CGFloat largeurTexte(Chaine s, CGFloat taille, bool gras) {
    return ceil([s sizeWithAttributes:styleTexte(taille, gras, 1, 0)].width);
}
/* cote : -1 = à gauche, 0 = centré. Dessine dans le contexte AppKit courant. */
static void texte(CGContextRef g, Chaine s, CGRect r, CGFloat taille, bool gras, CGFloat alpha, int cote) {
    (void)g;
    [s drawInRect:r withAttributes:styleTexte(taille, gras, alpha, cote)];
}

/* ======================== Dessin ======================== */
/* Tout est décrit le long d'un bord : u = le long du bord, v = distance au bord.
   La même forme sert ainsi pour les quatre côtés ; icônes et textes restent droits. */

typedef struct {
    int      fonction, zone;
    CGFloat  sortie;         /* 0 = cachée, 1 = sortie (dépasse un peu avec le rebond) */
    CGFloat  affiche;        /* niveau 0..1, ou application au centre */
    CGFloat  elan;           /* petit décalage dans le sens du doigt */
    CGFloat  marge;          /* place prise par l'encoche de l'écran, sinon 0 */
    StyleVolet    style;
    int      apparence;      /* A_GOUTTE, A_VERRE ou A_FINE */
    Chaine   chiffre;        /* « 72 % » à côté de la jauge, ou nil */
    /* applications et sorties audio */
    const int *genres;       /* dessin de chacune, blanc sur une tuile (sinon NULL : icônes d'apps) */
    const CGImageRef *icones;
    const bool *actives;
    int      n, choix;
    CGFloat  saut;           /* 0..1 : bond de l'icône ouverte */
    Chaine   nom;
    /* musique */
    Chaine   titre, artiste;
    CGImageRef logo, pochette;
    bool     joue;
    CGFloat  progres;        /* 0..1, ou -1 si inconnu */
    int      sens;           /* +1 suivant, -1 précédent, 0 rien */
    /* minuteur */
    Chaine   duree, consigne;
    CGFloat  reste;          /* part de l'anneau, 0..1, ou -1 : icône à la place */
} Etat;

typedef struct { CGFloat plat, h, extra, visibles; } Forme;

static Forme formeDe(int fonction, int zone) {
    bool vert = VERTICALE(zone);
    if (fonction == F_APPS) return vert ? (Forme){ 206, 96, 210, 3.4 } : (Forme){ 280, 122, 0, 4.6 };
    if (estListe(fonction)) return vert ? (Forme){ 146, 96, 230, 2.4 } : (Forme){ 172, 122, 0, 2.7 };
    if (fonction == F_INFOS) return vert ? (Forme){ 84, 168, 0, 0 } : (Forme){ 172, 76, 0, 0 };
    if (fonction != F_MUSIQUE && !estJauge(fonction)) return vert ? (Forme){ 80, 132, 0, 0 } : (Forme){ 128, 76, 0, 0 };
    if (fonction == F_MUSIQUE) return vert ? (Forme){ 122, 168, 0, 0 } : (Forme){ 196, 96, 0, 0 };
    return (Forme){ 78, 58, 0, 0 };
}
#define PIED 68.0
static CGFloat longueurDe(Forme f) { return 2 * (f.plat + PIED + 24); }
static CGFloat profondeurDe(Forme f, CGFloat marge) { return f.h + marge + 62 + f.extra; }

static CGPoint pt(int zone, CGFloat prof, CGFloat u, CGFloat v) {
    CGPoint p;
    p.x = zone == GAUCHE ? v : zone == DROITE ? prof - v : u;
    p.y = zone == BAS ? v : zone == HAUT ? prof - v : u;
    return p;
}
static CGRect rectUV(int zone, CGFloat prof, CGFloat u, CGFloat v, CGFloat lu, CGFloat lv) {
    CGPoint a = pt(zone, prof, u, v), b = pt(zone, prof, u + lu, v + lv);
    return CGRectMake(fmin(a.x, b.x), fmin(a.y, b.y), fabs(a.x - b.x), fabs(a.y - b.y));
}

static void capsule(CGContextRef g, CGRect q, CGFloat r) {
    CGFloat x = q.origin.x, y = q.origin.y, l = q.size.width, h = q.size.height;
    if (r > l / 2) r = l / 2;
    if (r > h / 2) r = h / 2;
    if (r <= 0) return;
    CGContextMoveToPoint(g, x + r, y);
    CGContextAddArcToPoint(g, x + l, y, x + l, y + h, r);
    CGContextAddArcToPoint(g, x + l, y + h, x, y + h, r);
    CGContextAddArcToPoint(g, x, y + h, x, y, r);
    CGContextAddArcToPoint(g, x, y, x + l, y, r);
    CGContextClosePath(g);
}

/* Goutte qui gonfle depuis le bord. */
static void goutte(CGContextRef g, int z, CGFloat P, CGFloat c, CGFloat plat, CGFloat h) {
    CGFloat pied = plat + PIED;
    CGPoint a, b, d;
#define VERS(uu, vv) (a = pt(z, P, uu, vv), CGContextAddLineToPoint(g, a.x, a.y))
#define COURBE(u1, v1, u2, v2, u3, v3) \
    (a = pt(z, P, u1, v1), b = pt(z, P, u2, v2), d = pt(z, P, u3, v3), \
     CGContextAddCurveToPoint(g, a.x, a.y, b.x, b.y, d.x, d.y))
    a = pt(z, P, c - pied, -30);
    CGContextMoveToPoint(g, a.x, a.y);
    VERS(c - pied, 0);
    COURBE(c - pied + 34, 0, c - plat - 38, h, c - plat, h);
    VERS(c + plat, h);
    COURBE(c + plat + 38, h, c + pied - 34, 0, c + pied, 0);
    VERS(c + pied, -30);
    CGContextClosePath(g);
#undef VERS
#undef COURBE
}

static void blanc(CGContextRef g, CGFloat a) {
    CGContextSetRGBFillColor(g, 1, 1, 1, a);
    CGContextSetRGBStrokeColor(g, 1, 1, 1, a);
}
static void teinte(CGContextRef g, StyleVolet s, CGFloat a) {
    CGContextSetRGBFillColor(g, s.r, s.v, s.b, a);
    CGContextSetRGBStrokeColor(g, s.r, s.v, s.b, a);
}
static void rond(CGContextRef g, CGFloat x, CGFloat y, CGFloat r) {
    CGContextFillEllipseInRect(g, CGRectMake(x - r, y - r, 2 * r, 2 * r));
}

static void soleil(CGContextRef g, CGFloat x, CGFloat y, CGFloat n) {
    rond(g, x, y, 4.5);
    CGContextSetLineWidth(g, 2);
    CGContextSetLineCap(g, kCGLineCapRound);
    CGFloat r1 = 7.8, r2 = 8.6 + 3.2 * n; /* les rayons s'allongent */
    for (int i = 0; i < 8; i++) {
        CGFloat a = i * M_PI / 4;
        CGContextMoveToPoint(g, x + cos(a) * r1, y + sin(a) * r1);
        CGContextAddLineToPoint(g, x + cos(a) * r2, y + sin(a) * r2);
    }
    CGContextStrokePath(g);
}

static void clavier(CGContextRef g, CGFloat x, CGFloat y, CGFloat n) {
    CGContextSetLineWidth(g, 1.6);
    capsule(g, CGRectMake(x - 11, y - 7, 22, 14), 3.5);
    CGContextStrokePath(g);
    CGContextSetRGBFillColor(g, 1, 1, 1, 0.35 + 0.65 * n); /* les touches s'allument */
    for (int i = -1; i <= 1; i++) rond(g, x + i * 5.5, y + 2.5, 1.3);
    capsule(g, CGRectMake(x - 5, y - 4, 10, 2.4), 1.2);
    CGContextFillPath(g);
}

static void hautParleur(CGContextRef g, CGFloat x, CGFloat y, CGFloat n) {
    x -= 3;
    CGContextMoveToPoint(g, x - 8, y - 3.4);
    CGContextAddLineToPoint(g, x - 4, y - 3.4);
    CGContextAddLineToPoint(g, x + 1.5, y - 8);
    CGContextAddLineToPoint(g, x + 1.5, y + 8);
    CGContextAddLineToPoint(g, x - 4, y + 3.4);
    CGContextAddLineToPoint(g, x - 8, y + 3.4);
    CGContextClosePath(g);
    CGContextFillPath(g);
    CGContextSetLineWidth(g, 1.9);
    CGContextSetLineCap(g, kCGLineCapRound);
    if (n <= 0.004) { /* muet */
        CGContextMoveToPoint(g, x + 6, y - 3.5);
        CGContextAddLineToPoint(g, x + 13, y + 3.5);
        CGContextMoveToPoint(g, x + 6, y + 3.5);
        CGContextAddLineToPoint(g, x + 13, y - 3.5);
        CGContextStrokePath(g);
        return;
    }
    for (int i = 0; i < 2; i++) { /* les ondes apparaissent avec le volume */
        CGFloat r = 5.5 + i * 4.8, f = i == 0 ? n / 0.25 : (n - 0.35) / 0.3, a = 0.75;
        CGContextSetRGBStrokeColor(g, 1, 1, 1, f < 0 ? 0.2 : f > 1 ? 1 : 0.2 + 0.8 * f);
        CGContextMoveToPoint(g, x + 1.5 + r * cos(a), y - r * sin(a));
        CGContextAddQuadCurveToPoint(g, x + 1.5 + r * 1.28, y, x + 1.5 + r * cos(a), y + r * sin(a));
        CGContextStrokePath(g);
    }
}

static void thermometre(CGContextRef g, CGFloat x, CGFloat y, CGFloat n) {
    CGContextSetLineWidth(g, 1.7);
    CGContextSetLineCap(g, kCGLineCapRound);
    CGContextMoveToPoint(g, x - 3, y - 3);
    CGContextAddLineToPoint(g, x - 3, y + 7);
    CGContextAddQuadCurveToPoint(g, x - 3, y + 10.5, x, y + 10.5);
    CGContextAddQuadCurveToPoint(g, x + 3, y + 10.5, x + 3, y + 7);
    CGContextAddLineToPoint(g, x + 3, y - 3);
    CGContextStrokePath(g);
    rond(g, x, y - 6, 4.8);
    capsule(g, CGRectMake(x - 1.1, y - 6, 2.2, 5 + 10 * n), 1.1); /* le niveau monte */
    CGContextFillPath(g);
}

static void casque(CGContextRef g, CGFloat x, CGFloat y) {
    CGContextSetLineWidth(g, 2.4);
    CGContextSetLineCap(g, kCGLineCapRound);
    CGContextMoveToPoint(g, x - 10, y - 4);
    CGContextAddCurveToPoint(g, x - 11, y + 14, x + 11, y + 14, x + 10, y - 4);
    CGContextStrokePath(g);
    capsule(g, CGRectMake(x - 12, y - 11, 6, 11), 2.6);
    capsule(g, CGRectMake(x + 6, y - 11, 6, 11), 2.6);
    CGContextFillPath(g);
}

static void moniteur(CGContextRef g, CGFloat x, CGFloat y) {
    CGContextSetLineWidth(g, 2);
    capsule(g, CGRectMake(x - 12, y - 5, 24, 16), 3);
    CGContextStrokePath(g);
    capsule(g, CGRectMake(x - 6, y - 11, 12, 2.4), 1.2);
    CGContextFillPath(g);
}

static void dessinerJauge(CGContextRef g, const Etat *e, CGFloat P, CGFloat c, CGFloat H) {
    CGFloat v = H - 29, bas = c - 38, n = e->affiche;
    bool vert = VERTICALE(e->zone), serre = !vert && e->apparence != A_GOUTTE;
    CGFloat longueur = e->chiffre ? (vert ? 100 : serre ? 80 : 92) : 122;
    CGRect fond = rectUV(e->zone, P, bas, v - 5, longueur, 10);
    blanc(g, 0.18);
    capsule(g, fond, 5);
    CGContextFillPath(g);
    if (n > 0.004) {
        CGContextSaveGState(g);
        capsule(g, fond, 5);
        CGContextClip(g);
        teinte(g, e->style, 1);
        CGContextFillRect(g, rectUV(e->zone, P, bas, v - 5, longueur * (n > 1 ? 1 : n), 10));
        CGContextRestoreGState(g);
    }
    blanc(g, 1);
    CGPoint i = pt(e->zone, P, c - 63, v);
    if (e->fonction == F_ECRAN || e->fonction == F_EXTERNE) soleil(g, i.x, i.y, n);
    else if (e->fonction == F_CLAVIER) clavier(g, i.x, i.y, n);
    else if (e->fonction == F_CHALEUR) thermometre(g, i.x, i.y, n);
    else hautParleur(g, i.x, i.y, n);
    if (e->chiffre) {
        CGPoint q = pt(e->zone, P, c + (serre ? 66 : 77), v);
        texte(g, e->chiffre, CGRectMake(q.x - 26, q.y - 8.5, 52, 16), 12, true, 1, 0);
    }
}

/* Style « barre fine » : un trait lumineux au ras du bord. */
static void dessinerFine(CGContextRef g, const Etat *e, CGFloat P, CGFloat c, CGFloat marge) {
    CGFloat a = e->sortie > 1 ? 1 : e->sortie, v = marge + 15 * e->sortie - 4, n = e->affiche > 1 ? 1 : e->affiche;
    CGContextSetAlpha(g, a);
    CGContextSetRGBFillColor(g, 0.05, 0.05, 0.06, 0.72);
    capsule(g, rectUV(e->zone, P, c - 100, v - 6, 200, 12), 6);
    CGContextFillPath(g);
    blanc(g, 0.2);
    capsule(g, rectUV(e->zone, P, c - 97, v - 3, 194, 6), 3);
    CGContextFillPath(g);
    if (n > 0.01) {
        teinte(g, e->style, 1);
        capsule(g, rectUV(e->zone, P, c - 97, v - 3, 194 * n, 6), 3);
        CGContextFillPath(g);
    }
    if (!e->chiffre) return;
    bool vert = VERTICALE(e->zone); /* petite étiquette à hauteur du niveau */
    CGPoint q = pt(e->zone, P, c - 97 + 194 * n, v + (vert ? 34 : 24));
    CGContextSetRGBFillColor(g, 0.05, 0.05, 0.06, 0.82);
    capsule(g, CGRectMake(q.x - 23, q.y - 11, 46, 22), 11);
    CGContextFillPath(g);
    texte(g, e->chiffre, CGRectMake(q.x - 23, q.y - 8.5, 46, 16), 12, true, 1, 0);
}

#define ECART 62.0 /* distance entre deux icônes */

static void dessinerApps(CGContextRef g, const Etat *e, CGFloat P, CGFloat c, CGFloat H, CGFloat a) {
    bool vert = VERTICALE(e->zone);
    Forme f = formeDe(e->fonction, e->zone);
    CGFloat vc = H - (vert ? 48 : 70), sens = vert ? -1 : 1; /* sur un côté, la première app est en haut */
    CGPoint m = pt(e->zone, P, c, vc);

    CGContextSetAlpha(g, a);
    teinte(g, e->style, 0.17); /* cadre de sélection, fixe au centre */
    capsule(g, CGRectMake(m.x - 38, m.y - 38, 76, 76), 19);
    CGContextFillPath(g);

    for (int i = 0; i < e->n; i++) {
        CGFloat k = (i - e->affiche) * sens, loin = fabs(k);
        if (loin > f.visibles) continue;
        CGFloat fin = f.visibles - loin, bord = fin > 1.2 ? 1 : fin / 1.2; /* s'efface vers les bouts */
        CGFloat pres = loin < 1 ? 1 - loin : 0;                          /* grossit au centre */
        CGFloat t = 42 + 18 * pres;
        CGFloat u = c + k * ECART + (k < 0 ? -1 : 1) * 9 * (loin < 1 ? loin : 1);
        CGPoint p = pt(e->zone, P, u, vc + (i == e->choix ? 11 * sin(e->saut * M_PI) : 0));
        CGContextSetAlpha(g, a * bord * (0.62 + 0.38 * pres));
        if (e->genres) { /* sortie audio */
            blanc(g, 0.13);
            capsule(g, CGRectMake(p.x - t / 2, p.y - t / 2, t, t), t * 0.24);
            CGContextFillPath(g);
            if (i == e->choix) teinte(g, e->style, 1);
            else blanc(g, 1);
            if (e->genres[i] == G_CASQUE) casque(g, p.x, p.y);
            else if (e->genres[i] == G_ECRAN) moniteur(g, p.x, p.y);
            else if (e->genres[i] == G_SYMBOLE) {
                if (e->icones[i]) CGContextDrawImage(g, CGRectMake(p.x - t * 0.32, p.y - t * 0.32, t * 0.64, t * 0.64), e->icones[i]);
                else rond(g, p.x, p.y, 6);
            } else hautParleur(g, p.x, p.y, 1);
        } else if (e->icones[i]) CGContextDrawImage(g, CGRectMake(p.x - t / 2, p.y - t / 2, t, t), e->icones[i]);
        if (e->actives[i]) { /* point = application déjà ouverte */
            CGContextSetAlpha(g, a * bord);
            blanc(g, 0.8);
            p = pt(e->zone, P, u, vc - (vert ? 42.5 : 46));
            rond(g, p.x, p.y, 2);
        }
    }
    CGContextSetAlpha(g, a);
    if (!e->nom) return;
    if (!vert) {
        texte(g, e->nom, rectUV(e->zone, P, c - 150, H - 29, 300, 18), 13, true, 1, 0);
        return;
    }
    CGFloat l = largeurTexte(e->nom, 13, true) + 26; /* étiquette à côté */
    if (l > f.extra - 20) l = f.extra - 20;
    CGRect q = rectUV(e->zone, P, c - 14, H + 9, 28, l);
    CGContextSetRGBFillColor(g, 0.05, 0.05, 0.06, 1);
    capsule(g, q, 14);
    CGContextFillPath(g);
    texte(g, e->nom, CGRectMake(q.origin.x + 10, q.origin.y + 5.5, q.size.width - 20, 18), 13, true, 1, 0);
}

static void triangle(CGContextRef g, CGFloat x, CGFloat y, CGFloat t, int sens) {
    CGContextMoveToPoint(g, x - sens * t * 0.5, y - t * 0.62);
    CGContextAddLineToPoint(g, x + sens * t * 0.55, y);
    CGContextAddLineToPoint(g, x - sens * t * 0.5, y + t * 0.62);
    CGContextClosePath(g);
}

/* Morceau précédent (sens -1) ou suivant (+1) ; s'allume quand le geste l'a déclenché. */
static void sauter(CGContextRef g, const Etat *e, CGFloat x, CGFloat y, int sens) {
    if (e->sens == sens) teinte(g, e->style, 1);
    else blanc(g, 0.45);
    triangle(g, x - sens * 4, y, 8, sens);
    triangle(g, x + sens * 3, y, 8, sens);
    CGContextFillPath(g);
    capsule(g, CGRectMake(x + sens * 9 - 1, y - 5, 2, 10), 1);
    CGContextFillPath(g);
}

static void dessinerMusique(CGContextRef g, const Etat *e, CGFloat P, CGFloat c, CGFloat H) {
    bool vert = VERTICALE(e->zone);
    CGPoint m = pt(e->zone, P, c, H - (vert ? 84 : 48));
    CGFloat x = m.x, y = m.y;
    CGFloat ax = vert ? x : x - 112, ay = vert ? y + 54 : y, at = vert ? 70 : 58; /* pochette */
    CGFloat ox = vert ? 0 : e->elan, oy = vert ? e->elan : 0; /* suit le doigt */

    sauter(g, e, vert ? x : x + 172, vert ? y + 112 : y, 1);
    sauter(g, e, vert ? x : x - 172, vert ? y - 108 : y, -1);

    if (e->pochette) { /* remplit le carré, même si l'image est en largeur (vidéos) */
        CGFloat il = CGImageGetWidth(e->pochette), ih = CGImageGetHeight(e->pochette), k = at / fmax(1, fmin(il, ih));
        CGContextSaveGState(g);
        capsule(g, CGRectMake(ax + ox - at / 2, ay + oy - at / 2, at, at), 10);
        CGContextClip(g);
        CGContextDrawImage(g, CGRectMake(ax + ox - il * k / 2, ay + oy - ih * k / 2, il * k, ih * k), e->pochette);
        CGContextRestoreGState(g);
        if (e->logo) CGContextDrawImage(g, CGRectMake(ax + ox + at / 2 - 17, ay + oy - at / 2 - 5, 23, 23), e->logo);
    } else if (e->logo) CGContextDrawImage(g, CGRectMake(ax + ox - at / 2, ay + oy - at / 2, at, at), e->logo);
    else { /* note de musique */
        teinte(g, e->style, 0.22);
        capsule(g, CGRectMake(ax + ox - at / 2, ay + oy - at / 2, at, at), 13);
        CGContextFillPath(g);
        teinte(g, e->style, 1);
        rond(g, ax + ox - 5, ay + oy - 9, 5);
        capsule(g, CGRectMake(ax + ox - 2.4, ay + oy - 9, 2.6, 24), 1.3);
        CGContextFillPath(g);
        CGContextMoveToPoint(g, ax + ox - 0.5, ay + oy + 15);
        CGContextAddQuadCurveToPoint(g, ax + ox + 9, ay + oy + 11, ax + ox + 9, ay + oy + 3);
        CGContextAddLineToPoint(g, ax + ox - 0.5, ay + oy + 8);
        CGContextClosePath(g);
        CGContextFillPath(g);
    }

    CGFloat tx = vert ? x - 70 : x - 72, tl = vert ? 140 : 172, ty = vert ? y - 6 : y + 3;
    int cote = vert ? 0 : -1;
    if (!vert && !e->artiste && e->progres < 0) ty = y - 9; /* titre seul : centré */
    texte(g, e->titre, CGRectMake(tx + ox, ty + oy, tl, 19), 14, true, 1, cote);
    if (e->artiste) texte(g, e->artiste, CGRectMake(tx + ox, ty + oy - 18, tl, 17), 12, false, 0.65, cote);
    if (e->progres >= 0) {
        CGFloat py = ty - 29;
        blanc(g, 0.18);
        capsule(g, CGRectMake(tx + ox, py + oy, tl, 4), 2);
        CGContextFillPath(g);
        CGFloat l = tl * (e->progres > 1 ? 1 : e->progres);
        if (l > 1) {
            teinte(g, e->style, 1);
            capsule(g, CGRectMake(tx + ox, py + oy, l, 4), 2);
            CGContextFillPath(g);
        }
    }
    if (e->artiste || e->progres >= 0) { /* clic = pause / lecture */
        CGFloat bx = vert ? x : x + 130, by = vert ? y - 66 : y;
        blanc(g, 1);
        if (e->joue) {
            capsule(g, CGRectMake(bx - 7, by - 8, 5, 16), 1.6);
            capsule(g, CGRectMake(bx + 2, by - 8, 5, 16), 1.6);
        } else triangle(g, bx + 1, by, 15, 1);
        CGContextFillPath(g);
    }
}

static void dessinerMinuteur(CGContextRef g, const Etat *e, CGFloat P, CGFloat c, CGFloat H) {
    bool vert = VERTICALE(e->zone);
    CGPoint m = pt(e->zone, P, c + (vert ? 0 : 26), H - (vert ? 66 : 38));
    bool large = e->fonction == F_INFOS;
    CGFloat ax = vert ? m.x : m.x - (large ? 142 : 98), ay = vert ? m.y + 44 : m.y;
    CGFloat lt = vert ? (large ? 156 : 124) : large ? 262 : 190, taille = large ? 18 : 23;
    if (e->reste < 0) { /* icône sur une tuile */
        teinte(g, e->style, 0.2);
        capsule(g, CGRectMake(ax - 23, ay - 23, 46, 46), 12);
        CGContextFillPath(g);
        if (e->logo) CGContextDrawImage(g, CGRectMake(ax - 15, ay - 15, 30, 30), e->logo);
    } else {
        CGContextSetLineWidth(g, 4.5);
        CGContextSetLineCap(g, kCGLineCapRound);
        blanc(g, 0.18);
        CGContextAddArc(g, ax, ay, 19, 0, 2 * M_PI, 0);
        CGContextStrokePath(g);
        if (e->reste > 0.002) {
            teinte(g, e->style, 1);
            CGContextAddArc(g, ax, ay, 19, M_PI / 2, M_PI / 2 - 2 * M_PI * fmin(0.9999, e->reste), 1);
            CGContextStrokePath(g);
        }
    }
    CGRect t = vert ? CGRectMake(m.x - lt / 2, m.y - 20, lt, 32) : CGRectMake(ax + 32, m.y - (large ? 0 : 3), lt, large ? 25 : 30);
    texte(g, e->duree, t, taille, true, 1, vert ? 0 : -1);
    t.origin.y -= large && !vert ? 18 : 15;
    t.size.height = 16;
    texte(g, e->consigne, t, 11.5, false, 0.65, vert ? 0 : -1);
}

static void dessiner(CGContextRef g, const Etat *e) {
    if (e->sortie <= 0) return;
    Forme f = formeDe(e->fonction, e->zone);
    CGFloat t = e->style.taille, marge = e->marge / t;
    CGFloat P = profondeurDe(f, marge), p = e->sortie < 1 ? e->sortie : 1;
    CGFloat c = longueurDe(f) / 2, H = (f.h + marge) * e->sortie, plat = f.plat * (0.7 + 0.3 * p);
    if (estJauge(e->fonction)) c += e->elan;
    CGContextScaleCTM(g, t, t);
    if (e->apparence == A_FINE && estJauge(e->fonction)) {
        dessinerFine(g, e, P, c, marge);
        return;
    }
    bool flotte = e->apparence != A_GOUTTE; /* panneau arrondi, détaché du bord */
    if (flotte) H = f.h + 12 + marge + (e->sortie - 1) * (f.h + marge + 34);

    CGContextSaveGState(g);
    CGColorRef ombre = CGColorCreateGenericRGB(0, 0, 0, 0.35);
    CGContextSetShadowWithColor(g, CGSizeMake(0, 0), 16, ombre);
    CGColorRelease(ombre);
    CGContextSetRGBFillColor(g, 0.05, 0.05, 0.06, e->apparence == A_VERRE ? 0.62 : 1);
#define FORME() \
    (flotte ? capsule(g, rectUV(e->zone, P, c - f.plat - 14, H - f.h, 2 * f.plat + 28, f.h), 26) \
            : goutte(g, e->zone, P, c, plat, H))
    FORME();
    CGContextFillPath(g);
    CGContextRestoreGState(g);
    CGContextSetRGBStrokeColor(g, 1, 1, 1, e->apparence == A_VERRE ? 0.3 : 0.13); /* liseré visible sur fond noir */
    CGContextSetLineWidth(g, 1);
    FORME();
    CGContextStrokePath(g);
#undef FORME

    /* Le contenu suit la goutte et apparaît quand elle est assez sortie. */
    CGFloat a = (e->sortie - 0.45) / 0.45;
    if (a <= 0) return;
    if (a > 1) a = 1;
    CGContextSetAlpha(g, a);
    if (estListe(e->fonction)) dessinerApps(g, e, P, c, H, a);
    else if (e->fonction == F_MUSIQUE) dessinerMusique(g, e, P, c, H);
    else if (estJauge(e->fonction)) dessinerJauge(g, e, P, c, H);
    else dessinerMinuteur(g, e, P, c, H);
}

/* Icône de l'application, dans un carré de 1024. */
static void dessinerIcone(CGContextRef g) {
    CGContextSetRGBFillColor(g, 0.10, 0.10, 0.12, 1);
    capsule(g, CGRectMake(100, 100, 824, 824), 186);
    CGContextFillPath(g);
    CGContextSetRGBFillColor(g, 0.22, 0.22, 0.25, 1);
    capsule(g, CGRectMake(232, 292, 560, 440), 64);
    CGContextFillPath(g);
    static const CGFloat traits[4][4] = { { 262, 402, 34, 220 }, { 728, 402, 34, 220 }, { 372, 322, 280, 34 }, { 372, 668, 280, 34 } };
    static const int f[4] = { F_ECRAN, F_CLAVIER, F_SON, F_MUSIQUE };
    for (int i = 0; i < 4; i++) {
        teinte(g, CONFIG_DEFAUT.style[f[i]], 1);
        capsule(g, CGRectMake(traits[i][0], traits[i][1], traits[i][2], traits[i][3]), 17);
        CGContextFillPath(g);
    }
}

/* ======================== Animation ======================== */

typedef struct {
    double sortie, vitesse; /* ressort */
    double affiche, elan;
} Anim;

/* Avance l'animation de dt secondes ; renvoie false quand tout est rentré. */
static bool avancer(Anim *a, bool visible, double niveau, double dt) {
    if (dt > 1.0 / 30) dt = 1.0 / 30;
    /* souple à la sortie, sans rebond au retour */
    double raideur = visible ? 340 : 260, frein = visible ? 25 : 34;
    a->vitesse += ((visible ? 1 : 0) - a->sortie) * raideur * dt - a->vitesse * frein * dt;
    a->sortie += a->vitesse * dt;
    if (a->sortie < 0) { a->sortie = 0; a->vitesse = 0; }
    a->affiche += (niveau - a->affiche) * (1 - exp(-dt * 24));
    a->elan *= exp(-dt * 9);
    return visible || a->sortie > 0.004;
}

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
FIN_DU_CODE

cat > "$TMP/pochette.m" <<'FIN_POCHETTE'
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
FIN_POCHETTE

cat > "$TMP/interface.html" <<'FIN_INTERFACE'
<!DOCTYPE html>
<html lang="fr">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Bords du trackpad</title>
<style>
:root {
  color-scheme: light dark;
  --fond: #e9ebee; --plan: #f7f8f9; --alu: #dfe2e6; --alu2: #cfd3d8; --encre: #16181c; --doux: #5d636c;
  --trait: rgba(20,24,30,.13); --creux: rgba(20,24,30,.06); --erreur: #b3261e; --bouton: #16181c; --surbouton: #fff;
}
@media (prefers-color-scheme: dark) {
  :root { --fond: #1b1d21; --plan: #24272c; --alu: #33373d; --alu2: #282b30; --encre: #f1f2f4; --doux: #a2a8b1;
    --trait: rgba(255,255,255,.13); --creux: rgba(255,255,255,.07); --erreur: #ff8a80; --bouton: #f1f2f4; --surbouton: #16181c; }
}
* { box-sizing: border-box; margin: 0; }
[hidden] { display: none !important; }
html, body { height: 100%; }
body { font: 13px/1.4 -apple-system, BlinkMacSystemFont, "SF Pro Text", Inter, sans-serif; color: var(--encre); background: var(--fond);
  display: grid; grid-template: auto minmax(0, 1fr) auto / minmax(0, 1fr) 356px; user-select: none; -webkit-user-select: none; cursor: default; }
button, input { font: inherit; color: inherit; }
button { border: 0; background: none; cursor: default; }
:focus-visible { outline: 2px solid var(--encre); outline-offset: 2px; }
h2 { font-size: 15px; font-weight: 600; }
.etiquette { font-weight: 500; }
.note { color: var(--doux); font-size: 12px; }

/* En-tête : où s'appliquent les emplacements */
#tete { grid-column: 1 / -1; display: flex; align-items: center; gap: 18px; padding: 10px 20px 10px 24px; background: var(--plan); border-bottom: 1px solid var(--trait); }
#portees { flex: 1; display: flex; gap: 6px; overflow-x: auto; padding: 3px; scrollbar-width: none; }
#portees button { flex: none; display: inline-flex; align-items: center; gap: 6px; height: 32px; padding: 0 12px; border-radius: 10px; font-weight: 500; }
#portees button:hover { background: var(--creux); }
#portees button[aria-pressed="true"] { background: var(--encre); color: var(--plan); }
#portees img { width: 18px; height: 18px; }
#general.pause { opacity: .45; }

/* Trackpad */
#gauche { display: flex; flex-direction: column; padding: 22px 24px 18px; gap: 18px; min-width: 0; min-height: 0; overflow-y: auto; }
#pave { position: relative; flex: 1 1 300px; min-height: 270px; border-radius: 22px; background: linear-gradient(var(--alu), var(--alu2));
  box-shadow: inset 0 0 0 1px var(--trait), inset 0 1px 0 rgba(255,255,255,.35); }
@media (prefers-color-scheme: dark) { #pave { box-shadow: inset 0 0 0 1px var(--trait); } }
.place { position: absolute; display: flex; align-items: center; justify-content: center; gap: 7px; border-radius: 13px; font-weight: 500;
  color: var(--encre); background: color-mix(in srgb, var(--c, transparent) 38%, var(--plan)); box-shadow: inset 0 0 0 1px var(--trait);
  transition: left .25s, top .25s, width .25s, height .25s, box-shadow .15s; overflow: hidden; }
.place svg { width: 19px; height: 19px; flex: none; }
.place[data-f="rien"] { background: transparent; box-shadow: inset 0 0 0 1.5px var(--trait); color: var(--doux); }
.place:hover { box-shadow: inset 0 0 0 1.5px var(--doux); }
.place[aria-pressed="true"] { box-shadow: inset 0 0 0 2.5px var(--encre); }
#ecran { position: absolute; border-radius: 10px; overflow: hidden; background: linear-gradient(155deg, #7d97b5, #b9c4cf 55%, #d9d2c8);
  box-shadow: 0 0 0 5px #0d0d0f, 0 8px 22px rgba(0,0,0,.22); transition: inset .25s; }
#ecran svg { position: absolute; inset: 0; width: 100%; height: 100%; }

/* Général */
#general { display: grid; grid-template-columns: 1fr 1fr; gap: 14px 28px; flex: none; }
.segments { display: grid; grid-auto-flow: column; grid-auto-columns: 1fr; gap: 2px; padding: 2px; border-radius: 10px; background: var(--creux); margin-top: 7px; }
.segments button { height: 28px; border-radius: 8px; font-weight: 500; }
.segments button[aria-checked="true"] { background: var(--plan); box-shadow: 0 0 0 1px var(--trait), 0 1px 3px rgba(0,0,0,.14); }
.lien { padding: 0; font-weight: 500; text-decoration: underline; text-underline-offset: 2px; }
.ligne { display: flex; align-items: center; justify-content: space-between; gap: 12px; min-height: 26px; }
#pauses { grid-column: 1 / -1; }
#liste { display: flex; flex-wrap: wrap; gap: 7px; margin-top: 8px; }
.puce { display: inline-flex; align-items: center; gap: 6px; height: 30px; padding: 0 6px 0 7px; border-radius: 9px; background: var(--plan); box-shadow: inset 0 0 0 1px var(--trait); }
.puce img { width: 18px; height: 18px; }
.puce button, .rang button { width: 20px; height: 20px; border-radius: 6px; color: var(--doux); font-size: 15px; line-height: 1; }
.puce button:hover, .rang button:hover:enabled { background: var(--creux); color: var(--encre); }
.ajouter { height: 30px; padding: 0 12px; border-radius: 9px; box-shadow: inset 0 0 0 1px var(--trait); font-weight: 500; }
.ajouter:hover { background: var(--creux); }

.rang { display: flex; align-items: center; gap: 8px; height: 32px; }
.rang img { width: 20px; height: 20px; }
.rang span { flex: 1; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.rang button:disabled { opacity: .3; }
#mesapps { margin: 8px 0 4px; }
#sorties { margin: 7px 0 8px; display: grid; gap: 5px; }
#sorties button { display: flex; align-items: center; gap: 9px; width: 100%; min-height: 34px; padding: 4px 11px; border-radius: 10px; background: var(--creux); text-align: left; }
#sorties button:not(.active):hover:enabled { box-shadow: inset 0 0 0 1px var(--trait); }
#sorties button b { flex: 1; font-weight: 500; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
#sorties button small { font-size: 12px; color: var(--doux); }
#sorties button.active { box-shadow: inset 0 0 0 2px var(--encre); }

/* Panneau de droite */
#droite { background: var(--plan); border-left: 1px solid var(--trait); padding: 22px 20px 18px; display: flex; flex-direction: column; gap: 18px; overflow-y: auto; }
#choix { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 6px; margin-top: 4px; }
#choix h3 { grid-column: 1 / -1; font-size: 12px; font-weight: 500; color: var(--doux); margin-top: 9px; }
#choix button { display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 3px; height: 60px; padding: 0 2px; border-radius: 11px; background: var(--creux); font-weight: 500; font-size: 12px; }
#choix button svg { width: 20px; height: 20px; }
#choix button small { font-size: 11px; font-weight: 400; color: var(--doux); line-height: 1; }
#choix button[aria-checked="true"] small { color: inherit; opacity: .8; }
#choix button:hover { box-shadow: inset 0 0 0 1px var(--trait); }
#choix button[aria-checked="true"] { background: color-mix(in srgb, var(--c, #888) 42%, var(--plan)); box-shadow: inset 0 0 0 2px var(--encre); }
#style { display: flex; flex-direction: column; gap: 16px; border-top: 1px solid var(--trait); padding-top: 16px; }
#couleurs { display: flex; gap: 11px; margin-top: 8px; }
#couleurs button, #couleurs label { width: 27px; height: 27px; border-radius: 50%; background: var(--c); box-shadow: inset 0 0 0 1px rgba(0,0,0,.18); position: relative; }
#couleurs [aria-checked="true"] { box-shadow: inset 0 0 0 1px rgba(0,0,0,.18), 0 0 0 2px var(--plan), 0 0 0 4px var(--encre); }
#couleurs label { background: conic-gradient(#ff5f57, #ffd14d, #7be495, #66c7ff, #b98cff, #ff5f57); }
#couleurs label:focus-within { outline: 2px solid var(--encre); outline-offset: 3px; }
#couleurs input { position: absolute; inset: 0; width: 100%; height: 100%; opacity: 0; }
input[type=range] { appearance: none; -webkit-appearance: none; width: 100%; height: 22px; background: none; display: block; }
input[type=range]::-webkit-slider-runnable-track { height: 5px; border-radius: 3px; background: linear-gradient(var(--encre), var(--encre)) 0 / var(--p, 50%) 100% no-repeat, var(--trait); }
input[type=range]::-webkit-slider-thumb { -webkit-appearance: none; width: 19px; height: 19px; margin-top: -7px; border-radius: 50%; background: #fff; box-shadow: 0 0 0 .5px rgba(0,0,0,.25), 0 1px 4px rgba(0,0,0,.3); }
.bornes { display: flex; justify-content: space-between; }
.inter { appearance: none; -webkit-appearance: none; flex: none; width: 38px; height: 22px; border-radius: 11px; background: var(--trait); position: relative; transition: background .15s; }
.inter::after { content: ""; position: absolute; left: 2px; top: 2px; width: 18px; height: 18px; border-radius: 50%; background: #fff; box-shadow: 0 1px 3px rgba(0,0,0,.3); transition: left .15s; }
.inter:checked { background: #34a853; }
.inter:checked::after { left: 18px; }

/* Pied */
#pied { grid-column: 1 / -1; display: flex; align-items: center; gap: 12px; padding: 12px 20px; border-top: 1px solid var(--trait); background: var(--plan); }
#etat { flex: 1; color: var(--doux); }
#etat.erreur { color: var(--erreur); }
#pied button { height: 34px; padding: 0 16px; border-radius: 10px; font-weight: 600; }
#annuler { box-shadow: inset 0 0 0 1px var(--trait); }
#annuler:hover { background: var(--creux); }
#appliquer { background: var(--bouton); color: var(--surbouton); min-width: 112px; }
#pied button:disabled { opacity: .38; }
.extra { display: grid; gap: 8px; }
.extra .ajouter { justify-self: start; }
.champ { height: 32px; padding: 0 10px; border: 0; border-radius: 9px; background: var(--fond); box-shadow: inset 0 0 0 1px var(--trait); min-width: 0; user-select: text; -webkit-user-select: text; }
.cote { display: flex; gap: 7px; } .cote .champ { flex: 1; }
.nombre { width: 62px; text-align: center; }
#villes { display: grid; gap: 4px; } #villes button { text-align: left; min-height: 32px; padding: 4px 10px; border-radius: 9px; background: var(--creux); }
#villes button:hover { box-shadow: inset 0 0 0 1px var(--trait); }
#acces { padding: 11px 13px; border-radius: 12px; background: #ffd14d; color: #16181c; }
#acces .note { color: inherit; } #acces .ajouter { box-shadow: inset 0 0 0 1.5px rgba(22,24,28,.4); }
#ambiances { flex: none; margin: 0; width: 196px; }
#touche { min-width: 128px; height: 32px; padding: 0 12px; border-radius: 9px; background: var(--plan); box-shadow: inset 0 0 0 1px var(--trait); font-weight: 600; letter-spacing: .04em; }
#touche.ecoute { box-shadow: inset 0 0 0 2px var(--encre); font-weight: 500; letter-spacing: 0; }
#barres { display: grid; grid-template-columns: auto minmax(0, 1fr) auto; gap: 8px 12px; align-items: center; margin-top: 18px; }
#barres i { display: block; height: 16px; border-radius: 5px; background: var(--c); min-width: 3px; box-shadow: inset 0 0 0 1px var(--trait); } #barres b { font-weight: 600; text-align: right; font-variant-numeric: tabular-nums; }

/* Démo, aide, accueil */
#demo, #aidebtn { flex: none; height: 32px; padding: 0 13px; border-radius: 16px; font-weight: 600; }
#demo { background: #ffd14d; color: #16181c; }
#aidebtn { box-shadow: inset 0 0 0 1px var(--trait); font-weight: 500; }
#aidebtn:hover { background: var(--creux); }
.pro { display: inline-block; padding: 1px 6px 1.5px; border-radius: 6px; background: #ffd14d; color: #16181c; font-size: 10.5px; font-weight: 600; line-height: 1.3; vertical-align: 1px; margin-left: 5px; }
#choix button { position: relative; }
#choix .pro { position: absolute; top: 4px; right: 4px; margin: 0; width: 7px; height: 7px; padding: 0; border-radius: 50%; font-size: 0; }
.place.vivant { animation: vivant .9s; }
@keyframes vivant { 30% { box-shadow: inset 0 0 0 3px var(--encre), 0 0 0 6px color-mix(in srgb, var(--c) 60%, transparent); } }
dialog { margin: auto; border: 0; padding: 26px 28px 24px; border-radius: 20px; width: min(560px, calc(100vw - 40px)); max-height: calc(100vh - 40px); overflow: auto; background: var(--plan); color: var(--encre); box-shadow: 0 0 0 1px var(--trait), 0 30px 80px rgba(0,0,0,.35); }
dialog::backdrop { background: rgba(10,11,13,.45); }
dialog h2 { font-size: 24px; line-height: 1.15; letter-spacing: -.01em; margin-bottom: 6px; }
dialog table { width: 100%; border-collapse: collapse; margin: 18px 0 20px; }
dialog th, dialog td { padding: 8px 0; border-bottom: 1px solid var(--trait); text-align: center; font-weight: 400; }
dialog th:first-child, dialog td:first-child { text-align: left; }
dialog thead th { font-weight: 600; } dialog td + td, dialog th + th { width: 84px; }
.boutons { display: flex; flex-wrap: wrap; gap: 9px; margin-top: 18px; }
.b { height: 34px; padding: 0 16px; border-radius: 10px; font-weight: 600; box-shadow: inset 0 0 0 1px var(--trait); }
.b:hover { background: var(--creux); }
.b.plein { background: var(--bouton); color: var(--surbouton); box-shadow: none; }
.b.danger { color: var(--erreur); }
.b:disabled { opacity: .4; }
.infos { margin: 16px 0 0; display: grid; grid-template-columns: auto 1fr; gap: 6px 18px; }
.infos dt { color: var(--doux); }
#accueil { position: fixed; inset: 0; z-index: 5; background: #ffd14d; color: #16181c; display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1fr); align-items: center; gap: 44px; padding: 40px 52px; overflow: auto; }
#accueil[hidden] { display: none; }
#accueil h1 { font-size: 42px; line-height: 1.04; letter-spacing: -.025em; margin-bottom: 12px; text-wrap: balance; }
#accueil > div > p { font-size: 16px; max-width: 36ch; }
#pas { list-style: none; padding: 0; margin: 24px 0 26px; display: grid; gap: 8px; }
#pas li { display: flex; align-items: center; gap: 12px; padding: 11px 14px; border-radius: 14px; background: rgba(255,255,255,.42); }
#pas li.la { background: #fff; }
#pas li.fait { background: #16181c; color: #fff; }
#pas svg { width: 24px; height: 24px; flex: none; }
#pas b { display: block; font-weight: 600; font-size: 14px; } #pas span { flex: 1; } #pas i { font-style: normal; font-weight: 600; font-size: 12.5px; }
#accueil .b { height: 42px; padding: 0 22px; font-size: 15px; } #accueil .b.plein { background: #16181c; color: #fff; } #accueil .b:not(.plein) { box-shadow: inset 0 0 0 1.5px rgba(22,24,28,.35); }
#accueil :focus-visible { outline-color: #16181c; }
#dessin { position: relative; aspect-ratio: 1.5; border-radius: 30px; background: #f4f5f6; box-shadow: 0 26px 60px rgba(90,60,0,.28), inset 0 0 0 1px rgba(0,0,0,.08); }
#dessin .bande { position: absolute; border-radius: 12px; background: var(--c); }
#dessin .doigt { position: absolute; width: 40px; height: 40px; margin: -20px; border-radius: 50%; background: rgba(22,24,28,.86); box-shadow: 0 0 0 9px rgba(22,24,28,.14); animation: glisse 1.9s cubic-bezier(.45,0,.3,1) infinite; }
@keyframes glisse { 0% { translate: 0 0; opacity: 0; } 15% { opacity: 1; } 75% { opacity: 1; } 100% { translate: var(--dx) var(--dy); opacity: 0; } }
#dessin p { position: absolute; inset: 0; display: grid; place-items: center; font-size: 17px; font-weight: 600; text-align: center; padding: 0 22%; color: #16181c; }
@media (prefers-reduced-motion: reduce) { * { transition: none !important; animation: none !important; } }
</style>
</head>
<body>
<header id="tete">
  <div class="segments" id="ambiances" role="radiogroup" aria-label="Ambiance"></div>
  <div id="portees" role="group" aria-label="Emplacements pour"></div>
  <button id="demo">Démo : tout est débloqué</button>
  <button id="aidebtn">Aide</button>
  <label class="ligne"><span class="etiquette">Gestes activés</span><input type="checkbox" class="inter" id="actif"></label>
</header>
<main id="gauche">
  <div id="pave" role="group" aria-label="Trackpad : choisis un bord"><div id="ecran" aria-hidden="true"><svg id="apercu"></svg></div></div>
  <section id="general">
    <div>
      <label class="etiquette" for="zone">Largeur des bords sensibles</label>
      <input type="range" id="zone" min="0.6" max="1.6" step="0.05">
      <div class="bornes note"><span>Étroits</span><span>Larges</span></div>
    </div>
    <div>
      <span class="etiquette" id="lstyle">Style des animations</span><span class="pro">Pro</span>
      <div class="segments" id="apparence" role="radiogroup" aria-labelledby="lstyle"></div>
    </div>
    <div>
      <label class="ligne"><span class="etiquette">Vibration du trackpad</span><input type="checkbox" class="inter" id="vibration"></label>
      <div class="segments" id="force" role="radiogroup" aria-label="Force de la vibration"></div>
      <p class="note" id="essai" role="status"></p>
    </div>
    <div>
      <label class="ligne"><span class="etiquette">Afficher le pourcentage</span><input type="checkbox" class="inter" id="pourcentage"></label>
      <p class="note">Le chiffre exact à côté de chaque jauge.</p>
    </div>
    <div class="ligne" style="grid-column: 1 / -1">
      <div><span class="etiquette">Raccourci clavier pour couper ou rallumer les gestes</span><p class="note" id="aidetouche">Clique, puis tape ta combinaison.</p></div>
      <button id="touche"></button>
    </div>
    <div id="pauses">
      <span class="etiquette">Couper les gestes dans ces apps</span>
      <div id="liste"></div>
    </div>
  </section>
</main>
<aside id="droite">
  <div>
    <h2 id="titre"></h2>
    <p class="note" id="aide"></p>
    <div id="choix" role="radiogroup" aria-labelledby="titre"></div>
  </div>
  <label class="ligne"><span class="etiquette">Couper ce bord en deux</span><input type="checkbox" class="inter" id="deux"></label>
  <div id="listeapps">
    <span class="etiquette" id="lapps">Apps de la barre</span>
    <div class="segments" id="modeapps" role="radiogroup" aria-labelledby="lapps"></div>
    <div id="mesapps"></div>
  </div>
  <div class="extra" id="acces" hidden>
    <strong>Autorisation à donner</strong>
    <p class="note">macOS doit autoriser « Bords du trackpad » dans Accessibilité pour cette fonction. À refaire après une mise à jour.</p>
    <button class="ajouter" id="donneracces">Autoriser</button>
  </div>
  <div class="extra" id="pomodoro">
    <div class="ligne"><label for="ptravail">Travail (minutes)</label><input class="champ nombre" id="ptravail" type="number" min="5" max="90"></div>
    <div class="ligne"><label for="prepos">Pause (minutes)</label><input class="champ nombre" id="prepos" type="number" min="1" max="45"></div>
    <p class="note">Après 4 périodes de travail, la pause est trois fois plus longue.</p>
  </div>
  <div class="extra" id="meteo">
    <span class="etiquette" id="nomville"></span>
    <form class="cote" id="chercher"><input class="champ" id="ville" placeholder="Ta ville" aria-label="Ta ville" autocomplete="off"><button class="ajouter">Chercher</button></form>
    <div id="villes" role="status"></div>
    <p class="note">Météo fournie par Open-Meteo : seuls le nom de la ville cherchée et sa position leur sont envoyés. Le calendrier reste sur ton Mac.</p>
  </div>
  <div class="extra" id="copiesnote"><p class="note">Garde tes 20 dernières copies de texte, en mémoire seulement : tout s'efface quand le Mac redémarre. Les mots de passe marqués comme secrets sont ignorés.</p></div>
  <div id="listesorties">
    <span class="etiquette">Sorties trouvées</span>
    <div id="sorties"></div>
    <p class="note" id="essaisortie" role="status"></p>
  </div>
  <div id="style">
    <div><span class="etiquette" id="lcouleur">Couleur</span><div id="couleurs" role="radiogroup" aria-labelledby="lcouleur"></div></div>
    <div><label class="etiquette" for="taille">Taille de l'animation</label><span class="pro">Pro</span>
      <input type="range" id="taille" min="0.7" max="1.3" step="0.05"><div class="bornes note"><span>Petite</span><span>Grande</span></div></div>
    <div><label class="etiquette" for="vitesse">Vitesse du réglage</label>
      <input type="range" id="vitesse" min="0.4" max="2.2" step="0.1"><div class="bornes note"><span>Précise</span><span>Rapide</span></div></div>
  </div>
</aside>
<footer id="pied">
  <span id="etat" role="status"></span>
  <button id="annuler">Annuler</button>
  <button id="appliquer">Appliquer</button>
</footer>
<dialog id="offre" aria-labelledby="toffre">
  <h2 id="toffre">Tout est débloqué</h2>
  <p>Cette démo donne accès à toutes les fonctions, sans paiement ni limite de temps. L'étiquette <span class="pro" style="margin:0">Pro</span> montre seulement ce qu'une version payante contiendrait.</p>
  <table>
    <thead><tr><th scope="col">Fonction</th><th scope="col">Gratuit</th><th scope="col">Pro</th></tr></thead>
    <tbody id="lignes"></tbody>
  </table>
  <button class="b plein" data-fermer>Continuer</button>
</dialog>
<dialog id="apropos" aria-labelledby="tapropos">
  <h2 id="tapropos">Bords du trackpad</h2>
  <p>Les gestes marchent même quand cette fenêtre est fermée, et reviennent tout seuls au démarrage du Mac.</p>
  <dl class="infos"><dt>Version</dt><dd id="version">?</dd><dt>Arrière-plan</dt><dd id="fond" role="status">Vérification…</dd></dl>
  <div class="boutons" id="actions">
    <button class="b plein" data-fermer>Fermer</button>
    <button class="b" id="revoir">Revoir l'accueil</button>
    <button class="b" id="voirstats">Statistiques</button>
    <button class="b" id="exporter">Exporter mes réglages</button>
    <button class="b" id="importer">Importer</button>
    <button class="b" id="relancer">Relancer</button>
    <button class="b danger" id="enlever">Désinstaller…</button>
  </div>
  <div id="sur" hidden>
    <p style="margin-top:18px"><strong>Désinstaller complètement ?</strong> Les gestes s'arrêtent, tes réglages sont effacés et l'app va à la corbeille.</p>
    <div class="boutons"><button class="b" id="garder">Garder l'app</button><button class="b danger" id="oui">Désinstaller</button></div>
  </div>
</dialog>
<dialog id="stats" aria-labelledby="tstats">
  <h2 id="tstats">Tes gestes</h2>
  <p id="resumestats"></p>
  <div id="barres"></div>
  <div class="boutons"><button class="b plein" data-fermer>Fermer</button><button class="b" id="effacerstats">Effacer</button></div>
</dialog>
<section id="accueil" aria-labelledby="taccueil" hidden>
  <div>
    <h1 id="taccueil">Ton trackpad a des bords magiques</h1>
    <p id="phrase"></p>
    <ul id="pas"></ul>
    <div class="boutons"><button class="b plein" id="commencer">Commencer</button></div>
  </div>
  <div id="dessin" aria-hidden="true"></div>
</section>
<script>
"use strict";
const $ = id => document.getElementById(id);
const DEFAUT = {
  version: 1,
  bords: { gauche: ["ecran", "ecran"], droite: ["clavier", "clavier"], bas: ["apps", "apps"], haut: ["son", "musique"] },
  fonctions: {
    ecran: { couleur: "#ffd14d", taille: 1, vitesse: 1 }, clavier: { couleur: "#9edbff", taille: 1, vitesse: 1 },
    son: { couleur: "#7be495", taille: 1, vitesse: 1 }, musique: { couleur: "#ff7b99", taille: 1, vitesse: 1 },
    apps: { couleur: "#ffffff", taille: 1, vitesse: 1 }, sortie: { couleur: "#7be495", taille: 1, vitesse: 1 },
    minuteur: { couleur: "#b9a2ff", taille: 1, vitesse: 1 }, chaleur: { couleur: "#ff9a5c", taille: 1, vitesse: 1 },
    fenetres: { couleur: "#9edbff", taille: 1, vitesse: 1 },
    ranger: { couleur: "#9edbff", taille: 1, vitesse: 1 },
    bureaux: { couleur: "#9edbff", taille: 1, vitesse: 1 },
    onglets: { couleur: "#9edbff", taille: 1, vitesse: 1 },
    zoom: { couleur: "#9edbff", taille: 1, vitesse: 1 },
    copies: { couleur: "#ffd14d", taille: 1, vitesse: 1 },
    capture: { couleur: "#ffd14d", taille: 1, vitesse: 1 },
    raccourcis: { couleur: "#ff9a5c", taille: 1, vitesse: 1 },
    theme: { couleur: "#b9a2ff", taille: 1, vitesse: 1 },
    eveil: { couleur: "#ffd14d", taille: 1, vitesse: 1 },
    externe: { couleur: "#ffd14d", taille: 1, vitesse: 1 },
    vitesse: { couleur: "#ff7b99", taille: 1, vitesse: 1 },
    infos: { couleur: "#7be495", taille: 1, vitesse: 1 },
    pomodoro: { couleur: "#ff7b99", taille: 1, vitesse: 1 },
    ambiance: { couleur: "#b9a2ff", taille: 1, vitesse: 1 },
    bruit: { couleur: "#7be495", taille: 1, vitesse: 1 }
  },
  actif: true, vibration: true, force: 2, pourcentage: false, apparence: "goutte", zone: 1,
  apps: { mode: "dock", liste: [] }, exclues: [], profils: [],
  pomodoro: { travail: 25, repos: 5 }, ville: null, raccourci: null,
  ambiance: "travail",
  ambiances: {
    film: { bords: { gauche: ["ecran", "ecran"], droite: ["son", "son"], bas: ["chaleur", "eveil"], haut: ["sortie", "musique"] }, apparence: "fine", pourcentage: false, vibration: true, force: 1, zone: 1 },
    jeu: { bords: { gauche: ["ecran", "ecran"], droite: ["son", "son"], bas: ["rien", "rien"], haut: ["rien", "rien"] }, apparence: "verre", pourcentage: false, vibration: false, force: 2, zone: .7 }
  }
};
const AMBIANCES = [["travail", "Travail"], ["film", "Film"], ["jeu", "Jeu"]], CLES_AMBIANCE = ["bords", "apparence", "pourcentage", "vibration", "force", "zone"];
const NOMS = { rien: "Rien", ecran: "Écran", clavier: "Clavier", son: "Son", sortie: "Sortie", musique: "Musique", apps: "Apps", minuteur: "Minuteur", chaleur: "Chaleur",
  fenetres: "Fenêtres", ranger: "Ranger", bureaux: "Bureaux", onglets: "Onglets", zoom: "Zoom", copies: "Copies", capture: "Capture", raccourcis: "Raccourcis",
  theme: "Sombre", eveil: "Éveillé", externe: "Externe", vitesse: "Vitesse", infos: "Infos", pomodoro: "Pomodoro", ambiance: "Ambiance", bruit: "Bruit" };
const AIDES = {
  rien: "Ce bord ne fait rien.",
  fenetres: "Glisse entre les fenêtres de l'app en cours, clique pour passer à l'une d'elles.",
  ranger: "Glisse pour choisir une place, clique pour y mettre la fenêtre.",
  bureaux: "Glisse pour changer de bureau.",
  onglets: "Glisse pour changer d'onglet, dans le navigateur et ailleurs.",
  zoom: "Glisse pour agrandir ou réduire la page ou le document.",
  copies: "Glisse dans tes dernières copies, clique pour coller.",
  capture: "Glisse pour choisir le type de capture, clique pour la faire. Elle est copiée et rangée dans Images > Captures.",
  raccourcis: "Glisse dans tes raccourcis de l'app Raccourcis, clique pour en lancer un.",
  theme: "Glisse entre clair et sombre, clique pour choisir.",
  eveil: "Glisse pour choisir une durée, clique : le Mac ne s'endort pas pendant ce temps.",
  externe: "Glisse pour régler la luminosité de l'écran branché. Certains écrans ne le permettent pas.",
  vitesse: "Glisse pour accélérer ou ralentir la lecture. Toutes les apps ne l'acceptent pas.",
  infos: "Glisse entre batterie, prochain rendez-vous, météo et écouteurs. Clique pour ouvrir.",
  pomodoro: "Clique pour lancer : travail et pause s'enchaînent tout seuls.",
  bruit: "Glisse entre transparence, adaptatif, normal et réduction de bruit, puis lève le doigt. Pour les AirPods et Beats compatibles, connectés et portés.",
  ambiance: "Glisse entre Travail, Film et Jeu, clique pour changer.",
  ecran: "Glisse pour régler la luminosité de l'écran.",
  clavier: "Glisse pour régler la lumière du clavier.",
  son: "Glisse pour régler le volume.",
  sortie: "Glisse pour choisir où sort le son, puis lève le doigt ou clique.",
  minuteur: "Glisse pour choisir la durée, clique pour lancer ou arrêter.",
  chaleur: "Glisse pour réchauffer l'écran, comme Night Shift. Tout en bas, c'est éteint.",
  musique: "Vite : change de morceau. Lentement : avance ou recule dedans. Clic : pause.",
  apps: "Glisse pour choisir une app, clique pour l'ouvrir."
};
const PALETTE = ["#ffd14d", "#ff9a5c", "#ff7b99", "#7be495", "#9edbff", "#b9a2ff", "#ffffff"];
const BORDS = ["gauche", "droite", "bas", "haut"];
const vertical = b => b === "gauche" || b === "droite";
const t = 'fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"';
const ICONES = {
  rien: `<path ${t} d="M6 12h12"/>`,
  ecran: `<circle cx="12" cy="12" r="4" fill="currentColor"/><path ${t} d="M12 3v2M12 19v2M3 12h2M19 12h2M5.6 5.6l1.5 1.5M16.9 16.9l1.5 1.5M18.4 5.6l-1.5 1.5M7.1 16.9l-1.5 1.5"/>`,
  clavier: `<rect ${t} x="2.5" y="6" width="19" height="12" rx="2.8"/><path ${t} d="M7 10h.01M12 10h.01M17 10h.01M8.5 14h7"/>`,
  son: `<path d="M4 9.5h3L11.5 5.500v13L7 14.500H4z" fill="currentColor"/><path ${t} d="M15 9.200a4 4 0 0 1 0 5.600M17.800 6.800a7.500 7.500 0 0 1 0 10.400"/>`,
  musique: `<path ${t} d="M9 17.500V5.500l10-2v12"/><circle cx="6.700" cy="17.500" r="2.600" fill="currentColor"/><circle cx="16.700" cy="15.500" r="2.600" fill="currentColor"/>`,
  sortie: `<path ${t} d="M4.500 15v-2.500a7.500 7.500 0 0 1 15 0V15"/><rect x="3" y="13.500" width="4.600" height="7" rx="2" fill="currentColor"/><rect x="16.400" y="13.500" width="4.600" height="7" rx="2" fill="currentColor"/>`,
  minuteur: `<circle ${t} cx="12" cy="13.500" r="7.500"/><path ${t} d="M12 9.500v4l2.500 1.500M9.500 2.800h5"/>`,
  fenetres: `<rect ${t} x="3" y="7" width="13" height="11" rx="2"/><path ${t} d="M8 7V6a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v7a2 2 0 0 1-2 2h-3"/>`,
  ranger: `<rect ${t} x="3" y="5" width="18" height="14" rx="2.500"/><path d="M5 7h7v10H5z" fill="currentColor"/>`,
  bureaux: `<rect ${t} x="7" y="6" width="10" height="12" rx="2"/><path ${t} d="M3.500 8.500v7M20.500 8.500v7"/>`,
  onglets: `<path ${t} d="M3 19V7a2 2 0 0 1 2-2h5l2 3h7a2 2 0 0 1 2 2v9zM15 5h4"/>`,
  zoom: `<circle ${t} cx="10.500" cy="10.500" r="6.500"/><path ${t} d="M15.500 15.500 20.500 20.500M10.500 8v5M8 10.500h5"/>`,
  copies: `<rect ${t} x="5" y="5" width="14" height="16" rx="2.500"/><path ${t} d="M9 5V3.500h6V5M9 11h6M9 15h4"/>`,
  capture: `<path ${t} d="M4 8V5.500A1.500 1.500 0 0 1 5.500 4H8M16 4h2.500A1.500 1.500 0 0 1 20 5.500V8M20 16v2.500a1.500 1.500 0 0 1-1.500 1.500H16M8 20H5.500A1.500 1.500 0 0 1 4 18.500V16"/><circle cx="12" cy="12" r="3" fill="currentColor"/>`,
  raccourcis: `<path d="M13 2.500 5 13.500h5.500L10 21.500l8.500-11.500H13z" fill="currentColor"/>`,
  theme: `<path d="M20 14.500A8.500 8.500 0 0 1 9.500 4a8.500 8.500 0 1 0 10.500 10.500z" fill="currentColor"/>`,
  eveil: `<path ${t} d="M5 9h11v6a4 4 0 0 1-4 4H9a4 4 0 0 1-4-4zM16 10.500h1.500a2.500 2.500 0 0 1 0 5H16M8.500 3v2.500M12.500 3v2.500"/>`,
  externe: `<rect ${t} x="3" y="4" width="18" height="12" rx="2"/><path ${t} d="M9 20h6M12 16v4"/><circle cx="12" cy="10" r="2.200" fill="currentColor"/>`,
  vitesse: `<path ${t} d="M4.500 17a8.500 8.500 0 1 1 15 0M12 14l4-4.500"/><circle cx="12" cy="14" r="1.800" fill="currentColor"/>`,
  infos: `<circle ${t} cx="12" cy="12" r="8.500"/><path ${t} d="M12 11.500V16M12 8h.01"/>`,
  pomodoro: `<circle ${t} cx="12" cy="14" r="7"/><path ${t} d="M12 7c0-2 1-3.500 3-4M12 7c-1-1.500-2.500-2-4-1.500"/>`,
  bruit: `<path ${t} d="M7.500 9a4.500 4.500 0 1 1 8.500 2c-1 1.600-2.500 2-2.500 4.500a3 3 0 0 1-5.500 1.500M10.500 9.500a1.700 1.700 0 1 1 2.500 1.500M19 5.500a7 7 0 0 1 0 7"/>`,
  ambiance: `<path d="M12 3l2.200 5.800L20 11l-5.800 2.200L12 19l-2.200-5.800L4 11l5.800-2.200z" fill="currentColor"/>`,
  chaleur: `<path ${t} d="M14.500 13.500V5.500a2.500 2.500 0 0 0-5 0v8a4.500 4.500 0 1 0 5 0z"/><circle cx="12" cy="17" r="2.200" fill="currentColor"/><path ${t} d="M12 16V9"/>`,
  apps: `<rect x="4" y="4" width="7" height="7" rx="2" fill="currentColor"/><rect x="13" y="4" width="7" height="7" rx="2" fill="currentColor"/><rect x="4" y="13" width="7" height="7" rx="2" fill="currentColor"/><rect x="13" y="13" width="7" height="7" rx="2" fill="currentColor"/>`
};
const icone = f => `<svg viewBox="0 0 24 24" aria-hidden="true">${ICONES[f]}</svg>`;
const copie = o => JSON.parse(JSON.stringify(o));

const GROUPES = [
  ["Réglages du Mac", ["ecran", "externe", "clavier", "chaleur", "theme", "eveil"]],
  ["Son et musique", ["son", "sortie", "bruit", "musique", "vitesse"]],
  ["Apps et fenêtres", ["apps", "fenetres", "ranger", "bureaux", "onglets", "zoom"]],
  ["Outils", ["copies", "capture", "raccourcis", "infos", "minuteur", "pomodoro", "ambiance", "rien"]]
];
const LISTES = new Set(["sortie", "fenetres", "ranger", "copies", "capture", "raccourcis", "theme", "ambiance", "bruit"]);
const CARTES = new Set(["bureaux", "onglets", "zoom", "vitesse", "infos"]);
const ACCES = new Set(["fenetres", "ranger", "bureaux", "onglets", "zoom", "copies"]);
const GRATUIT = new Set(["rien", "ecran", "clavier", "son", "zoom", "theme"]);
const LIGNES = [["Écran, clavier, son, zoom, mode sombre", 1], ["Musique, sortie audio et réduction de bruit", 0], ["Apps, fenêtres, bureaux et onglets", 0], ["Copies, captures et raccourcis", 0], ["Infos, minuteur, Pomodoro et veille", 0], ["Ambiances et statistiques", 0], ["Vibration", 1], ["Styles Verre et Barre fine", 0], ["Toutes les couleurs et tailles", 0], ["Réglages différents par app", 0]];
const pro = '<span class="pro">Pro</span>';
let portee = -1; /* -1 = partout, sinon indice dans r.profils */
const B = () => portee < 0 ? r.bords : r.profils[portee].bords;
let r = copie(DEFAUT), applique = null, sel = { bord: "gauche", m: 0 }, occupe = false, dejaRegle = false;

const entier = b => B()[b][0] === B()[b][1] && !separes.has(b);
const separes = new Set(); /* bords coupés en deux dont les deux moitiés valent « rien » */
const fonction = () => B()[sel.bord][sel.m];

function nomPlace(b, m) {
  const base = { gauche: "Bord gauche", droite: "Bord droit", bas: "Bord du bas", haut: "Bord du haut" }[b];
  if (entier(b)) return base;
  return base + (vertical(b) ? (m ? ", moitié haute" : ", moitié basse") : (m ? ", moitié droite" : ", moitié gauche"));
}
function court(f) { /* où se trouve cette fonction ? */
  for (const b of BORDS) if (B()[b].includes(f)) return { gauche: "à gauche", droite: "à droite", bas: "en bas", haut: "en haut" }[b];
  return "libre";
}

/* Une fonction n'est qu'à un seul endroit : la choisir ici échange les deux places. */
function choisir(f) {
  const avant = fonction();
  if (f === avant) return;
  const ici = B()[sel.bord], plein = entier(sel.bord);
  if (f !== "rien")
    for (const b of BORDS) {
      const p = B()[b], autre = p[0] === f && p[1] === f;
      for (const m of [0, 1]) if (p[m] === f) p[m] = avant;
      if (!autre && p[0] === "rien" && p[1] === "rien") separes.add(b);
    }
  if (plein) ici[0] = ici[1] = f; else ici[sel.m] = f;
  if (!plein && ici[0] === "rien" && ici[1] === "rien") separes.add(sel.bord);
  change();
}

function couper(oui) {
  const p = B()[sel.bord], f = fonction();
  separes.delete(sel.bord);
  if (oui) {
    p[1 - sel.m] = "rien";
    if (f === "rien") separes.add(sel.bord);
  } else {
    p[0] = p[1] = f;
    sel.m = 0;
  }
  change();
}

function change() { dessiner(); rejouer(); }
const pourEnvoi = () => { const c = copie(r); [...c.exclues, ...c.profils, ...c.apps.liste].forEach(a => delete a.icone); return c; };
const modifie = () => !applique || JSON.stringify(pourEnvoi()) !== applique;

/* ---------- affichage ---------- */
function curseur(e, v) { e.value = v; e.style.setProperty("--p", (100 * (e.value - e.min) / (e.max - e.min)) + "%"); }

function segments(id, choix, valeur, clic) {
  $(id).innerHTML = "";
  for (const [v, nom] of choix) {
    const e = document.createElement("button");
    e.setAttribute("role", "radio"); e.setAttribute("aria-checked", v === valeur); e.textContent = nom;
    e.onclick = () => clic(v);
    $(id).append(e);
  }
}
function imageApp(a) { if (!a.icone) return ""; const i = new Image(); i.src = a.icone; i.alt = ""; return i; }

function dessinerPortees() {
  const p = $("portees");
  p.innerHTML = "";
  const bouton = (nom, i, a) => {
    const e = document.createElement("button");
    e.setAttribute("aria-pressed", portee === i);
    e.append(a ? imageApp(a) : "", nom);
    e.onclick = () => { portee = i; separes.clear(); change(); };
    p.append(e);
  };
  bouton("Partout", -1);
  r.profils.forEach((a, i) => bouton(a.nom, i, a));
  const plus = document.createElement("button");
  plus.id = "plusprofil"; plus.innerHTML = "+ Une app à part" + pro; plus.onclick = () => mac({ action: "ajouterApp", but: "profils" });
  p.append(plus);
  if (portee >= 0) {
    const x = document.createElement("button");
    x.id = "moinsprofil"; x.className = "lien"; x.textContent = "Retirer " + r.profils[portee].nom;
    x.onclick = () => { r.profils.splice(portee, 1); portee = -1; separes.clear(); change(); };
    p.append(x);
  }
}

function dessinerMesApps() {
  const l = r.apps.liste, d = $("mesapps");
  segments("modeapps", [["dock", "Comme le Dock"], ["liste", "Ma liste"]], r.apps.mode, v => { r.apps.mode = v; dessiner(); });
  d.innerHTML = "";
  if (r.apps.mode !== "liste") return;
  l.forEach((a, i) => {
    const g = document.createElement("div"), n = document.createElement("span");
    g.className = "rang"; n.textContent = a.nom; g.append(imageApp(a), n);
    const b = (txt, nom, off, f) => { const e = document.createElement("button"); e.textContent = txt; e.setAttribute("aria-label", nom + " " + a.nom); e.disabled = off; e.onclick = () => { f(); dessiner(); }; g.append(e); };
    b("↑", "Monter", i === 0, () => l.splice(i - 1, 0, l.splice(i, 1)[0]));
    b("↓", "Descendre", i === l.length - 1, () => l.splice(i + 1, 0, l.splice(i, 1)[0]));
    b("×", "Retirer", false, () => l.splice(i, 1));
    d.append(g);
  });
  if (!l.length) { const n = document.createElement("p"); n.className = "note"; n.textContent = "Liste vide : la barre montre le Dock en attendant."; n.style.marginBottom = "8px"; d.append(n); }
  const plus = document.createElement("button");
  plus.className = "ajouter"; plus.id = "plusapps"; plus.textContent = "Ajouter des apps"; plus.onclick = () => mac({ action: "ajouterApp", but: "apps" });
  d.append(plus);
}

function dessiner() {
  if (portee >= r.profils.length) portee = -1;
  dessinerPortees();
  const pave = $("pave"), L = pave.clientWidth, H = pave.clientHeight, marge = 9, ep = Math.round(24 + 18 * r.zone), trou = 7;
  pave.querySelectorAll(".place").forEach(e => { e.dataset.vu = ""; });
  const coin = marge + ep + trou;
  for (const b of BORDS) {
    const un = entier(b), long = (vertical(b) ? H : L) - 2 * coin;
    for (const m of un ? [0] : [0, 1]) {
      const id = "p-" + b + m, f = B()[b][m];
      let e = document.getElementById(id);
      if (!e) {
        e = document.createElement("button");
        e.id = id; e.className = "place";
        e.onclick = () => { sel = { bord: b, m }; change(); };
        pave.appendChild(e);
      }
      e.dataset.vu = "1"; e.dataset.f = f;
      e.style.setProperty("--c", f === "rien" ? "transparent" : r.fonctions[f].couleur);
      const l = un ? long : (long - trou) / 2, d = coin + (un ? 0 : (vertical(b) ? 1 - m : m) * (l + trou));
      const s = e.style;
      if (vertical(b)) { s.top = d + "px"; s.height = l + "px"; s.width = ep + "px"; s.left = (b === "gauche" ? marge : L - marge - ep) + "px"; }
      else { s.left = d + "px"; s.width = l + "px"; s.height = ep + "px"; s.top = (b === "haut" ? marge : H - marge - ep) + "px"; }
      e.innerHTML = icone(f) + (vertical(b) ? "" : `<span>${NOMS[f]}</span>`);
      e.setAttribute("aria-label", nomPlace(b, m) + " : " + NOMS[f]);
      e.setAttribute("aria-pressed", sel.bord === b && (un || sel.m === m));
    }
  }
  pave.querySelectorAll('.place[data-vu=""]').forEach(e => e.remove());
  $("ecran").style.inset = (coin + 16) + "px " + (coin + 20) + "px";

  const f = fonction();
  $("titre").textContent = nomPlace(sel.bord, sel.m);
  $("aide").textContent = AIDES[f];
  $("choix").innerHTML = "";
  for (const [groupe, membres] of GROUPES) {
  const g = document.createElement("h3"); g.textContent = groupe; $("choix").appendChild(g);
  for (const k of membres) {
    const e = document.createElement("button");
    e.setAttribute("role", "radio"); e.setAttribute("aria-checked", k === f);
    if (k !== "rien") e.style.setProperty("--c", r.fonctions[k].couleur);
    e.innerHTML = icone(k) + `<span>${NOMS[k]}</span>` + (k === "rien" ? "" : `<small>${k === f ? "ici" : court(k)}</small>`) + (!GRATUIT.has(k) ? pro : "");
    e.onclick = () => { choisir(k); $("choix").querySelector('[aria-checked="true"]').focus({ focusVisible: false }); };
    $("choix").appendChild(e);
  }
  }
  $("deux").checked = !entier(sel.bord);
  $("style").hidden = f === "rien";
  $("style").style.display = f === "rien" ? "none" : "";
  if (f !== "rien") {
    const s = r.fonctions[f];
    $("couleurs").innerHTML = "";
    for (const c of PALETTE) {
      const e = document.createElement("button");
      e.style.setProperty("--c", c); e.setAttribute("role", "radio"); e.setAttribute("aria-checked", s.couleur === c);
      e.setAttribute("aria-label", { "#ffd14d": "Jaune", "#ff9a5c": "Orange", "#ff7b99": "Rose", "#7be495": "Vert", "#9edbff": "Bleu", "#b9a2ff": "Violet", "#ffffff": "Blanc" }[c]);
      e.onclick = () => { s.couleur = c; change(); };
      $("couleurs").appendChild(e);
    }
    const autre = document.createElement("label"), perso = document.createElement("input");
    perso.type = "color"; perso.value = s.couleur; perso.setAttribute("aria-label", "Autre couleur"); autre.title = "Autre couleur";
    if (!PALETTE.includes(s.couleur)) { autre.setAttribute("aria-checked", "true"); autre.style.background = s.couleur; }
    perso.oninput = () => { s.couleur = perso.value; autre.style.background = perso.value; pied(); rejouer(true); };
    perso.onchange = change;
    autre.appendChild(perso);
    $("couleurs").appendChild(autre);
    curseur($("taille"), s.taille); curseur($("vitesse"), s.vitesse);
  }
  curseur($("zone"), r.zone);
  $("vibration").checked = r.vibration;
  $("force").style.display = r.vibration ? "" : "none";
  $("pourcentage").checked = r.pourcentage;
  $("actif").checked = r.actif;
  segments("force", [[1, "Légère"], [2, "Moyenne"], [3, "Forte"]], r.force, v => { r.force = v; dessiner(); mac({ action: "vibrer", force: v }); });
  segments("apparence", [["goutte", "Goutte"], ["verre", "Verre"], ["fine", "Barre fine"]], r.apparence, v => { r.apparence = v; change(); });
  $("listeapps").style.display = f === "apps" ? "" : "none";
  if (f === "apps") dessinerMesApps();
  $("acces").hidden = !ACCES.has(f) || acces !== false;
  $("pomodoro").style.display = f === "pomodoro" ? "" : "none";
  $("meteo").style.display = f === "infos" ? "" : "none";
  $("copiesnote").style.display = f === "copies" ? "" : "none";
  if (document.activeElement !== $("ptravail")) $("ptravail").value = r.pomodoro.travail;
  if (document.activeElement !== $("prepos")) $("prepos").value = r.pomodoro.repos;
  $("nomville").textContent = r.ville ? "Météo de " + r.ville.nom : "Météo : choisis ta ville";
  if (!ecoute) $("touche").textContent = r.raccourci ? r.raccourci.texte : "Aucun";
  segments("ambiances", AMBIANCES, r.ambiance, changerAmbiance);
  $("listesorties").style.display = f === "sortie" ? "" : "none";
  if (f === "sortie" && !sorties) { sorties = []; mac({ action: "sorties" }); }
  if (f !== "sortie" && !choixSortie) sorties = null; /* relue à la prochaine visite */

  const liste = $("liste");
  liste.innerHTML = "";
  r.exclues.forEach((a, i) => {
    const p = document.createElement("span"), n = document.createElement("span"), x = document.createElement("button");
    p.className = "puce";
    if (a.icone) { const im = new Image(); im.src = a.icone; im.alt = ""; p.append(im); }
    n.textContent = a.nom; x.textContent = "×"; x.setAttribute("aria-label", "Retirer " + a.nom);
    x.onclick = () => { r.exclues.splice(i, 1); dessiner(); };
    p.append(n, x); liste.append(p);
  });
  const plus = document.createElement("button");
  plus.id = "ajouter"; plus.className = "ajouter"; plus.textContent = r.exclues.length ? "Ajouter" : "Ajouter une app"; plus.onclick = () => mac({ action: "ajouterApp", but: "exclues" });
  liste.append(plus);
  pied();
}

let message = "";
function pied() {
  const m = modifie(), e = $("etat");
  $("appliquer").disabled = occupe || !m;
  $("annuler").disabled = occupe || !m || !dejaRegle;
  $("appliquer").textContent = occupe ? "En cours…" : "Appliquer";
  e.classList.toggle("erreur", !!message);
  e.textContent = message || annonce || (occupe ? "" : m ? "Modifications pas encore appliquées" : r.actif ? "Appliqué sur ton Mac" : "Gestes coupés");
}

/* ---------- aperçu animé ---------- */
let anim = 0, debut = 0;
function rejouer(direct) {
  cancelAnimationFrame(anim);
  if (matchMedia("(prefers-reduced-motion: reduce)").matches) { image(1, .7); return; }
  debut = direct ? performance.now() - 900 : performance.now();
  const pas = h => {
    const s = (h - debut) / 1000;
    const sortie = s < 0 ? 0 : 1 - Math.exp(-7 * s) * Math.cos(11 * s);
    const k = Math.min(1, Math.max(0, (s - .3) / .9));
    image(sortie, .3 + .45 * k * k * (3 - 2 * k));
    if (s < 1.6) anim = requestAnimationFrame(pas);
  };
  anim = requestAnimationFrame(pas);
}

function image(sortie, niveau) {
  const svg = $("apercu"), L = svg.clientWidth, H = svg.clientHeight, f = fonction(), b = sel.bord, vert = vertical(b);
  svg.setAttribute("viewBox", `0 0 ${L} ${H}`);
  if (f === "rien" || sortie <= 0) { svg.innerHTML = ""; return; }
  const st = r.fonctions[f], e = .5 * st.taille, c = st.couleur;
  const liste = LISTES.has(f), carte = CARTES.has(f), duree = ["minuteur", "eveil", "pomodoro"].includes(f);
  const FORMES = { apps: vert ? [150, 92] : [235, 108], musique: vert ? [110, 150] : [170, 92] };
  if (liste) FORMES[f] = vert ? [120, 92] : [150, 108];
  if (carte || duree) FORMES[f] = vert ? [80, 124] : [120, 74];
  const [plat, h] = FORMES[f] || [78, 58], jauge = !FORMES[f], flotte = r.apparence !== "goutte", fine = r.apparence === "fine" && jauge;
  const total = vert ? H : L, p = Math.min(1, sortie), pl = plat * (.7 + .3 * p), hh = flotte ? h + 12 + (sortie - 1) * (h + 34) : h * sortie, pied = pl + 68;
  let ou = total * (entier(b) ? .5 : (vert ? 1 - sel.m : sel.m) ? .75 : .25);
  const demi = (plat + 68) * e;
  ou = 2 * demi > total ? total / 2 : Math.max(demi, Math.min(total - demi, ou));
  /* u = le long du bord (vers la droite ou le bas), v = distance au bord */
  const pt = (u, v) => { u = ou + u * e; v *= e; return b === "gauche" ? [v, u] : b === "droite" ? [L - v, u] : b === "haut" ? [u, v] : [u, H - v]; };
  const P = (u, v) => pt(u, v).map(n => n.toFixed(2)).join(" ");
  const rect = (u, v, lu, lv, coin, attr) => {
    const [x1, y1] = pt(u, v), [x2, y2] = pt(u + lu, v + lv);
    return `<rect x="${Math.min(x1, x2)}" y="${Math.min(y1, y2)}" width="${Math.abs(x2 - x1)}" height="${Math.abs(y2 - y1)}" rx="${coin * e}" ${attr}/>`;
  };
  const chiffre = Math.round(niveau * 100) + " %", etiq = (u, v) => { const [x, y] = pt(u, v); return `<text x="${x}" y="${y + 4.5 * e}" font-size="${13 * e}" font-weight="600" text-anchor="middle" fill="#fff">${chiffre}</text>`; };
  if (fine) {
    const v = 11 * p, u0 = vert ? 97 - 194 * niveau : -97, un = vert ? 97 - 194 * niveau : -97 + 194 * niveau;
    svg.innerHTML = `<g opacity="${p}">` + rect(-101, v - 7, 202, 14, 7, 'fill="#0d0d0f" opacity=".72"') + rect(u0, v - 4, 194 * niveau, 8, 4, `fill="${c}"`)
      + (r.pourcentage ? rect(un - (vert ? 11 : 23), v + 12, vert ? 22 : 46, vert ? 46 : 22, 11, 'fill="#0d0d0f" opacity=".82"') + etiq(un, v + (vert ? 35 : 23)) : "") + "</g>";
    return;
  }
  const noir = `fill="#0d0d0f" fill-opacity="${r.apparence === "verre" ? .62 : 1}"`;
  let s = flotte ? rect(-plat - 14, hh - h, 2 * plat + 28, h, 26, noir + (r.apparence === "verre" ? ' stroke="#fff" stroke-opacity=".35" stroke-width=".7"' : ""))
    : `<path d="M${P(-pied, -30)}L${P(-pied, 0)}C${P(-pied + 34, 0)} ${P(-pl - 38, hh)} ${P(-pl, hh)}L${P(pl, hh)}C${P(pl + 38, hh)} ${P(pied - 34, 0)} ${P(pied, 0)}L${P(pied, -30)}Z" fill="#0d0d0f"/>`;
  s += `<g opacity="${Math.max(0, Math.min(1, (sortie - .45) / .45))}">`;
  const dessin = (u, v, taille, k) => { const [x, y] = pt(u, v), q = taille * e; return `<svg x="${x - q / 2}" y="${y - q / 2}" width="${q}" height="${q}" viewBox="0 0 24 24" style="position:static;color:${k}">${ICONES[f]}</svg>`; };
  if (f === "apps") {
    const n = vert ? 2 : 3, v = hh - (vert ? 46 : 54), glisse = (niveau - .75) * 130;
    s += rect(-38, v - 38, 76, 76, 19, `fill="${c}" opacity=".2"`);
    ["#5a8dee", "#f2b33d", "#e8604c", "#58b87a", "#9a7be0", "#4fb6c9", "#d977a8"].forEach((k, i) => {
      const u = (i - 3) * 64 - glisse, g = Math.abs(u) < 64 ? 60 - 18 * Math.abs(u) / 64 : 42, o = Math.max(0, Math.min(1, n + .7 - Math.abs(u) / 64));
      s += rect(u - g / 2, v - g / 2, g, g, g * .24, `fill="${k}" opacity="${o}"`);
    });
  } else if (liste) {
    const v = hh - (vert ? 46 : 54);
    s += rect(-38, v - 38, 76, 76, 19, `fill="${c}" opacity=".2"`) + rect(-30, v - 30, 60, 60, 14, 'fill="#fff" opacity=".14"') + dessin(0, v, 34, c);
    for (const u of [-68, 68]) s += rect(u - 21, v - 21, 42, 42, 10, 'fill="#fff" opacity=".14"') + `<g opacity=".7">${dessin(u, v, 26, "#fff").replace(ICONES[f], f === "sortie" ? ICONES[u < 0 ? "son" : "ecran"] : `<circle cx="12" cy="12" r="4" fill="currentColor"/>`)}</g>`;
  } else if (carte) {
    const [x, y] = pt(0, hh - (vert ? 62 : 37)), cx = vert ? x : x - 72 * e, cy = vert ? y - 32 * e : y, q = 46 * e, i = 30 * e;
    const mots = { bureaux: "Suivant", onglets: "Suivant", zoom: "Plus grand", vitesse: "1,5×", infos: "82 %" }[f], sous = { bureaux: "Changer de bureau", onglets: "Safari", zoom: "Safari", vitesse: "Podcast", infos: "Mac, encore 6 h 10" }[f];
    s += `<rect x="${cx - q / 2}" y="${cy - q / 2}" width="${q}" height="${q}" rx="${12 * e}" fill="${c}" opacity=".22"/><svg x="${cx - i / 2}" y="${cy - i / 2}" width="${i}" height="${i}" viewBox="0 0 24 24" style="position:static;color:#fff">${ICONES[f]}</svg>`;
    const tx = vert ? x : x - 38 * e, an = vert ? "middle" : "start";
    s += `<text x="${tx}" y="${vert ? y + 20 * e : y + 1 * e}" font-size="${20 * e}" font-weight="600" text-anchor="${an}" fill="#fff">${mots}</text><text x="${tx}" y="${vert ? y + 40 * e : y + 20 * e}" font-size="${13 * e}" text-anchor="${an}" fill="#fff" opacity=".65">${sous}</text>`;
  } else if (duree) {
    const [x, y] = pt(0, hh - (vert ? 62 : 37)), k = 2 * Math.PI * 19 * e, cx = vert ? x : x - 62 * e, cy = vert ? y - 32 * e : y;
    s += `<g fill="none" stroke-width="${4.5 * e}"><circle cx="${cx}" cy="${cy}" r="${19 * e}" stroke="#fff" opacity=".2"/><circle cx="${cx}" cy="${cy}" r="${19 * e}" stroke="${c}" stroke-linecap="round" stroke-dasharray="${k * niveau} ${k}" transform="rotate(-90 ${cx} ${cy})"/></g>`;
    s += `<text x="${vert ? x : x - 30 * e}" y="${vert ? y + 24 * e : y + 8 * e}" font-size="${24 * e}" font-weight="600" text-anchor="${vert ? "middle" : "start"}" fill="#fff">${f === "eveil" ? "2 h" : f === "pomodoro" ? "24:10" : Math.round(niveau * 33) + " min"}</text>`;
  } else if (f === "musique") {
    const [x, y] = pt(0, hh - (vert ? 78 : 48)), q = (a, d, l, k, coin, attr) => `<rect x="${x + a * e}" y="${y + d * e}" width="${l * e}" height="${k * e}" rx="${coin * e}" ${attr}/>`;
    const X = vert ? -35 : -140, Y = vert ? -82 : -29, tx = vert ? -58 : -66, ty = vert ? 6 : -20, tl = vert ? 116 : 150;
    s += q(X, Y, vert ? 70 : 58, vert ? 70 : 58, 13, `fill="${c}"`) + q(tx, ty, tl * .8, 10, 5, 'fill="#fff"') + q(tx, ty + 17, tl * .55, 8, 4, 'fill="#fff" opacity=".5"');
    s += q(tx, ty + 35, tl, 5, 2.5, 'fill="#fff" opacity=".22"') + q(tx, ty + 35, tl * niveau, 5, 2.5, `fill="${c}"`);
    const bx = vert ? -7 : 112, by = vert ? 56 : -9;
    s += q(bx, by, 5, 18, 2, 'fill="#fff"') + q(bx + 9, by, 5, 18, 2, 'fill="#fff"');
  } else {
    const v = hh - 29, pc = r.pourcentage, l = pc ? (vert ? 100 : flotte ? 80 : 92) : 122;
    s += vert ? rect(38 - l, v - 6, l, 12, 6, 'fill="#fff" opacity=".2"') + rect(38 - l * niveau, v - 6, l * niveau, 12, 6, `fill="${c}"`) + dessin(64, v, 30, "#fff") + (pc ? etiq(-77, v) : "")
              : rect(-38, v - 6, l, 12, 6, 'fill="#fff" opacity=".2"') + rect(-38, v - 6, l * niveau, 12, 6, `fill="${c}"`) + dessin(-64, v, 30, "#fff") + (pc ? etiq(flotte ? 66 : 77, v) : "");
  }
  svg.innerHTML = s + "</g>";
}

/* ---------- lien avec le Mac ---------- */
function mac(m) {
  if (window.webkit && webkit.messageHandlers && webkit.messageHandlers.mac) webkit.messageHandlers.mac.postMessage(m);
  else if (window.simuler) window.simuler(m);
}
function recevoirReglages(x) {
  const d = copie(DEFAUT), valides = (src, dst) => { for (const b of BORDS) if (src && Array.isArray(src[b]) && src[b].length === 2 && src[b].every(f => NOMS[f])) dst[b] = src[b]; return dst; };
  const apps = l => Array.isArray(l) ? l.filter(a => a && a.id && a.nom) : [];
  if (x && typeof x === "object") {
    valides(x.bords, d.bords);
    for (const f in d.fonctions) Object.assign(d.fonctions[f], (x.fonctions || {})[f]);
    for (const k of ["actif", "vibration", "force", "pourcentage", "apparence", "zone"]) if (typeof x[k] === typeof d[k]) d[k] = x[k];
    if (x.apps) d.apps = { mode: x.apps.mode === "liste" ? "liste" : "dock", liste: apps(x.apps.liste) };
    if (x.pomodoro) for (const k of ["travail", "repos"]) if (x.pomodoro[k] > 0) d.pomodoro[k] = x.pomodoro[k];
    if (x.ville && typeof x.ville.lat === "number" && typeof x.ville.lon === "number") d.ville = { nom: String(x.ville.nom || ""), lat: x.ville.lat, lon: x.ville.lon };
    if (x.raccourci && typeof x.raccourci.touche === "number") d.raccourci = { touche: x.raccourci.touche, mods: x.raccourci.mods, texte: String(x.raccourci.texte || "") };
    if (x.ambiances && AMBIANCES.some(a => a[0] === x.ambiance)) {
      d.ambiance = x.ambiance; d.ambiances = {};
      for (const [k] of AMBIANCES) if (k !== x.ambiance) {
        const v = x.ambiances[k] || DEFAUT.ambiances[k] || copie(DEFAUT);
        d.ambiances[k] = {}; for (const c of CLES_AMBIANCE) d.ambiances[k][c] = c === "bords" ? valides(v.bords, copie(DEFAUT.bords)) : v[c] ?? DEFAUT[c];
      }
    }
    d.exclues = apps(x.exclues);
    d.profils = apps(x.profils).map(p => ({ ...p, bords: valides(p.bords, copie(d.bords)) }));
  }
  r = d; separes.clear(); message = "";
  dejaRegle = true; /* sans fichier, le programme utilise déjà ces mêmes valeurs par défaut */
  applique = JSON.stringify(pourEnvoi());
  change();
}
function appsChoisies({ apps, but }) {
  const l = but === "apps" ? r.apps.liste : r[but];
  for (const a of apps) {
    if (l.some(e => e.id === a.id)) continue;
    l.push(but === "profils" ? { id: a.id, nom: a.nom, icone: a.icone, bords: copie(r.bords) } : a);
  }
  if (but === "profils" && apps.length) { portee = l.findIndex(e => e.id === apps[0].id); separes.clear(); change(); }
  else dessiner();
}
function resultatVibration(ok) { $("essai").textContent = ok ? "Tu devrais avoir senti la vibration." : "Aucun trackpad qui vibre n'a été trouvé."; }
let sorties = null, choixSortie = "";
function recevoirSorties({ liste, resultat }) {
  const nom = (sorties || []).find(s => s.cle === choixSortie)?.nom || "Cette sortie";
  if (resultat) $("essaisortie").textContent = {
    ok: `Le son sort maintenant par ${nom}.`,
    gardee: "macOS est revenu sur l'ancienne sortie. Change-la une fois dans Réglages Système > Son.",
    introuvable: `${nom} ne répond pas. Ouvre son boîtier ou allume-la, puis réessaie.`,
    refus: "Autorise « Bords du trackpad » dans Réglages Système > Confidentialité et sécurité > Bluetooth, puis réessaie."
  }[resultat];
  choixSortie = ""; sorties = liste; dessinerSorties();
}
function dessinerSorties() {
  $("sorties").innerHTML = "";
  for (const s of sorties || []) {
    const e = document.createElement("button"), n = document.createElement("b"), t = document.createElement("small");
    n.textContent = s.nom; e.className = s.etat === "active" ? "active" : ""; e.disabled = !!choixSortie;
    t.textContent = choixSortie === s.cle ? "En cours…" : { active: "En service", prete: "", absente: "À connecter" }[s.etat];
    e.append(n, t);
    e.onclick = () => { if (s.etat === "active") return; choixSortie = s.cle; $("essaisortie").textContent = ""; dessinerSorties(); mac({ action: "choisirSortie", cle: s.cle }); };
    $("sorties").append(e);
  }
}
/* ---------- ambiances : même règle que dans le programme en arrière-plan ---------- */
function changerAmbiance(nom) {
  if (nom === r.ambiance || occupe) return;
  const propre = !modifie(), rangee = {};
  for (const c of CLES_AMBIANCE) rangee[c] = copie(r[c]);
  const voulue = r.ambiances[nom];
  r.ambiances[r.ambiance] = rangee; delete r.ambiances[nom];
  for (const c of CLES_AMBIANCE) if (voulue && voulue[c] !== undefined) r[c] = copie(voulue[c]);
  r.ambiance = nom; portee = -1; separes.clear();
  change();
  if (propre) envoyer(pourEnvoi()); /* rien en attente : le changement s'applique tout de suite */
}

/* ---------- autorisation, météo, Pomodoro ---------- */
let acces = null;
function etatAcces(oui) { acces = oui; $("acces").hidden = !ACCES.has(fonction()) || oui; }
$("donneracces").onclick = () => mac({ action: "demande", quoi: "acces" });
addEventListener("focus", () => mac({ action: "demande", quoi: "etat" })); /* au retour des Réglages Système */
for (const [id, k, mini, maxi] of [["ptravail", "travail", 5, 90], ["prepos", "repos", 1, 45]])
  $(id).onchange = e => { r.pomodoro[k] = Math.max(mini, Math.min(maxi, Math.round(+e.target.value) || DEFAUT.pomodoro[k])); e.target.value = r.pomodoro[k]; pied(); };
$("chercher").onsubmit = e => { e.preventDefault(); const nom = $("ville").value.trim(); if (!nom) return; $("villes").textContent = "Recherche…"; mac({ action: "ville", nom }); };
function recevoirVilles(x) {
  const l = x && Array.isArray(x.results) ? x.results : [];
  $("villes").textContent = !x ? "Pas de connexion. Réessaie." : l.length ? "" : "Aucune ville trouvée.";
  for (const v of l) {
    const e = document.createElement("button");
    e.textContent = [v.name, v.admin1, v.country].filter(Boolean).join(", ");
    e.onclick = () => { r.ville = { nom: v.name, lat: Math.round(v.latitude * 100) / 100, lon: Math.round(v.longitude * 100) / 100 }; $("villes").textContent = ""; $("ville").value = ""; dessiner(); };
    $("villes").append(e);
  }
}

/* ---------- raccourci clavier ---------- */
const TOUCHES = { KeyA: 0, KeyS: 1, KeyD: 2, KeyF: 3, KeyH: 4, KeyG: 5, KeyZ: 6, KeyX: 7, KeyC: 8, KeyV: 9, KeyB: 11, KeyQ: 12, KeyW: 13, KeyE: 14, KeyR: 15, KeyY: 16, KeyT: 17,
  Digit1: 18, Digit2: 19, Digit3: 20, Digit4: 21, Digit6: 22, Digit5: 23, Digit9: 25, Digit7: 26, Digit8: 28, Digit0: 29, KeyO: 31, KeyU: 32, KeyI: 34, KeyP: 35, KeyL: 37, KeyJ: 38, KeyK: 40,
  Semicolon: 41, Comma: 43, Slash: 44, KeyN: 45, KeyM: 46, Period: 47, Space: 49, F1: 122, F2: 120, F3: 99, F4: 118, F5: 96, F6: 97, F7: 98, F8: 100, F9: 101, F10: 109, F11: 103, F12: 111 };
let ecoute = false;
function finEcoute(texte) { ecoute = false; $("touche").classList.remove("ecoute"); $("aidetouche").textContent = texte || "Clique, puis tape ta combinaison."; dessiner(); }
$("touche").onclick = () => { ecoute = true; $("touche").classList.add("ecoute"); $("touche").textContent = "Tape…"; $("aidetouche").textContent = "Échap pour annuler, Retour arrière pour l'enlever."; };
$("touche").onblur = () => { if (ecoute) finEcoute(); };
$("touche").addEventListener("keydown", e => {
  if (!ecoute) return;
  e.preventDefault(); e.stopPropagation();
  if (e.key === "Escape") return finEcoute();
  if (e.key === "Backspace" || e.key === "Delete") { r.raccourci = null; return finEcoute(); }
  if (["Shift", "Control", "Alt", "Meta"].includes(e.key)) return;
  const mods = (e.metaKey ? 256 : 0) + (e.shiftKey ? 512 : 0) + (e.altKey ? 2048 : 0) + (e.ctrlKey ? 4096 : 0);
  if (!(e.code in TOUCHES)) { $("aidetouche").textContent = "Cette touche n'est pas possible. Essaie une lettre ou un chiffre."; return; }
  if (!(mods & (256 | 2048 | 4096))) { $("aidetouche").textContent = "Ajoute au moins ⌘, ⌥ ou ⌃."; return; }
  const lettre = e.code === "Space" ? "Espace" : /^F\d/.test(e.code) ? e.code : /^[a-z0-9,;.\/]$/i.test(e.key) ? e.key.toUpperCase() : e.code.replace(/^(Key|Digit)/, "");
  r.raccourci = { touche: TOUCHES[e.code], mods, texte: (e.ctrlKey ? "⌃" : "") + (e.altKey ? "⌥" : "") + (e.shiftKey ? "⇧" : "") + (e.metaKey ? "⌘" : "") + lettre };
  finEcoute("Clique sur Appliquer pour l'utiliser.");
});

/* ---------- statistiques, export, import ---------- */
function recevoirStats(x) {
  const limite = new Date(Date.now() - 30 * 864e5), p = n => String(n).padStart(2, "0"), min = `${limite.getFullYear()}-${p(limite.getMonth() + 1)}-${p(limite.getDate())}`, t = {};
  for (const j in x || {}) if (j >= min) for (const f in x[j]) if (NOMS[f]) t[f] = (t[f] || 0) + x[j][f];
  const l = Object.entries(t).sort((a, b) => b[1] - a[1]), total = l.reduce((n, e) => n + e[1], 0);
  $("resumestats").textContent = total ? `${total.toLocaleString("fr")} ${total > 1 ? "gestes" : "geste"} ces 30 derniers jours. Compté sur ce Mac seulement.` : "Aucun geste compté pour l'instant. Reviens après en avoir fait quelques-uns.";
  $("barres").innerHTML = l.map(([f, n]) => `<span>${NOMS[f]}</span><i style="width:${100 * n / l[0][1]}%;--c:${r.fonctions[f].couleur}"></i><b>${n.toLocaleString("fr")}</b>`).join("");
  $("effacerstats").hidden = !total;
  if (!$("stats").open) { $("apropos").close(); $("stats").showModal(); }
}
$("voirstats").onclick = () => mac({ action: "demande", quoi: "stats" });
$("effacerstats").onclick = () => { mac({ action: "demande", quoi: "effacerStats" }); recevoirStats({}); };
$("exporter").onclick = () => { $("apropos").close(); mac({ action: "exporter", reglages: pourEnvoi() }); };
$("importer").onclick = () => { $("apropos").close(); mac({ action: "importer" }); };
function dire(t) { annonce = t; pied(); setTimeout(() => { annonce = ""; pied(); }, 5000); }
let annonce = "";
function importerReglages(x) { const avant = applique; recevoirReglages(x); applique = avant; dessiner(); dire("Réglages importés. Clique sur Appliquer pour les utiliser."); }
/* Changés ailleurs (raccourci clavier, geste Ambiance) : on suit, sans perdre ce qui est en attente. */
function rechargerReglages(x) {
  if (!x) return;
  if (!modifie()) { const s = sel, p = portee; recevoirReglages(x); sel = s; portee = p; change(); return; }
  const a = JSON.parse(applique); a.actif = r.actif = x.actif !== false; applique = JSON.stringify(a); dessiner();
}

let envoye = "", interrupteur = false;
function envoyer(e) { occupe = true; message = ""; envoye = JSON.stringify(e); pied(); mac({ action: "appliquer", reglages: e }); }
function resultatApplication(erreur) {
  occupe = false;
  message = erreur || "";
  if (!erreur) applique = envoye;
  else if (JSON.parse(envoye).actif !== JSON.parse(applique).actif && interrupteur) { r.actif = !r.actif; $("actif").checked = r.actif; }
  interrupteur = false;
  pied();
}
$("appliquer").onclick = () => envoyer(pourEnvoi());
/* L'interrupteur agit tout de suite, sans appliquer les autres changements en attente. */
$("actif").onchange = e => { if (occupe) { e.target.checked = r.actif; return; } r.actif = e.target.checked; interrupteur = true; envoyer({ ...JSON.parse(applique || JSON.stringify(pourEnvoi())), actif: r.actif }); };
$("pourcentage").onchange = e => { r.pourcentage = e.target.checked; change(); };
$("annuler").onclick = () => { const toutes = () => [...r.exclues, ...r.profils, ...r.apps.liste]; toutes().forEach(a => { if (a.icone) memoire[a.id] = a.icone; }); r = JSON.parse(applique); toutes().forEach(a => { a.icone = memoire[a.id] || ""; }); separes.clear(); message = ""; change(); };
$("deux").onchange = e => couper(e.target.checked);
const memoire = {}; /* icônes déjà reçues */
$("vibration").onchange = e => { r.vibration = e.target.checked; $("essai").textContent = ""; dessiner(); if (r.vibration) mac({ action: "vibrer", force: r.force }); };
$("zone").oninput = e => { r.zone = +e.target.value; dessiner(); };
$("taille").oninput = e => { r.fonctions[fonction()].taille = +e.target.value; curseur(e.target, e.target.value); pied(); rejouer(true); };
$("vitesse").oninput = e => { r.fonctions[fonction()].vitesse = +e.target.value; curseur(e.target, e.target.value); pied(); };
addEventListener("resize", () => { dessiner(); image(1, .75); });

/* ---------- démo, aide, accueil ---------- */
$("lignes").innerHTML = LIGNES.map(([n, g]) => `<tr><td>${n}</td><td>${g ? "Oui" : "Non"}</td><td>Oui</td></tr>`).join("");
$("demo").onclick = () => $("offre").showModal();
$("aidebtn").onclick = () => { surDesinstaller(false); $("apropos").showModal(); };
document.querySelectorAll("[data-fermer]").forEach(b => { b.onclick = () => b.closest("dialog").close(); });
function surDesinstaller(oui) { $("sur").hidden = !oui; $("actions").style.display = oui ? "none" : ""; }
$("enlever").onclick = () => { surDesinstaller(true); $("garder").focus(); };
$("garder").onclick = () => surDesinstaller(false);
$("oui").onclick = () => { $("oui").disabled = $("garder").disabled = true; $("oui").textContent = "Désinstallation…"; mac({ action: "desinstaller" }); };
$("relancer").onclick = () => { $("fond").textContent = "Relance…"; $("relancer").disabled = true; mac({ action: "relancer" }); };
$("revoir").onclick = () => { $("apropos").close(); ouvrirAccueil(); };
function etatFond(erreur) {
  $("relancer").disabled = false;
  $("fond").textContent = erreur || "En marche";
  if (erreur) { message = erreur; pied(); if (!$("accueil").hidden) $("phrase").textContent = erreur; }
  else if (message) { message = ""; pied(); }
}
function demarrer({ premiere, version }) { $("version").textContent = version + " (démo)"; if (premiere) ouvrirAccueil(); }

let essais = [];
const VERS = { gauche: "bord gauche", droite: "bord droit", bas: "bord du bas", haut: "bord du haut" };
function ouvrirAccueil() {
  /* Trois gestes à essayer, pris dans les emplacements réellement en service. */
  const places = JSON.parse(applique || JSON.stringify(r)).bords, liste = [];
  for (const b of ["gauche", "haut", "bas", "droite"]) for (const m of [0, 1]) {
    const f = places[b][m];
    if (f !== "rien" && !liste.some(e => e.f === f)) liste.push({ f, b, m, plein: places[b][0] === places[b][1], fait: false });
  }
  const vus = new Set();
  essais = [...liste.filter(e => !vus.has(e.b) && vus.add(e.b)), ...liste].filter((e, i, t) => t.indexOf(e) === i).slice(0, 3);
  $("accueil").hidden = false;
  dessinerAccueil();
  $("commencer").focus({ focusVisible: false });
}
function dessinerAccueil() {
  const suivant = essais.find(e => !e.fait), n = essais.filter(e => e.fait).length;
  $("phrase").textContent = !essais.length ? "Choisis d'abord une fonction pour un bord, puis clique sur Appliquer."
    : suivant ? "Pose un doigt tout au bord et glisse le long. Essaie maintenant, sur ton vrai trackpad." : "Tout marche. À toi de choisir ce que fait chaque bord.";
  $("commencer").textContent = suivant && essais.length ? (n ? "Continuer sans finir" : "Passer") : "Commencer";
  $("commencer").classList.toggle("plein", !suivant);
  $("pas").innerHTML = essais.map(e => `<li class="${e.fait ? "fait" : e === suivant ? "la" : ""}">${icone(e.f)}<span><b>${NOMS[e.f]}</b>${vertical(e.b) ? "De bas en haut" : "De gauche à droite"}, ${VERS[e.b]}${e.plein ? "" : vertical(e.b) ? (e.m ? ", moitié haute" : ", moitié basse") : (e.m ? ", moitié droite" : ", moitié gauche")}</span><i>${e.fait ? "Réussi" : ""}</i></li>`).join("");
  const e = suivant || essais[0], d = $("dessin");
  if (!e) { d.innerHTML = ""; return; }
  const v = vertical(e.b), debut = e.plein ? 14 : (v ? 1 - e.m : e.m) ? 52 : 14, long = e.plein ? 72 : 34, c = r.fonctions[e.f].couleur === "#ffffff" ? "#cfd3d8" : r.fonctions[e.f].couleur;
  const cote = v ? `${e.b === "gauche" ? "left" : "right"}:3%;width:9%;top:${debut}%;height:${long}%` : `${e.b === "haut" ? "top" : "bottom"}:4.500%;height:13%;left:${debut}%;width:${long}%`;
  const depart = v ? `${e.b === "gauche" ? "left" : "right"}:7.500%;top:${debut + long * .82}%` : `${e.b === "haut" ? "top" : "bottom"}:11%;left:${debut + long * .16}%`;
  const course = long * .66 / 100 * (v ? d.clientHeight : d.clientWidth);
  d.innerHTML = `<div class="bande" style="${cote};--c:${c}"></div>` + (suivant ? `<div class="doigt" style="${depart};--dx:${v ? 0 : course}px;--dy:${v ? -course : 0}px"></div>` : "") + `<p>${suivant ? NOMS[e.f] : "Bravo !"}</p>`;
}
function gesteFait(f) {
  for (const b of BORDS) for (const m of [0, 1]) if (B()[b][m] === f) {
    const e = $("p-" + b + m) || $("p-" + b + "0");
    if (e) { e.classList.remove("vivant"); void e.offsetWidth; e.classList.add("vivant"); }
  }
  const e = essais.find(x => x.f === f && !x.fait);
  if (!$("accueil").hidden && e) { e.fait = true; dessinerAccueil(); }
}
$("commencer").onclick = () => { $("accueil").hidden = true; mac({ action: "accueilVu" }); change(); };

dessiner(); rejouer();
mac({ action: "pret" });
mac({ action: "demande", quoi: "etat" });
</script>
</body>
</html>
FIN_INTERFACE

echo "Compilation..."
CC="${CC_TEST:-/usr/bin/clang}"
SDKS="${SDKS_TEST:-/Library/Developer/CommandLineTools/SDKs}"
JOURNAL="$TMP/journal.txt"
LIENS=(-framework AppKit -framework WebKit -framework Foundation -framework CoreGraphics
       -framework CoreFoundation -framework CoreAudio -framework IOKit -framework Carbon
       -framework ApplicationServices -lobjc
       -sectcreate __TEXT __info_plist "$TMP/fond.plist")
# Fiche d'identité du programme en arrière-plan : sans elle, macOS le coupe dès qu'il touche au
# Bluetooth ou au calendrier, et ne retient pas ses autorisations.
cat > "$TMP/fond.plist" <<'FIN_FICHE'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.bords-du-trackpad.fond</string>
  <key>CFBundleName</key><string>Bords du trackpad</string>
  <key>CFBundleDisplayName</key><string>Bords du trackpad</string>
  <key>CFBundleExecutable</key><string>gestes</string>
  <key>CFBundleIconFile</key><string>icone</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>5.0</string>
  <key>CFBundleVersion</key><string>6</string>
  <key>CFBundleDevelopmentRegion</key><string>fr</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSBluetoothAlwaysUsageDescription</key><string>Pour connecter ou déconnecter tes écouteurs quand tu changes de sortie audio.</string>
  <key>NSCalendarsUsageDescription</key><string>Pour afficher ton prochain rendez-vous.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Pour afficher ton prochain rendez-vous.</string>
</dict>
</plist>
FIN_FICHE

# Pour marcher aussi sur les Mac Intel et les macOS plus anciens (à partir de 13) ; si les outils
# installés ne savent pas faire les deux à la fois, on se contente de ce Mac.
UNIVERSEL=(-arch arm64 -arch x86_64 -mmacosx-version-min=13.0)
MINI=(-mmacosx-version-min=13.0)

# compiler [options...] : compile et lie en une fois ; les erreurs vont dans le journal
compiler() {
  echo "--- essai : ${*:-SDK par défaut}" >> "$JOURNAL"
  "$CC" -O2 -Wall "$@" "${LIENS[@]}" -o "$NEUF" "$SOURCE" >> "$JOURNAL" 2>&1 || return 1
  # Facultatif : sans elle, l'icône de l'app de musique remplace la pochette.
  "$CC" -O2 -dynamiclib "$@" -framework Foundation -lobjc -o "$TMP/pochette.dylib" "$TMP/pochette.m" >> "$JOURNAL" 2>&1
  return 0
}

# Si l'éditeur de liens d'Apple est plus ancien que le SDK installé, il refuse de le
# lire (« unknown architecture arm64e.x1-macos »). On essaie alors les autres SDK
# présents, puis une copie temporaire du SDK débarrassée de cette architecture.
construire() {
  compiler "${UNIVERSEL[@]}" && { PORTEE="Mac Apple et Intel"; return 0; }
  compiler "${MINI[@]}" && return 0
  local sdk f d
  for sdk in "$SDKS"/MacOSX[0-9]*.sdk; do
    [ -d "$sdk" ] && [ ! -L "$sdk" ] || continue
    compiler "${UNIVERSEL[@]}" -isysroot "$sdk" && { PORTEE="Mac Apple et Intel"; echo "  (avec $(basename "$sdk"))"; return 0; }
    compiler "${MINI[@]}" -isysroot "$sdk" && { echo "  (avec $(basename "$sdk"))"; return 0; }
  done
  for sdk in "$SDKS"/MacOSX[0-9]*.sdk; do
    [ -d "$sdk" ] && [ ! -L "$sdk" ] || continue
    d="$TMP/lien"
    rm -rf "${TMP:?}/lien"
    mkdir -p "$d/System/Library/Frameworks" "$d/usr/lib"
    cp "$sdk"/SDKSettings.* "$d/" 2>/dev/null
    # Seulement les descriptions de bibliothèques (.tbd) et les liens « Current ».
    (cd "$sdk" && find System/Library usr/lib \( -name '*.tbd' -o -name Current \) -print0 2>/dev/null |
      tar --null -T - -cf - 2>/dev/null) | tar -xf - -C "$d" 2>/dev/null
    chmod -R u+w "$d"
    grep -rl 'arm64e\.x[0-9]' "$d" | while IFS= read -r f; do
      sed 's/arm64e\.x[0-9]*-/arm64e-/g' "$f" > "$TMP/f" && cat "$TMP/f" > "$f"
    done
    # Compilation avec les en-têtes du vrai SDK, liaison avec la copie corrigée.
    for f in universel mini; do
      local arch=("${MINI[@]}")
      [ "$f" = universel ] && arch=("${UNIVERSEL[@]}")
      echo "--- essai : copie corrigée de $sdk ($f)" >> "$JOURNAL"
      "$CC" -O2 -Wall "${arch[@]}" -isysroot "$sdk" -c -o "$TMP/prog.o" "$SOURCE" >> "$JOURNAL" 2>&1 &&
      "$CC" "${arch[@]}" -isysroot "$d" "${LIENS[@]}" -o "$NEUF" "$TMP/prog.o" >> "$JOURNAL" 2>&1 || continue
      [ "$f" = universel ] && PORTEE="Mac Apple et Intel"
      echo "  (avec une copie corrigée de $(basename "$sdk"))"
      "$CC" -O2 "${arch[@]}" -isysroot "$sdk" -c -o "$TMP/pochette.o" "$TMP/pochette.m" >> "$JOURNAL" 2>&1 &&
        "$CC" "${arch[@]}" -dynamiclib -isysroot "$d" -framework Foundation -lobjc -o "$TMP/pochette.dylib" "$TMP/pochette.o" >> "$JOURNAL" 2>&1
      return 0
    done
  done
  return 1
}

PORTEE="$([ "$(uname -m)" = arm64 ] && echo "Mac à puce Apple" || echo "Mac Intel")"
if ! construire; then
  grep -v 'warning:' "$JOURNAL"
  echo
  echo "Versions : macOS $(sw_vers -productVersion 2>/dev/null), outils dans $(xcode-select -p)"
  ls "$SDKS"
  echo "La compilation a échoué : copie-moi tout ce qui est affiché ci-dessus."
  echo "(La version déjà installée n'a pas été touchée.)"; exit 1
fi

echo "Vérification :"
if ! "$NEUF" --verifier; then
  echo "Quelque chose manque sur ce Mac, rien n'a été activé : copie-moi les lignes ci-dessus."; exit 1
fi

# --- L'app : la fenêtre de réglages, avec dedans le petit programme qui suit le doigt
BOITE="$TMP/$NOM_APP"
mkdir -p "$BOITE/Contents/MacOS" "$BOITE/Contents/Resources"
cp "$NEUF" "$BOITE/Contents/MacOS/bords-du-trackpad"
cp "$TMP/interface.html" "$BOITE/Contents/Resources/interface.html"
GESTES="$BOITE/Contents/Resources/Gestes.app"
mkdir -p "$GESTES/Contents/MacOS" "$GESTES/Contents/Resources"
cp "$NEUF" "$GESTES/Contents/MacOS/gestes"
cp "$TMP/fond.plist" "$GESTES/Contents/Info.plist"
[ -f "$TMP/pochette.dylib" ] && cp "$TMP/pochette.dylib" "$BOITE/Contents/Resources/pochette.dylib"
"$NEUF" --icone "$TMP/icone.iconset" >/dev/null 2>&1 &&
  iconutil -c icns -o "$BOITE/Contents/Resources/icone.icns" "$TMP/icone.iconset" >/dev/null 2>&1
[ -f "$BOITE/Contents/Resources/icone.icns" ] && cp "$BOITE/Contents/Resources/icone.icns" "$GESTES/Contents/Resources/icone.icns"
cat > "$BOITE/Contents/Info.plist" <<'FIN_INFO'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.bords-du-trackpad</string>
  <key>CFBundleName</key><string>Bords du trackpad</string>
  <key>CFBundleExecutable</key><string>bords-du-trackpad</string>
  <key>CFBundleIconFile</key><string>icone</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>5.0</string>
  <key>CFBundleVersion</key><string>6</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>CFBundleDevelopmentRegion</key><string>fr</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSBluetoothAlwaysUsageDescription</key><string>Pour connecter ou déconnecter tes écouteurs quand tu changes de sortie audio.</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
</dict>
</plist>
FIN_INFO
for f in "$BOITE/Contents/Resources/pochette.dylib" "$GESTES" "$BOITE"; do # de l'intérieur vers l'extérieur
  [ -e "$f" ] && codesign --force --sign - "$f" >> "$JOURNAL" 2>&1
done
pkill -f "$APP/Contents/MacOS/bords-du-trackpad" >/dev/null 2>&1 # ferme l'ancienne fenêtre de réglages
rm -rf "${APPS:?}/$NOM_APP"
if ! cp -R "$BOITE" "$APPS/"; then
  echo "L'app n'a pas pu être copiée dans $APPS."; exit 1
fi
# Elle installe elle-même le programme en arrière-plan, comme elle le ferait sur un autre Mac.
if ! "$APP/Contents/MacOS/bords-du-trackpad" --installer; then
  echo "Le démarrage a échoué : copie-moi les lignes ci-dessus."; exit 1
fi

# --- Fichier à donner à quelqu'un d'autre
DMG="$SORTIE/Bords du trackpad.dmg"
mkdir -p "$TMP/disque"
cp -R "$BOITE" "$TMP/disque/"
ln -s /Applications "$TMP/disque/Applications"
cat > "$TMP/disque/A lire avant d'ouvrir.txt" <<FIN_LIRE
Bords du trackpad (démo : tout est débloqué)

1. Glisse l'app dans le dossier Applications.
2. Ouvre-la depuis Applications.
3. La première fois, macOS dit qu'il ne peut pas vérifier l'app, parce qu'elle
   n'a pas été enregistrée auprès d'Apple. Si tu fais confiance à la personne
   qui te l'a donnée : Réglages Système > Confidentialité et sécurité, tout en
   bas, « Ouvrir quand même ».

Pour l'enlever : ouvre l'app, clique sur Aide, puis Désinstaller.
Il faut macOS 13 ou plus récent, et un trackpad. Prévue pour : $PORTEE.
FIN_LIRE
if hdiutil create -volname "Bords du trackpad" -srcfolder "$TMP/disque" -ov -format UDZO "$DMG" >> "$JOURNAL" 2>&1; then
  PARTAGE="Pour la donner à quelqu'un : « Bords du trackpad.dmg », dans tes Téléchargements ($PORTEE)."
else
  PARTAGE="(Le fichier .dmg à partager n'a pas pu être créé, mais l'app marche sur ce Mac.)"
fi

echo
echo "C'est prêt ! L'app « Bords du trackpad » est dans $APPS."
echo "Certaines fonctions demandent une autorisation : l'app te guide quand tu les places sur un bord."
echo "Tu n'as plus besoin du Terminal : pour tout régler ou désinstaller, ouvre l'app."
echo "$PARTAGE"
open "$APP"
