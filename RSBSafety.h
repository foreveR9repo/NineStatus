#import <UIKit/UIKit.h>
#import "RSBLogger.h"

#define RSB_DOMAIN CFSTR("com.raphetsoso.ninestatus")
#define RSB_NOTIFY CFSTR("com.raphetsoso.ninestatus/reload")

/// NO => le tweak ne doit strictement rien faire dans ce processus.
BOOL RSBEnvironmentIsSafe(void);

/// Coupe-circuit anti-boucle : compte les démarrages de SpringBoard qui
/// n'ont pas survécu RSB_STABLE_SECONDS. NO => trop d'échecs (ou écriture impossible).
BOOL RSBArmBootSentinel(void);
/// Nombre de démarrages non stabilisés (avant armement).
NSInteger RSBBootFailures(void);
void RSBDisarmBootSentinel(void);

/// Kill switch par fichier, lu à chaud.
BOOL RSBKillSwitchPresent(void);

/// Lit un BOOL sur un singleton privé. Renvoie NO si la classe, le sélecteur
/// ou la signature ne correspondent pas. Aucune IVAR, aucune arithmétique d'IMP.
BOOL RSBReadPrivateBool(NSString *className, NSString *singletonSel, NSString *boolSel);
