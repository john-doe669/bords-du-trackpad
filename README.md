# Bords du trackpad

Glisse un doigt le long d'un bord du trackpad pour régler l'écran, le son ou la musique, changer de fenêtre, prendre une capture ou couper le bruit dans tes écouteurs. 24 fonctions à placer sur les bords de ton choix.

![Fenêtre de réglages](docs/app.png)

## Installer

Il faut macOS 13 ou plus récent et un trackpad.

**Avec le DMG**

1. Télécharge [Bords du trackpad.dmg](Bords%20du%20trackpad.dmg) et ouvre-le.
2. Glisse l'app dans Applications, puis ouvre-la depuis Applications.
3. L'app n'est pas enregistrée auprès d'Apple, donc macOS la bloque la première fois. Va dans Réglages Système > Confidentialité et sécurité, tout en bas, et clique sur « Ouvrir quand même ».

**Avec le Terminal**

L'app est alors fabriquée sur ton Mac. Les outils de ligne de commande d'Apple sont nécessaires.

```bash
bash installer-luminosite.sh
```

`bash installer-luminosite.sh test` affiche ce que le trackpad reçoit, et `bash installer-luminosite.sh desinstaller` enlève tout.

## Autorisations

| Autorisation | Pour quoi faire |
| --- | --- |
| Accessibilité | Fenêtres, Ranger, Bureaux, Onglets, Zoom, Copies. À redonner après chaque mise à jour. |
| Bluetooth | Connecter ou déconnecter des écouteurs |
| Calendrier | Prochain rendez-vous |
| Enregistrement de l'écran | Captures |

La météo vient d'Open-Meteo, qui reçoit le nom de la ville cherchée et sa position.

## État

Version 5.0. La compilation, la page de réglages et l'installateur sont testés en simulation. Le DMG n'a pas encore été essayé sur un vrai Mac.

L'app utilise des fonctions internes de macOS qui ne sont pas documentées par Apple. Une mise à jour du système peut en casser une partie.

## Code

| Dossier | Contenu |
| --- | --- |
| `src/` | Le programme (Objective-C), la page de réglages et le modèle de l'installateur |
| `assembler.py` | Réunit `src/` dans `installer-luminosite.sh` |
| `dmg/` | Fabrique le DMG sous Linux : `outils.sh` une fois, puis `fabriquer.sh` |
| `tests/` | Essais de la page de réglages (Playwright et Chrome) |

Les fichiers de `dmg/hdr/` sont des déclarations écrites pour ce projet, pas ceux d'Apple. Ils servent seulement à compiler sans Mac.
