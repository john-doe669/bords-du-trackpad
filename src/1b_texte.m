/* ======================== Texte ======================== */

typedef NSString *Chaine;

static NSDictionary *styleTexte(CGFloat taille, bool gras, CGFloat alpha, int cote) {
    NSMutableParagraphStyle *p = [[[NSMutableParagraphStyle alloc] init] autorelease];
    [p setLineBreakMode:NSLineBreakByTruncatingTail];
    [p setAlignment:cote < 0 ? NSTextAlignmentLeft : NSTextAlignmentCenter];
    return [NSDictionary dictionaryWithObjectsAndKeys:
        [NSFont systemFontOfSize:taille weight:gras ? NSFontWeightSemibold : NSFontWeightRegular], NSFontAttributeName,
        [NSColor colorWithCalibratedWhite:1 alpha:alpha], NSForegroundColorAttributeName,
        p, NSParagraphStyleAttributeName, nil];
}
static CGFloat largeurTexte(Chaine s, CGFloat taille, bool gras) {
    return ceil([s sizeWithAttributes:styleTexte(taille, gras, 1, 0)].width);
}
/* cote : -1 = à gauche, 0 = centré. Dessine dans le contexte AppKit courant. */
static void texte(CGContextRef g, Chaine s, CGRect r, CGFloat taille, bool gras, CGFloat alpha, int cote) {
    (void)g;
    [s drawInRect:r withAttributes:styleTexte(taille, gras, alpha, cote)];
}

