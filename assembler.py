#!/usr/bin/env python3
"""Réunit src/ dans installer-luminosite.sh."""
import os
os.chdir(os.path.dirname(os.path.abspath(__file__)))
lire = lambda n: open('src/' + n).read()
code = ''.join(lire(n) for n in ('1_base.m', '1b_texte.m', '2_dessin.m', '3_volets.m', '4_fenetre.m')).rstrip('\n')
page, pochette = lire('interface.html').rstrip('\n'), lire('pochette.m').rstrip('\n')
assert 'FIN_DU_CODE' not in code and 'FIN_INTERFACE' not in page and 'FIN_POCHETTE' not in pochette
s = lire('gabarit.sh').replace('@@CODE@@', code).replace('@@HTML@@', page).replace('@@POCHETTE@@', pochette)
open('installer-luminosite.sh', 'w').write(s)
