#!/bin/bash
# Assemble et signe l'app.
set -e
cd "$(dirname "$0")"; RC=$(ls -d outils/apple-codesign*/rcodesign); D="Bords du trackpad.app"
rm -rf disque; mkdir -p "disque/$D/Contents/MacOS" "disque/$D/Contents/Resources/Gestes.app/Contents/MacOS" "disque/$D/Contents/Resources/Gestes.app/Contents/Resources"
C="disque/$D/Contents"; G="$C/Resources/Gestes.app/Contents"
cp bin/prog "$C/MacOS/bords-du-trackpad"; cp bin/prog "$G/MacOS/gestes"
cp app.plist "$C/Info.plist"; cp fond.plist "$G/Info.plist"
cp ../src/interface.html bin/pochette "$C/Resources/"; mv "$C/Resources/pochette" "$C/Resources/pochette.dylib"
cp icone.icns "$C/Resources/"; cp icone.icns "$G/Resources/"
chmod 644 "$C/Resources/interface.html" "$C/Resources/icone.icns" "$G/Resources/icone.icns" "$C/Info.plist" "$G/Info.plist"; chmod 755 "$C/MacOS/"* "$G/MacOS/"* "$C/Resources/pochette.dylib"
$RC sign "$C/Resources/pochette.dylib"
$RC sign "$C/Resources/Gestes.app"
$RC sign "disque/$D"
