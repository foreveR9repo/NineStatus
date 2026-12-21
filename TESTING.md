# Checklist iOS 17.4.1

## Avant d'installer
- [ ] Sauvegarde faite ; OpenSSH installé et connexion testée.
- [ ] Noter la commande de secours : `sudo dpkg -r com.raphetsoso.ninestatus && sbreload`
- [ ] palera1n : vérifier l'option de démarrage en safe mode avec `palera1n --help`.
- [ ] Première installation avec le kill switch posé, pour valider le chargement seul.

## Journal sur l'appareil
    tail -f /var/mobile/Library/Logs/NineStatus.log
- [ ] Ligne `fenetres (* = _UIStatusBar)` : sans `*`, le secours via la barre native ne marchera pas ; me l'envoyer.
- [ ] Au premier démarrage, lire les lignes `symbole …` : toute mention ABSENT(E)
      indique une option qui ne fonctionnera pas sur cette build.

## Logs en direct (depuis l'ordinateur)
- macOS : Console.app, sous-système `com.raphetsoso.ninestatus`.
- Linux / Windows : `idevicesyslog | grep -i -E "ninestatus|SpringBoard"`
- Attendu : « arme : attente… », « overlay cree », puis après 60 s « demarrage stable ».
- [ ] Si « arme » apparaît sans « overlay cree » (sans kill switch) : la notification
      de fin de lancement ou la scène n'est pas disponible.

## Progression (ne passer à l'étape suivante que si la précédente est stable)
- [ ] Kill switch posé : aucun changement visuel, pas de crash.
- [ ] Données factices + masquage « Aucun » : overlay visible et aligné.
- [ ] Masquage « Bandeau » : barre native couverte (accueil, apps, thème clair/sombre).
- [ ] Données réelles : heure, batterie, charge, Wi-Fi coupé/rétabli.
- [ ] Signal : log « cellulaire CoreTelephony : n/5 » ; comparer avec la barre native
      (masquage « Aucun »), puis mode avion, Wi-Fi proche et éloigné de la box, double SIM.
- [ ] Si « CoreTelephony sans reponse » apparaît, envoyer la ligne complète.
- [ ] Les touches passent à travers (tirer le Control Center et les notifications).
- [ ] Control Center, verrouillage, Reachability, enregistrement d'écran, rotation.
- [ ] Mode « Expérimental » en dernier ; désactiver et vérifier que la barre native revient.
- [ ] Désactiver dans Réglages sans respring.
- [ ] 24 h d'usage : pas de crash SpringBoard, pas de drain anormal.

## En cas de crash
- Réglages > Confidentialité et sécurité > Analyse et améliorations > Données d'analyse.
  Chercher `SpringBoard-*.ips` et `panic-full-*.ips`.
- Ou en SSH : `ls -lt /var/mobile/Library/Logs/CrashReporter/ | head`
- [ ] Dans le `.ips`, regarder le thread fautif et chercher `NineStatus.dylib`.
- Un panic-full ne vient normalement pas directement d'un tweak SpringBoard : regarder
  le `panicString` (jailbreak/noyau, ou watchdog si un processus est resté bloqué).

## Sortir d'une boucle
1. Safe Mode : ne pas quitter tout de suite ; désinstaller dans Sileo.
2. SSH : poser le kill switch ou `dpkg -r`, puis `sbreload`.
3. Redémarrer l'appareil (semi-(un)tethered : il repart sans tweaks), relancer le
   jailbreak avec l'injection de tweaks désactivée, désinstaller.
