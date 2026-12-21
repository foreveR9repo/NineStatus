# NineStatus 0.4.1

Par **raphetsoso**.

Barre de statut façon iOS 7–10, dessinée dans une fenêtre passive de SpringBoard.
**Aucun `%hook`, aucune IVAR.** Non testé sur appareil.

## Appareils pour 17.4.1 (état au 21/12/2026)
| Puce | Jailbreak rootless sur 17.4.1 | Tranche |
|---|---|---|
| A10 / A10X (iPad 6, iPad 7, iPad Pro 10,5" et 12,9" 2e gén.) | palera1n | arm64 |
| A12 / A13 (XR, XS, 11, SE 2, iPad équivalents) | Dopamine 3.x | arm64e |
| A14 et plus récent | aucun (plafond 17.3.1) | — |

Il n'y a donc pas de test possible sur Dynamic Island en 17.4.1 (A16+).
La disposition « oreilles » se teste sur une encoche A12/A13.

## Compiler
Pour arm64e, compiler de préférence sur macOS avec Xcode : la nouvelle ABI arm64e
n'est pas garantie avec une toolchain Linux.

    make clean package FINALPACKAGE=1
    make install THEOS_DEVICE_IP=<ip>

## Faisabilité
| Fonction | Statut |
|---|---|
| Overlay, dessin, batterie, heure, safe area | API publiques |
| Bandeau opaque qui couvre la barre native (mode 1, défaut) | API publiques ; niveau de fenêtre à ajuster |
| Force du signal cellulaire | API privée `CoreTelephonyClient`, secours `_UIStatusBar` |
| Force du Wi-Fi | API privée `SBWiFiManager`, secours `_UIStatusBar`, puis `NWPathMonitor` |
| Nom d'opérateur | Texte personnalisé, sinon celui de la barre native |
| Masquage si enregistrement d'écran | API publique (`UIScreen.isCaptured`) |
| Exclure l'overlay des captures d'écran | Non implémenté (demanderait des API privées) |
| Adaptation au fond réel des apps | Non sûr en overlay ; thème système ou manuel |
| Affichage sur l'écran verrouillé | `_isSecure` — À VÉRIFIER SUR DUMP |
| Masquage sous Control Center | `SBControlCenterController` `sharedInstanceIfExists`/`isVisible` — À VÉRIFIER SUR DUMP |
| Reachability | `SBReachabilityManager` `sharedInstance`/`reachabilityModeActive` — À VÉRIFIER SUR DUMP |
| Détection du verrouillage | `SBLockScreenManager` `sharedInstanceIfExists`/`isUILocked` — À VÉRIFIER SUR DUMP |
| Masquer la barre native (mode 2) | `_UIStatusBar` — À VÉRIFIER SUR DUMP |
| Couleur native (mode 2, thème Auto) | `_UIStatusBar foregroundColor` — À VÉRIFIER SUR DUMP |

Un symbole absent donne : option sans effet (lectures privées) ou overlay masqué
(mode 2 sans `_UIStatusBar`). Le mode 2 suppose que les barres visibles vivent dans
SpringBoard ; à confirmer, y compris dans les apps.

Limites connues : dans une app plein écran qui masque la barre iOS (vidéo), l'overlay reste affiché ;  en mode verrouillage désactivé, si `isUILocked` manque, l'overlay
n'est pas masqué ; la rotation en app (iPad) est à tester ; le mode 2 restaure
`alpha = 1.0` ; en paysage, l'overlay est masqué sur iPhone.

## Vérification des symboles
Tous les noms privés ci-dessus existent dans les headers runtime d'iOS **17.0.3**
(github.com/MTACS/iOS-17-Runtime-Headers). Les mentions « À VÉRIFIER » restent
valables pour leur **comportement sur 17.4.1**. Un iPad Wi-Fi seul n'a pas de signal
cellulaire.

## Compiler sans Mac (GitHub Actions)
1. Crée un dépôt GitHub (privé suffit) et pousse le contenu de ce dossier tel quel.
2. Onglet **Actions** > « Build NineStatus » > **Run workflow** (ou simple push).
3. À la fin, télécharge l'artefact **NineStatus-deb** (zip contenant le `.deb`).
Le workflow compile en rootless, arm64 + arm64e, avec le SDK 16.5 de Theos, et affiche
les architectures du `.dylib`. Si la compilation échoue, envoie-moi le log de l'étape rouge.

## Comment font les autres tweaks (recherche)
- Les tweaks de barre de statut (TinyBars, ColorBar15, Eliza…) agissent **dans SpringBoard**
  sur `_UIStatusBar` et ses données (`currentData` > `cellularEntry` / `wifiEntry`).
  Ce sont des hooks, donc plus fragiles que cet overlay.
- Les apps sandboxées ne peuvent plus lire ces données depuis iOS 16 : les forums Apple
  décrivent la fin de ce contournement. En tweak, on est dans SpringBoard : ça passe.
- `-[UIStatusBarManager createLocalStatusBar]` **crée** une nouvelle barre à chaque appel :
  non utilisé ici.
- Les vraies barres peuvent vivre dans des fenêtres dédiées (`SBStatusBarReusePoolWindow`
  existe dans les headers). Le journal liste les fenêtres où une `_UIStatusBar` est trouvée.

## Garde-fous
1. Filtre `.plist` + contrôle du bundle id : SpringBoard uniquement.
2. Variables Safe Mode et iOS 16/17 seulement.
3. Coupe-circuit : après 3 démarrages n'ayant pas tenu 60 s, le tweak reste inerte.
   Trois resprings manuels rapprochés le déclenchent aussi. Réarmer :
   `rm /var/mobile/Library/Preferences/com.raphetsoso.ninestatus.boot` puis respring.
   Il ne détecte pas un crash survenant après 60 s.
4. Kill switch relu toutes les 0,5 s, sans respring :
   - `sudo touch /var/jb/etc/ninestatus.disable`
   - ou `touch /var/mobile/Library/Preferences/com.raphetsoso.ninestatus.disable`
   Supprimer le fichier réactive.
5. Fenêtre sans interaction, jamais « key ».

6. Une `NSException` (mise à jour de l'overlay ou CoreTelephony) est journalisée avec sa
   pile, puis la partie fautive est coupée jusqu'au respring. Un EXC_BAD_ACCESS n'est
   pas intercepté : il doit apparaître dans le CrashReporter.

## Journal
`/var/mobile/Library/Logs/NineStatus.log` (lisible avec Filza ou SSH), rotation à
256 Ko vers `.log.1`. Contient : chargement, rapport des symboles présents, réglages,
raisons de masquage, signal cellulaire, erreurs. « Logs détaillés » ajoute chaque
redessin. Lettres : `D` détail, `I` info, `E` erreur.

## Après un dump
Vérifier les symboles « À VÉRIFIER » avec les headers de **ta** build 21E236
(class-dump du dyld shared cache ou FLEX).
