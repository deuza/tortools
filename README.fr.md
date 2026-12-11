[![License: CC0](https://img.shields.io/badge/license-CC0_1.0-lightgrey.svg?style=plastic)](https://creativecommons.org/publicdomain/zero/1.0/)
![Hack The Planet](https://img.shields.io/badge/hack-the--planet-black?style=plastic&logo=Debian&logoColor=white)
![Built With Love](https://img.shields.io/badge/built%20with-%E2%9D%A4%20by%20DeuZa-red?style=plastic)

![GitHub release](https://img.shields.io/github/v/release/deuza/tortools?label=release&style=plastic)
[![GitHub last commit](https://img.shields.io/github/last-commit/deuza/tortools?style=plastic)](https://github.com/deuza/ianalyze-web/commits/main)
![GitHub commit activity](https://img.shields.io/github/commit-activity/t/deuza/tortools?style=plastic)
![GitHub code size in bytes](https://img.shields.io/github/languages/code-size/deuza/tortools?style=plastic)

# Tor Tools

Fonctions shell pour opérateurs de relais Tor : surveiller un relais en
direct, lire son MetricsPort et sa place dans le consensus, et reconstituer
les épisodes de flood après coup. Avec, en prime, un rapport quotidien par
mail.

[English version](README.md)

## Présentation

- Un seul fichier à sourcer, `tortools.sh`, écrit en sh POSIX (vérifié avec
  dash, posh et bash). Chaque fonction s'exécute dans un sous-shell et
  laisse votre shell intact.
- Lecture seule : rien ici ne modifie la configuration ni l'état de tor. Le
  seul fichier écrit est le journal de `tortrack`, quand vous le lancez.
- Conçu pour Debian (testé sous Trixie) et son service `tor@default`.
  D'autres installations fonctionnent en ajustant quelques variables.
- `tor-report` fait de ces mêmes fonctions un rapport quotidien envoyé par
  cron.

## Prérequis

```sh
apt install curl jq vnstat
```

procps, iproute2, gzip, sed et coreutils sont fournis par une Debian
standard. Les fonctions sont prévues pour root : elles lisent le
DataDirectory de tor et le `/proc/<pid>` du processus tor.

Le relais doit exposer un MetricsPort en local et écrire un journal de
niveau notice. Ajoutez dans `/etc/tor/torrc` :

```text
MetricsPort 127.0.0.1:9035
MetricsPortPolicy accept 127.0.0.1
Log notice file /var/log/tor/notices.log
```

Gardez le MetricsPort en local : le manuel de tor avertit qu'exposer
publiquement les métriques met en danger les utilisateurs de Tor. Vérifiez
la configuration, puis rechargez :

```sh
tor --defaults-torrc /usr/share/tor/tor-service-defaults-torrc -f /etc/tor/torrc --verify-config
systemctl reload tor@default
```

`--verify-config` répertorie les fichiers qu'il a lus et, lorsque tout est
en ordre, se termine par cette ligne :

```text
Configuration was valid
```

## Installation

```sh
git clone https://github.com/deuza/tortools.git
cd tortools
install -o root -g root -m 0755 -d /usr/local/lib/tortools
install -o root -g root -m 0644 tortools.sh /usr/local/lib/tortools/tortools.sh
echo '[ -r /usr/local/lib/tortools/tortools.sh ] && . /usr/local/lib/tortools/tortools.sh' >>~/.bashrc
. ~/.bashrc
torhelp
```

Sous Debian, `~/.profile` source `~/.bashrc`, et les fenêtres screen
lancent un bash non-login qui lit `~/.bashrc` : cette seule ligne couvre
les deux cas.

## Configuration

La plupart des réglages sont détectés. Pour en forcer un, définissez-le
dans `~/.bashrc`, au-dessus de la ligne qui source `tortools.sh`.

| Variable | Défaut | Rôle |
| --- | --- | --- |
| `TOR_FP` | lue dans `$TOR_DATADIR/fingerprint` | empreinte du relais |
| `TOR_NICK` | lu dans `$TOR_DATADIR/fingerprint` | surnom du relais |
| `TOR_ID64` | calculée à partir de `TOR_FP` | identité telle qu'écrite dans le consensus |
| `TOR_IFACE` | interface de la route par défaut | interface suivie par vnstat |
| `TOR_INSTANCE` | `tor@default` | unité systemd de tor |
| `TOR_DATADIR` | `/var/lib/tor` | DataDirectory de tor |
| `TOR_CACHE` | `$TOR_DATADIR` | CacheDirectory de tor |
| `TOR_METRICS_URL` | `http://127.0.0.1:9035/metrics` | URL du MetricsPort |
| `TOR_LOG` | `/var/log/tor/notices.log` | journal notice de tor |
| `TOR_ORPORT` | `9001` | ORPort, pour `torconn` |
| `TOR_TRACK_LOG` | `/var/log/tortrack.log` | fichier écrit par `tortrack` |
| `TOR_ALERT` | vide | commande d'alerte de `tortrack` |
| `TOR_PID` | fourni par systemd | PID de tor, hors systemd |

`torhelp` affiche les valeurs en vigueur.

## Commandes

Des exemples de résultats figurent dans la section [Exemples](#exemples) ;
la dernière colonne contient des liens vers chacun d'entre eux. Un tiret
signifie qu'il n'y a pas encore d'exemple.

| Commande | Ce qu'elle montre | Exemple |
| --- | --- | --- |
| `torwatch` | lignes importantes du journal au fil de l'eau : avertissements, overload, onionskins rejetées, heartbeats | - |
| `tortrack [S]` | un relevé horodaté toutes les S secondes (300) : créations de circuits traitées et rejetées par seconde, flux BEGIN_DIR par seconde, et flags du relais à chaque nouveau consensus ; ajouté à `TOR_TRACK_LOG` | [exemples de lignes](#pendant-et-après-un-incident) |
| `torsummary` | bilan local : `torstat`, `tormetrics`, `torconn`, `torbw 6` | [exemple](#bilan-local) |
| `torstat` | processus tor : âge, mémoire résidente, threads, descripteurs | [dans le bilan](#bilan-local) |
| `torthreads` | CPU par thread, boucle principale signalée | [exemple](#cpu-par-thread) |
| `tormetrics [-r]` | compteurs du MetricsPort : déclencheurs d'overload, sockets, limites de débit, BEGIN_DIR, circuits, défenses DoS (`-r` : lignes brutes) | [bilan](#bilan-local), [lignes brutes](#lignes-brutes-de-metricsport) |
| `torconn` | sockets, connexions sur l'ORPort, ports éphémères, conntrack | [dans le bilan](#bilan-local) |
| `torbw [N]` | trafic horaire sur N heures (12), asymétrie tx/rx signalée | [dans le bilan](#bilan-local) |
| `torhb` | dernier bloc heartbeat | [exemple](#heartbeat-et-dernier-démarrage) |
| `torboot` | dernier démarrage de tor : version, auto-tests de joignabilité, bootstrap | [exemple](#heartbeat-et-dernier-démarrage) |
| `torflags` | flags et poids du relais dans le consensus en cache de tor, plus les totaux du réseau, sans requête réseau | [exemple](#flags-dans-le-consensus) |
| `toronionoo` | vue Onionoo : flags, poids, probabilités de sélection, bande annoncée, overload | - |
| `torrank [F]` | rang par poids de consensus avec les voisins, parmi tous les relais ou ceux qui portent le flag F | - |
| `torhist [J]` | onionskins rejetées par heure, overloads, démarrages et arrêts, sur toutes les rotations du journal (J : un jour comme `"Dec 02"`) | [exemple](#après-lincident) |
| `torflood [G]` | épisodes de flood : début, fin, durée, rejets, pic par minute (G : minutes séparant deux épisodes, 15) | [exemple](#après-lincident) |
| `torhelp` | liste des commandes et réglages en vigueur | [exemple](#aide-et-réglages-en-vigueur) |

## Exemples

Les résultats ci-dessous proviennent des fonctions elles-mêmes, exécutées
sur un relais de test : un véritable tor 0.4.9 démarré hors ligne (pour le
processus et le format MetricsPort), une page MetricsPort comportant de
véritables noms de métriques et des valeurs à titre d'exemple, des journaux
générés à partir des formats de messages de tor, ainsi qu'une base de
données vnstat 2.12 renseignée manuellement. Ces chiffres sont donnés à
titre indicatif, et le processus de test vient tout juste de démarrer, d'où
sa faible durée de fonctionnement et sa faible consommation de mémoire. Le
scénario correspond à l'incident décrit ci-dessous : un afflux de créations
de circuits le 2026-12-02, de 06:00 à 07:59 UTC.

### Bilan local

`torsummary` exécute successivement `torstat`, `tormetrics`, `torconn` et
`torbw 6` :

```text
# torsummary
=== 2026-12-02 12:05:41 UTC ===
PID 2873, up for 05:33, RSS 0.01 GiB, 5 threads
Open file descriptors: 13 / 20000
MemTotal:       15.71 GiB
MemAvailable:   15.17 GiB

Onionskins ntor + v3 : 190890328 processed, 64994453 dropped (25.400 %)
Internal OOM         : 0 bytes freed
TCP port exhaustion  : 0 times
Sockets              : 4821 open out of 19968
Rate limit           : reached 0 times on read, 12 on write
BEGIN_DIR streams    : 2311904
Opened circuits      : 41207551
DoS                  : 14803 circuits rejected, 3 killed (queue full), 218 INTRODUCE2 rejected

Total: 30
TCP:   21 (estab 9, closed 6, orphaned 0, timewait 6)
Established on ORPort 9001: 0
Other established TCP (mostly outgoing from tor): 9
Ephemeral port range: 32768 60999
conntrack: 0 / 262144

2026-12-02 06:00 UTC  rx    10.80 GiB  tx    44.90 GiB  tx/rx  4.16  <- asymmetry
2026-12-02 07:00 UTC  rx    10.20 GiB  tx    41.30 GiB  tx/rx  4.05  <- asymmetry
2026-12-02 08:00 UTC  rx    12.89 GiB  tx    12.36 GiB  tx/rx  0.96
2026-12-02 09:00 UTC  rx    12.58 GiB  tx    12.04 GiB  tx/rx  0.96
2026-12-02 10:00 UTC  rx    12.85 GiB  tx    11.94 GiB  tx/rx  0.93
2026-12-02 11:00 UTC  rx    11.01 GiB  tx    12.64 GiB  tx/rx  1.15
```

À lire en premier :

- Les trois premières lignes de la partie provenant de `tormetrics`
  correspondent aux trois déclencheurs de surcharge : ntor onionskins
  rejetées, OOM interne, épuisement des ports TCP. Ici, un quart des
  onionskins ont été rejetées depuis le démarrage de tor ; un relais en bon
  état reste à 0.
- `torbw` marque une heure comme `<- asymmetry` lorsque le rapport tx/rx
  dépasse 1,2 ou descend en dessous de 1/1,2, et uniquement si le volume
  transféré au cours de cette heure a dépassé 1 GiB. Les deux heures ainsi
  marquées constituent le flood de l'incident : un flood peut faire passer
  ce rapport à 4 ou 5.

### Lignes brutes de MetricsPort

`tormetrics -r` affiche les lignes brutes (`load_`, `streams_`, `dos_` et
`circuits_`) afin de les transmettre à `grep` :

```text
# tormetrics -r | grep dropped
tor_relay_load_onionskins_total{type="tap",action="dropped"} 0
tor_relay_load_onionskins_total{type="fast",action="dropped"} 0
tor_relay_load_onionskins_total{type="ntor",action="dropped"} 64994453
tor_relay_load_onionskins_total{type="ntor_v3",action="dropped"} 0
```

### CPU par thread

`torthreads` marque la boucle principale, le thread dont le TID correspond
au PID de tor. Hormis le chiffrement onionskin, tor s'exécute sur un seul
thread : lorsqu'un relais est saturé, c'est cette ligne qui affiche 100 %,
quelle que soit la moyenne de tous les cœurs. Le relais de test est
inactif :

```text
# torthreads
  PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
 2873 root      20   0  312388  12652  10768 S   0.0   0.1   0:00.18 tor  <- main loop
 2875 root      20   0  312388  12652  10768 S   0.0   0.1   0:00.00 tor
 2876 root      20   0  312388  12652  10768 S   0.0   0.1   0:00.00 tor
 2877 root      20   0  312388  12652  10768 S   0.0   0.1   0:00.00 tor
 2878 root      20   0  312388  12652  10768 S   0.0   0.1   0:00.00 tor
```

### Flags dans le consensus

`torflags` lit le consensus mis en cache par tor, sans aucune requête
réseau. La ligne 2 correspond au relais, la ligne 3 aux totaux du réseau :

```text
# torflags
Consensus valid after 2026-12-02 05:00 UTC
Relay     : Fast Guard HSDir Running Stable V2Dir Valid, weight 38000
Network   : 7401 relays, 5946 Stable, 2076 Guard, 5336 HSDir, 886 Exit
```

Lorsque le relais est absent d'un consensus, la ligne 2 l'indique, comme à
07:00 dans l'incident ci-dessous :

```text
# torflags
Consensus valid after 2026-12-02 07:00 UTC
Relay     : ABSENT from the consensus
Network   : 7400 relays, 5863 Stable, 2069 Guard, 5385 HSDir, 861 Exit
```

### Heartbeat et dernier démarrage

`torhb` affiche le dernier bloc de heartbeat (toutes les 6 heures) : trafic,
handshakes, clients uniques, défenses contre les attaques par déni de
service (DoS).

```text
# torhb
Dec 02 09:12:03.146 [notice] Heartbeat: Tor's uptime is 6 days 0:00 hours, with 37758 circuits open. I've sent 1771.20 GB and received 1728.00 GB. I've received 4717440 connections on IPv4 and 311040 on IPv6. I've made 2695680 connections with IPv4 and 103680 with IPv6.
Dec 02 09:12:03.259 [notice] Circuit handshake stats since last time: 2/2 TAP, 114890347/179884800 NTor, 287/911 NTor (v3).
Dec 02 09:12:03.383 [notice] Heartbeat: Since last heartbeat message, I have seen 130272 unique clients.
Dec 02 09:12:03.398 [notice] While not bootstrapping, fetched this many bytes: 3198811 (server descriptor fetch), 812403 (server descriptor upload), 1203041 (consensus network-status fetch), 48217733 (microdescriptor fetch)
Dec 02 09:12:03.719 [notice] Heartbeat: DoS mitigation since startup: 3 circuits killed with too many cells, 14803 circuits rejected, 0 marked addresses, 0 marked addresses for max queue, 0 same address concurrent connections rejected, 0 single hop clients refused, 218 INTRODUCE2 rejected.
Dec 02 09:12:03.965 [notice] Since startup we initiated 0 and received 0 v1 connections; initiated 0 and received 0 v2 connections; initiated 0 and received 0 v3 connections; initiated 2695680 and received 4717440 v4 connections; initiated 0 and received 0 v5 connections.
```

`torboot` affiche les informations relatives au dernier démarrage de tor :
version, autotests d'accessibilité (IPv4, puis IPv6) et processus de
démarrage. Les avertissements qui s'ensuivent sont également répertoriés.

```text
# torboot
Nov 26 09:12:03.787 [notice] Tor 0.4.9.11 running on Linux with Libevent 2.1.12-stable, OpenSSL 3.0.13, Zlib 1.3, Liblzma 5.4.5, Libzstd 1.5.5 and Glibc 2.39 as libc.
Nov 26 09:12:09.936 [notice] Bootstrapped 100% (done): Done
Nov 26 09:42:11.602 [notice] Self-testing indicates your ORPort 203.0.113.7:9001 is reachable from the outside. Excellent. Publishing server descriptor.
Nov 26 09:42:12.364 [notice] Self-testing indicates your ORPort [2001:db8::7]:9001 is reachable from the outside. Excellent.
```

### Après l'incident

`torhist` reconstitue la chronologie à partir de toutes les rotations du
journal, compressées ou non : les surcharges, les démarrages et les arrêts
tels qu'ils sont consignés dans le journal, ainsi que le nombre d'onionskins
rejetées, totalisé par heure. Si l'on passe une date en argument, seul ce
jour-là est pris en compte :

```text
# torhist "Dec 02"
Dec 02 06:03:12.247 [notice] General overload -> Ntor dropped (3511200) fraction 63.8041% is above threshold of 1.0000%
Dec 02 06h  dropped: 32608533
Dec 02 07h  dropped: 32385920
```

Sans argument, l'historique complet disponible :

```text
# torhist
Nov 16 14:03:40.060 [notice] Tor 0.4.9.11 running on Linux with Libevent 2.1.12-stable, OpenSSL 3.0.13, Zlib 1.3, Liblzma 5.4.5, Libzstd 1.5.5 and Glibc 2.39 as libc.
Nov 20 03h  dropped: 1203112
Nov 26 09:11:58.897 [notice] Interrupt: exiting cleanly.
Nov 26 09:11:59.288 [notice] Clean shutdown finished. Exiting.
Nov 26 09:12:03.787 [notice] Tor 0.4.9.11 running on Linux with Libevent 2.1.12-stable, OpenSSL 3.0.13, Zlib 1.3, Liblzma 5.4.5, Libzstd 1.5.5 and Glibc 2.39 as libc.
Dec 02 06:03:12.247 [notice] General overload -> Ntor dropped (3511200) fraction 63.8041% is above threshold of 1.0000%
Dec 02 06h  dropped: 32608533
Dec 02 07h  dropped: 32385920
```

`torflood` regroupe les onionskins rejetées en épisodes. La somme des deux
heures ci-dessus correspond au total du deuxième épisode (32798138 +
32196315 = 64994453) :

```text
# torflood
Nov 20 03:10 -> Nov 20 03:37     28 min       1203112 dropped  peak     98000/min
Dec 02 06:00 -> Dec 02 07:59    120 min      64994453 dropped  peak    712000/min
```

### Aide et réglages en vigueur

`torhelp` répertorie les commandes et, en bas de page, les réglages en
vigueur : ce qui a été détecté et ce que vous avez modifié. Un moyen rapide
de vérifier que le relais, le journal et l'interface sont bien les bons :

```text
# torhelp
tortools 1.0.0, https://github.com/deuza/tortools

  Live
    torwatch         important log lines, as they come (Ctrl-C)
    tortrack [S]     timestamped sample every S s (300): rates, drops,
                     consensus changes, written to TOR_TRACK_LOG
  Relay state
    torsummary       local summary: torstat, tormetrics, torconn, torbw 6
    torstat          process: age, memory, threads, descriptors
    torthreads       CPU per thread, main loop marked
    tormetrics [-r]  MetricsPort counters (-r: raw lines)
    torconn          sockets, ephemeral ports, conntrack
    torbw [N]        hourly traffic over N hours (12), tx/rx asymmetry
    torhb            last heartbeat
    torboot          last start: version, reachability, bootstrap
  Network view
    torflags         flags and weight in the cached consensus, totals
    toronionoo       Onionoo: flags, weight, probabilities, overload
    torrank [F]      rank by consensus weight (F: Guard, HSDir...)
  After the fact
    torhist [D]      drops per hour and key events (D: "Dec 02")
    torflood [G]     flood episodes: start, end, volume, peak

  Settings in use
    relay            fakerelay 86AE961CD388F9692C65113FD72316FF2331B76E
    TOR_INSTANCE     tor@default
    TOR_LOG          /var/log/tor/notices.log
    TOR_METRICS_URL  http://127.0.0.1:9035/metrics
    TOR_CACHE        /var/lib/tor
    TOR_IFACE        eth0
    TOR_ORPORT       9001
    TOR_TRACK_LOG    /var/log/tortrack.log
    TOR_ALERT        (none)
```

## Pendant et après un incident

Une session screen à deux fenêtres couvre le direct :

```sh
screen -S tor
torwatch          # fenêtre 0
# Ctrl-a c
tortrack          # fenêtre 1
```

Pour ouvrir les deux fenêtres simultanément, ajoutez ceci dans
`~/.screenrc-tor` (supprimez la première ligne si vous ne disposez pas d'un
fichier `~/.screenrc`) :

```text
source ~/.screenrc
screen -t torwatch bash -ic torwatch
screen -t tortrack bash -ic tortrack
select 0
```

Lancez-le ensuite :

```sh
screen -S tor -c ~/.screenrc-tor
```

Ces fonctions n'existent que dans un bash interactif qui lit `~/.bashrc` :
c'est pourquoi les fenêtres de la session exécutent `bash -ic` et non pas
directement `torwatch`, ce qui se contenterait d'afficher
`command not found`. L'option `-c` remplace `~/.screenrc` pour cette session
uniquement, d'où la ligne `source`. Détachez la session à l'aide de Ctrl-a
d, puis rattachez-la avec `screen -r tor`.

La même chose avec tmux, en une seule commande :

```sh
tmux new-session -d -s tor -n torwatch 'bash -ic torwatch' \; new-window -n tortrack 'bash -ic tortrack' \; attach -t tor
```

Détachez la session à l'aide de Ctrl-b d, rattachez-la avec
`tmux attach -t tor`, passez d'une fenêtre à l'autre à l'aide de Ctrl-b n et
Ctrl-b p.

`tortrack` écrit une ligne par relevé, pour pouvoir dater un incident après
coup (chiffres d'illustration) :

```text
2026-12-02 06:05:00 UTC  processed 412.6/s  dropped 10625.0/s  BEGIN_DIR 0.9/s  <- DROPS
2026-12-02 07:05:00 UTC  processed 398.1/s  dropped 7429.0/s  BEGIN_DIR 0.8/s  <- DROPS
2026-12-02 07:05:00 UTC  consensus 2026-12-02 07:00: ABSENT from the consensus
```

Ensuite, `torflood` reconstitue les épisodes à partir des journaux, et
`torhist` donne le détail par heure (chiffres d'illustration) :

```text
Dec 02 06:00 -> Dec 02 07:59    120 min      64994453 dropped  peak    712000/min
```

## Alertes

`tortrack` peut appeler une commande au début et à la fin des rejets, et
quand le relais sort du consensus ou y revient. La commande reçoit le
message en dernier argument ; `TOR_ALERT` est découpée en mots, elle peut
donc porter des options. Deux exemples :

```sh
TOR_ALERT='logger -t tortrack -p daemon.warning'
TOR_ALERT='/usr/local/sbin/ntfy-send.sh -t tortools --'
```

Le second utilise `ntfy-send.sh` de
[needrestart-ntfy](https://github.com/deuza/needrestart-ntfy).

## Rapport quotidien

```sh
install -o root -g root -m 0755 tor-report /usr/local/sbin/tor-report
install -o root -g root -m 0644 tor-report.cron /etc/cron.d/tor-report
```

Renseignez d'abord `MAILTO` dans `/etc/cron.d/tor-report` ; l'envoi des
mails demande un MTA fonctionnel. Le rapport part tous les jours à 07:05,
heure du serveur. Pour l'essayer dans un environnement aussi pauvre que
celui de cron :

```sh
env -i HOME=/root LOGNAME=root SHELL=/bin/sh /usr/local/sbin/tor-report
```

## Remarques

- `torflags` et `tortrack` lisent le consensus mis en cache par tor
  lui-même. Il peut arriver quelques minutes après sa publication par les
  autorités d'annuaire, et un relais saturé par un flood peut le récupérer
  en retard : son heure de validité est toujours affichée.
- tor n'écrit son message "too slow" qu'une fois par minute au plus, avec
  le nombre de messages regroupés : `torhist` et `torflood` sont précis à
  la minute près environ.
- `torhist` et `torflood` trient par nom de mois et ignorent l'année : des
  journaux à cheval sur décembre et janvier sortent dans le désordre.
- Les compteurs du MetricsPort repartent de zéro avec tor : `tortrack` le
  détecte et prend une nouvelle référence.
- `torhb` et `torboot` lisent un seul fichier : le premier des fichiers
  `TOR_LOG` et `TOR_LOG.1` contenant les informations qu'ils recherchent.
  `torboot` affiche les lignes qui suivent le démarrage de tor, dans ce
  fichier uniquement, et s'arrête à la 12e ligne : un flood survenant juste
  après un démarrage les remplit de lignes `[warn]`, et les avertissements
  consignés dans le journal suivant après une rotation n'apparaissent pas.
- Les messages affichés par les fonctions sont en anglais.

## Fichiers

| Fichier | Installé en |
| --- | --- |
| `tortools.sh` | `/usr/local/lib/tortools/tortools.sh` |
| `tor-report` | `/usr/local/sbin/tor-report` |
| `tor-report.cron` | `/etc/cron.d/tor-report` |

## Licence

[![CC0](https://mirrors.creativecommons.org/presskit/buttons/88x31/svg/cc-zero.svg)](https://creativecommons.org/publicdomain/zero/1.0/)

<p align="center">With ❤️ by <a href="https://github.com/deuza">DeuZa</a></p>

