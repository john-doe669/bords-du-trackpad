#!/bin/bash
# Fabrique « Bords du trackpad.dmg » sous Linux. Lancer outils.sh une fois avant.
set -e
cd "$(dirname "$0")"
python3 icone.py; python3 fond/r.py
bash cc.sh; bash lien.sh; bash paquet.sh; python3 verif.py "disque/Bords du trackpad.app"; bash image.sh
