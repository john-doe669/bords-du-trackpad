#!/bin/bash
# Télécharge les outils utilisés par fabriquer.sh (Linux x86_64, Debian ou Ubuntu).
# À installer avant : clang, lld-18, llvm-18, hfsprogs, cmake, zlib, python3-pip, Google Chrome.
set -e
cd "$(dirname "$0")"; mkdir -p outils; cd outils
pip install --break-system-packages --target zig ziglang==0.17.1
pip install --break-system-packages --target py ds_store mac_alias
V=0.29.0; N=apple-codesign-$V-x86_64-unknown-linux-musl
curl -fL "https://github.com/indygreg/apple-platform-rs/releases/download/apple-codesign%2F$V/$N.tar.gz" | tar xz
[ -d moz ] || git clone https://github.com/mozilla/libdmg-hfsplus moz
git -C moz checkout -q fa1f1561cad074f5bd75811d3914a4d6191679e1
(cd moz && cmake . -B build && make -C build -j4)
cd ..; mkdir -p sdk
sed 's/arm64e\.x1-/arm64-/g' outils/zig/ziglang/lib/libc/darwin/libSystem.tbd > sdk/libSystem.tbd
