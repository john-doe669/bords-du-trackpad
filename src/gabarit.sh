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
@@CODE@@
FIN_DU_CODE

cat > "$TMP/pochette.m" <<'FIN_POCHETTE'
@@POCHETTE@@
FIN_POCHETTE

cat > "$TMP/interface.html" <<'FIN_INTERFACE'
@@HTML@@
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
