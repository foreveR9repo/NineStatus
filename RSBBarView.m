#import "RSBBarView.h"

@implementation RSBState
- (NSString *)fingerprint {
    return [NSString stringWithFormat:@"%@|%@|%ld|%ld|%ld|%d", self.time, self.carrier,
            (long)self.cellBars, (long)self.wifiLevel, (long)self.battery, self.charging];
}
@end

@implementation RSBBarView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.opaque = NO;
        self.userInteractionEnabled = NO;
        self.contentMode = UIViewContentModeRedraw;
        _foreground = UIColor.whiteColor;
    }
    return self;
}

- (NSDictionary *)textAttributes:(UIFontWeight)weight {
    return @{ NSFontAttributeName: [UIFont systemFontOfSize:12.0 weight:weight],
              NSForegroundColorAttributeName: self.foreground };
}

// Dessine le texte centré verticalement à partir de x ; renvoie la largeur.
- (CGFloat)drawText:(NSString *)text atX:(CGFloat)x midY:(CGFloat)midY weight:(UIFontWeight)w {
    NSDictionary *attr = [self textAttributes:w];
    CGSize s = [text sizeWithAttributes:attr];
    [text drawAtPoint:CGPointMake(x, midY - s.height / 2.0) withAttributes:attr];
    return s.width;
}

- (CGFloat)drawText:(NSString *)text atX:(CGFloat)x midY:(CGFloat)midY maxWidth:(CGFloat)max {
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSMutableDictionary *attr = [[self textAttributes:UIFontWeightRegular] mutableCopy];
    attr[NSParagraphStyleAttributeName] = style;
    CGSize s = [text sizeWithAttributes:attr];
    CGFloat width = MIN(ceil(s.width), max);
    [text drawInRect:CGRectMake(x, midY - s.height / 2.0, width, s.height) withAttributes:attr];
    return width;
}

- (CGFloat)widthOfText:(NSString *)text weight:(UIFontWeight)w {
    return [text sizeWithAttributes:[self textAttributes:w]].width;
}

// 5 points pleins / vides. Largeur totale : 5*d + 4*gap.
- (CGFloat)drawDotsAtX:(CGFloat)x midY:(CGFloat)midY diameter:(CGFloat)d {
    CGFloat gap = 1.5;
    [self.foreground set];
    for (NSInteger i = 0; i < 5; i++) {
        CGRect r = CGRectMake(x + i * (d + gap), midY - d / 2.0, d, d);
        if (i < self.state.cellBars) {
            [[UIBezierPath bezierPathWithOvalInRect:r] fill];
        } else {
            UIBezierPath *p = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(r, 0.5, 0.5)];
            p.lineWidth = 1.0;
            [p stroke];
        }
    }
    return 5 * d + 4 * gap;
}

// Éventail Wi-Fi classique : un secteur + deux arcs épais.
- (CGFloat)drawWifiAtX:(CGFloat)x midY:(CGFloat)midY {
    const CGFloat width = 15.0;
    CGPoint c = CGPointMake(x + width / 2.0, midY + 5.0);
    CGFloat a0 = M_PI * 1.25, a1 = M_PI * 1.75;

    UIColor *on = self.foreground;
    UIColor *off = [self.foreground colorWithAlphaComponent:0.3];

    [(self.state.wifiLevel >= 1 ? on : off) setFill];
    UIBezierPath *wedge = [UIBezierPath bezierPath];
    [wedge moveToPoint:c];
    [wedge addArcWithCenter:c radius:3.6 startAngle:a0 endAngle:a1 clockwise:YES];
    [wedge closePath];
    [wedge fill];

    CGFloat radii[2] = { 6.3, 9.6 };
    for (NSInteger i = 0; i < 2; i++) {
        [(self.state.wifiLevel >= i + 2 ? on : off) setStroke];
        UIBezierPath *arc = [UIBezierPath bezierPathWithArcCenter:c radius:radii[i]
                                                       startAngle:a0 endAngle:a1 clockwise:YES];
        arc.lineWidth = 2.1;
        [arc stroke];
    }
    return width;
}

