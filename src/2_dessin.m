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

