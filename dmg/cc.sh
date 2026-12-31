#!/bin/bash
# Compile pour les deux processeurs.
cd "$(dirname "$0")"; cat ../src/{1_base,1b_texte,2_dessin,3_volets,4_fenetre}.m > prog.m; cp ../src/pochette.m .; Z=$PWD/outils/zig/ziglang/lib/libc
for t in arm64 x86_64; do echo "== $t"; for f in prog pochette; do clang -target $t-apple-macos13 -O2 -nostdlibinc -isystem $PWD/hdr -isystem $Z/include/any-darwin-any -Wall -Wextra -Wno-missing-field-initializers -Wno-nullability-completeness -Wno-expansion-to-defined -c -o $f.$t.o $f.m 2>&1 | grep -E "error|warning" | head -30; done; done; ls *.o