// Batterie horizontale : 25 x 10.5 + téton. Renvoie la largeur totale.
- (CGFloat)drawBatteryAtX:(CGFloat)x midY:(CGFloat)midY {
    CGRect body = CGRectMake(x + 0.5, midY - 5.0, 23.0, 10.0);
    [[self.foreground colorWithAlphaComponent:0.55] setStroke];
    UIBezierPath *outline = [UIBezierPath bezierPathWithRoundedRect:body cornerRadius:2.0];
    outline.lineWidth = 1.0;
    [outline stroke];

    [[self.foreground colorWithAlphaComponent:0.55] setFill];
    [[UIBezierPath bezierPathWithRect:CGRectMake(CGRectGetMaxX(body) + 1.0, midY - 2.0, 1.5, 4.0)] fill];

    if (self.state.battery >= 0) {
        CGRect inner = CGRectInset(body, 2.0, 2.0);
        inner.size.width *= MIN(self.state.battery, 100) / 100.0;
        UIColor *fill = self.state.charging ? UIColor.systemGreenColor
                      : (self.state.battery <= 20 ? UIColor.systemRedColor : self.foreground);
        [fill setFill];
        UIRectFill(inner);
    }
    return 26.0;
}

- (void)drawRect:(CGRect)rect {
    if (!self.state) return;

    CGFloat w = CGRectGetWidth(self.bounds);
    CGFloat h = CGRectGetHeight(self.bounds);
    if (w < 200.0 || h < 16.0) return;

    UIEdgeInsets safe = self.window ? self.window.safeAreaInsets : UIEdgeInsetsZero;
    // Encoche / Dynamic Island : encart haut nettement plus grand que la barre classique.
    BOOL split = safe.top >= 40.0;
    // Coins arrondis : indicateur d'accueil présent => marge élargie.
    CGFloat margin = MAX(MAX(safe.left, safe.right), safe.bottom > 0 ? 14.0 : 6.0);

    NSString *percent = self.state.battery >= 0
        ? [NSString stringWithFormat:@"%ld%%", (long)self.state.battery] : @"--%";

    if (split) {
        // Heure dans "l'oreille" gauche, icônes dans la droite, centre laissé libre.
        CGFloat midY = safe.top / 2.0 + 2.0;
        // Aucune API publique ne donne la largeur de l'encoche : marge prudente
        // (l'encoche d'un XS/11 Pro laisse environ 83 pt de chaque côté).
        CGFloat ear = w * 0.22;
        CGFloat tw = [self widthOfText:self.state.time weight:UIFontWeightSemibold];
        [self drawText:self.state.time atX:MAX(margin, (ear - tw) / 2.0) midY:midY
                weight:UIFontWeightSemibold];

        CGFloat d = 4.5, total = (5 * d + 4 * 1.5) + 4.0 + 15.0 + 4.0 + 26.0;
        CGFloat x = w - ear + MAX(0.0, (ear - total) / 2.0);
        x += [self drawDotsAtX:x midY:midY diameter:d] + 4.0;
        x += [self drawWifiAtX:x midY:midY] + 4.0;
        [self drawBatteryAtX:x midY:midY];
        return;
    }

    // Disposition classique (iPhone SE, iPad) : comme l'image de référence.
    CGFloat midY = h / 2.0;
    CGFloat x = margin;
    CGFloat tw = [self widthOfText:self.state.time weight:UIFontWeightSemibold];
    x += [self drawDotsAtX:x midY:midY diameter:5.5] + 4.0;
    // L'opérateur ne doit jamais passer sous l'heure : largeur bornée, "…".
    CGFloat room = (w - tw) / 2.0 - 6.0 - 15.0 - 4.0 - x;
    if (self.state.carrier.length && room > 16.0) {
        x += [self drawText:self.state.carrier atX:x midY:midY maxWidth:room] + 4.0;
    }
    [self drawWifiAtX:x midY:midY];

    [self drawText:self.state.time atX:(w - tw) / 2.0 midY:midY weight:UIFontWeightSemibold];

    CGFloat bx = w - margin - 26.0;
    [self drawBatteryAtX:bx midY:midY];
    CGFloat pw = [self widthOfText:percent weight:UIFontWeightRegular];
    [self drawText:percent atX:bx - 4.0 - pw midY:midY weight:UIFontWeightRegular];
}

@end
