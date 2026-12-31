#!/bin/bash
# Lie les programmes et prépare les fiches des deux apps.
cd "$(dirname "$0")"; rm -rf sdk/F bin; mkdir -p sdk/F bin
for x in AppKit:C Foundation:C WebKit:A CoreGraphics:A CoreFoundation:A CoreAudio:A IOKit:A Carbon:A ApplicationServices:A; do n=${x%:*}; v=${x#*:}; mkdir -p sdk/F/$n.framework
printf -- "--- !tapi-tbd\ntbd-version: 4\ntargets: [ x86_64-macos, arm64-macos ]\ninstall-name: '/System/Library/Frameworks/$n.framework/Versions/$v/$n'\ncurrent-version: 1\ncompatibility-version: 1\nexports:\n  - targets: [ x86_64-macos, arm64-macos ]\n    symbols: [ ]\n...\n" > sdk/F/$n.framework/$n.tbd; done
printf -- "--- !tapi-tbd\ntbd-version: 4\ntargets: [ x86_64-macos, arm64-macos ]\ninstall-name: '/usr/lib/libobjc.A.dylib'\ncurrent-version: 228\nexports:\n  - targets: [ x86_64-macos, arm64-macos ]\n    symbols: [ ]\n...\n" > sdk/libobjc.tbd
python3 - <<'P'
import re
s=open('../src/gabarit.sh').read(); i=s.index("cat > \"$TMP/fond.plist\""); i=s.index('\n',i)+1; open('fond.plist','w').write(s[i:s.index('FIN_FICHE\n',i)])
i=s.index("<<'FIN_INFO'\n")+len("<<'FIN_INFO'\n"); open('app.plist','w').write(s[i:s.index('FIN_INFO\n',i)])
P
for t in arm64 x86_64; do
 C="/usr/lib/llvm-18/bin/ld64.lld -arch $t -platform_version macos 13.0 15.0 -Fsdk/F -Lsdk -undefined dynamic_lookup -dead_strip"
 N="-needed_framework"
 $C -o bin/prog.$t prog.$t.o $N AppKit $N WebKit $N Foundation $N CoreGraphics $N CoreFoundation $N CoreAudio $N IOKit $N Carbon $N ApplicationServices -needed-lobjc -lSystem -sectcreate __TEXT __info_plist fond.plist || exit 1
 $C -dylib -install_name @rpath/pochette.dylib -o bin/pochette.$t pochette.$t.o $N Foundation -needed-lobjc -lSystem || exit 1
done
for f in prog pochette; do llvm-lipo-18 -create bin/$f.arm64 bin/$f.x86_64 -output bin/$f 2>/dev/null || /usr/lib/llvm-18/bin/llvm-lipo -create bin/$f.arm64 bin/$f.x86_64 -output bin/$f; done
ls -l bin; file bin/prog bin/pochette
