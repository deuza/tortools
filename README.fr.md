# tortools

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

| Commande | Ce qu'elle montre |
| --- | --- |
| `torwatch` | lignes importantes du journal au fil de l'eau : avertissements, overload, onionskins jetées, heartbeats |
| `tortrack [S]` | un relevé horodaté toutes les S secondes (300) : créations de circuits traitées et jetées par seconde, flux BEGIN_DIR par seconde, et flags du relais à chaque nouveau consensus ; ajouté à `TOR_TRACK_LOG` |
| `torsummary` | bilan local : `torstat`, `tormetrics`, `torconn`, `torbw 6` |
| `torstat` | processus tor : âge, mémoire résidente, threads, descripteurs |
| `torthreads` | CPU par thread, boucle principale signalée |
| `tormetrics [-r]` | compteurs du MetricsPort : déclencheurs d'overload, sockets, limites de débit, BEGIN_DIR, circuits, défenses DoS (`-r` : lignes brutes) |
| `torconn` | sockets, connexions sur l'ORPort, ports éphémères, conntrack |
| `torbw [N]` | trafic horaire sur N heures (12), asymétrie tx/rx signalée |
| `torhb` | dernier bloc heartbeat |
| `torboot` | dernier démarrage de tor : version, auto-tests de joignabilité, bootstrap |
| `torflags` | flags et poids du relais dans le consensus en cache de tor, plus les totaux du réseau, sans requête réseau |
| `toronionoo` | vue Onionoo : flags, poids, probabilités de sélection, bande annoncée, overload |
| `torrank [F]` | rang par poids de consensus avec les voisins, parmi tous les relais ou ceux qui portent le flag F |
| `torhist [J]` | onionskins jetées par heure, overloads, démarrages et arrêts, sur toutes les rotations du journal (J : un jour comme `"Dec 02"`) |
| `torflood [G]` | épisodes de flood : début, fin, durée, rejets, pic par minute (G : minutes séparant deux épisodes, 15) |
| `torhelp` | liste des commandes et réglages en vigueur |

## Pendant et après un incident

Une session screen à deux fenêtres couvre le direct :

```sh
screen -S tor
torwatch          # fenêtre 0
# Ctrl-a c
tortrack          # fenêtre 1
```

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
- Les messages affichés par les fonctions sont en anglais.

## Fichiers

| Fichier | Installé en |
| --- | --- |
| `tortools.sh` | `/usr/local/lib/tortools/tortools.sh` |
| `tor-report` | `/usr/local/sbin/tor-report` |
| `tor-report.cron` | `/etc/cron.d/tor-report` |

## Licence

[CC0 1.0 Universel](LICENSE) : versement au domaine public. Utilisez,
modifiez, partagez, sans condition.
