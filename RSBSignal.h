#import <UIKit/UIKit.h>

// Toutes les lectures renvoient -1 (ou nil) si l'information est indisponible.
// Classes et sélecteurs vus dans les headers runtime d'iOS 17.0.3 ;
// comportement sur 17.4.1 À VÉRIFIER SUR APPAREIL.
@interface RSBSignal : NSObject
/// Interroge CoreTelephony hors du thread principal (au plus toutes les 2 s).
- (void)refreshCellular;
/// Barres CoreTelephony ramenées sur 5 points.
@property (nonatomic, readonly) NSInteger cellDots;
/// SBWiFiManager : 0 = non associé, 1...3.
- (NSInteger)wifiLevel;
/// Secours : données affichées par la barre native (_UIStatusBar).
+ (NSInteger)nativeCellDotsFromBars:(NSArray<UIView *> *)bars;
+ (NSInteger)nativeWifiLevelFromBars:(NSArray<UIView *> *)bars;
+ (NSString *)nativeCarrierFromBars:(NSArray<UIView *> *)bars;
@end
