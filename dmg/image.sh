#!/bin/bash
# Fabrique l'image disque.
set -e
cd "$(dirname "$0")"; H=outils/moz/build/hfs/hfsplus; D=outils/moz/build/dmg/dmg
rm -f "disque/A lire avant d'ouvrir.txt"; ln -sfn /Applications disque/Applications; cp fond/fond.tiff disque/.fond.tiff; chmod 644 disque/.fond.tiff
rm -f v.hfs "Bords du trackpad.dmg"; truncate -s 6M v.hfs; mkfs.hfsplus -v "Bords du trackpad" v.hfs >/dev/null
$H v.hfs addall disque / --symlinks=clone_link >/dev/null
$H v.hfs ls / | grep -q "fond.tiff" || $H v.hfs add disque/.fond.tiff /.fond.tiff
python3 fenetre.py
$H v.hfs add DS_Store /.DS_Store
# demande au Finder d'ouvrir la fenêtre dès que le disque est monté (dossier 2 = racine)
python3 - <<'P'
import struct
f=open('v.hfs','r+b'); f.seek(0,2); n=f.tell()
for o in (1024,n-1024): f.seek(o); assert f.read(2) in (b'H+',b'HX'); f.seek(o+80+8); f.write(struct.pack('>I',2))
f.close()
P
$H v.hfs ls /; fsck.hfsplus -n v.hfs 2>&1 | tail -1
$D build v.hfs "Bords du trackpad.dmg" >/dev/null 2>&1; ls -l *.dmg
