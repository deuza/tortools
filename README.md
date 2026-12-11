[![License: CC0](https://img.shields.io/badge/license-CC0_1.0-lightgrey.svg?style=plastic)](https://creativecommons.org/publicdomain/zero/1.0/)
![Hack The Planet](https://img.shields.io/badge/hack-the--planet-black?style=plastic&logo=Debian&logoColor=white)
![Built With Love](https://img.shields.io/badge/built%20with-%E2%9D%A4%20by%20DeuZa-red?style=plastic)

![GitHub release](https://img.shields.io/github/v/release/deuza/tortools?label=release&style=plastic)
[![GitHub last commit](https://img.shields.io/github/last-commit/deuza/tortools?style=plastic)](https://github.com/deuza/ianalyze-web/commits/main)
![GitHub commit activity](https://img.shields.io/github/commit-activity/t/deuza/tortools?style=plastic)
![GitHub code size in bytes](https://img.shields.io/github/languages/code-size/deuza/tortools?style=plastic)

# Tor Tools

Shell functions for Tor relay operators: watch a relay live, read its
MetricsPort and its place in the consensus, and reconstruct flood episodes
after the fact. Plus a daily report by email.

[Version française](README.fr.md)

## Overview

- One file to source, `tortools.sh`, written in POSIX sh (checked with dash,
  posh and bash). Every function runs in a subshell and leaves your shell
  untouched.
- Read-only: nothing here changes the configuration or the state of tor.
  The only file written is the log of `tortrack`, when you start it.
- Built for Debian (tested on Trixie) and its `tor@default` service. Other
  layouts work by adjusting a few variables.
- `tor-report` turns the same functions into a daily report sent by cron.

## Requirements

```sh
apt install curl jq vnstat
```

procps, iproute2, gzip, sed and coreutils come with a standard Debian.
The functions are meant to run as root: they read the tor DataDirectory and
`/proc/<pid>` of the tor process.

The relay needs a MetricsPort on localhost and a notice log file. Add to
`/etc/tor/torrc`:

```text
MetricsPort 127.0.0.1:9035
MetricsPortPolicy accept 127.0.0.1
Log notice file /var/log/tor/notices.log
```

Keep the MetricsPort on localhost: the tor manual warns that exposing
metrics publicly is dangerous to Tor users. Check the configuration, then
reload:

```sh
tor --defaults-torrc /usr/share/tor/tor-service-defaults-torrc -f /etc/tor/torrc --verify-config
systemctl reload tor@default
```

`--verify-config` lists the files it read and, when everything is fine,
ends with this line:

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

On Debian, `~/.profile` sources `~/.bashrc`, and screen windows start a
non-login bash that reads `~/.bashrc`: this single line covers both.

## Configuration

Most settings are detected. Override any of them in `~/.bashrc`, above the
line that sources `tortools.sh`.

| Variable | Default | Role |
| --- | --- | --- |
| `TOR_FP` | read from `$TOR_DATADIR/fingerprint` | relay fingerprint |
| `TOR_NICK` | read from `$TOR_DATADIR/fingerprint` | relay nickname |
| `TOR_ID64` | computed from `TOR_FP` | identity as written in the consensus |
| `TOR_IFACE` | interface of the default route | interface watched by vnstat |
| `TOR_INSTANCE` | `tor@default` | systemd unit of tor |
| `TOR_DATADIR` | `/var/lib/tor` | tor DataDirectory |
| `TOR_CACHE` | `$TOR_DATADIR` | tor CacheDirectory |
| `TOR_METRICS_URL` | `http://127.0.0.1:9035/metrics` | MetricsPort URL |
| `TOR_LOG` | `/var/log/tor/notices.log` | tor notice log |
| `TOR_ORPORT` | `9001` | ORPort, for `torconn` |
| `TOR_TRACK_LOG` | `/var/log/tortrack.log` | file written by `tortrack` |
| `TOR_ALERT` | empty | alert command for `tortrack` |
| `TOR_PID` | from systemd | PID of tor, if systemd is not used |

`torhelp` shows the values in use.

## Commands

Sample outputs are in [Examples](#examples); the last column links to each one.
A dash means there is no example yet.

| Command | What it shows | Example |
| --- | --- | --- |
| `torwatch` | important log lines as they come: warnings, overload, dropped onionskins, heartbeats | - |
| `tortrack [S]` | a timestamped sample every S seconds (300): processed and dropped circuit creations per second, BEGIN_DIR streams per second, and the relay flags at each new consensus; appended to `TOR_TRACK_LOG` | [sample lines](#during-and-after-an-incident) |
| `torsummary` | local summary: `torstat`, `tormetrics`, `torconn`, `torbw 6` | [example](#local-summary) |
| `torstat` | tor process: age, resident memory, threads, file descriptors | [in the summary](#local-summary) |
| `torthreads` | CPU per thread, with the main loop marked | [example](#cpu-per-thread) |
| `tormetrics [-r]` | MetricsPort counters: overload triggers, sockets, rate limits, BEGIN_DIR, circuits, DoS defenses (`-r`: raw lines) | [summary](#local-summary), [raw](#raw-metricsport-lines) |
| `torconn` | sockets, ORPort connections, ephemeral ports, conntrack | [in the summary](#local-summary) |
| `torbw [N]` | hourly traffic over N hours (12), flagging tx/rx asymmetry | [in the summary](#local-summary) |
| `torhb` | last heartbeat block | [example](#heartbeat-and-last-start) |
| `torboot` | last start of tor: version, reachability self-tests, bootstrap | [example](#heartbeat-and-last-start) |
| `torflags` | flags and weight of the relay in the consensus cached by tor, plus network totals, without any network request | [example](#flags-in-the-consensus) |
| `toronionoo` | Onionoo view: flags, weight, selection probabilities, advertised bandwidth, overload | - |
| `torrank [F]` | rank by consensus weight with neighbours, among all relays or those with flag F | - |
| `torhist [D]` | dropped onionskins per hour, overloads, starts and stops, over all log rotations (D: a day such as `"Dec 02"`) | [example](#after-the-incident) |
| `torflood [G]` | flood episodes: start, end, duration, drops, peak per minute (G: minutes between two episodes, 15) | [example](#after-the-incident) |
| `torhelp` | list of commands and settings in use | [example](#help-and-settings-in-use) |

## Examples

The outputs below come from the functions themselves, run on a test relay:
a real tor 0.4.9 started offline (for the process and the MetricsPort
format), a MetricsPort page with real metric names and illustrative values,
logs generated from the message formats of tor, and a vnstat 2.12 database
filled by hand. The figures are illustrative, and the test process has just
started, hence its small uptime and memory. The story is the one of the
incident below: a flood of circuit creations on 2026-12-02, from 06:00 to
07:59 UTC.

### Local summary

`torsummary` runs `torstat`, `tormetrics`, `torconn` and `torbw 6` in a row:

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

What to read first:

- The first three lines of the metrics block are the overload triggers:
  dropped ntor onionskins, internal OOM, TCP port exhaustion. Here a quarter
  of the onionskins were dropped since tor started; a healthy relay stays
  at 0.
- `torbw` flags an hour as `<- asymmetry` when tx/rx goes above 1.2 or below
  1/1.2, and only if the hour moved more than 1 GiB. The two flagged hours
  are the flood: it can push the ratio to 4 or 5.

### Raw MetricsPort lines

`tormetrics -r` prints the raw lines (`load_`, `streams_`, `dos_` and
`circuits_`), to feed `grep`:

```text
# tormetrics -r | grep dropped
tor_relay_load_onionskins_total{type="tap",action="dropped"} 0
tor_relay_load_onionskins_total{type="fast",action="dropped"} 0
tor_relay_load_onionskins_total{type="ntor",action="dropped"} 64994453
tor_relay_load_onionskins_total{type="ntor_v3",action="dropped"} 0
```

### CPU per thread

`torthreads` marks the main loop, the thread whose TID is the PID of tor.
Apart from the onionskin crypto, tor runs on a single thread: when a relay
saturates, this is the line that sits at 100 %, whatever the average of all
cores says. The test relay is idle:

```text
# torthreads
  PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND
 2873 root      20   0  312388  12652  10768 S   0.0   0.1   0:00.18 tor  <- main loop
 2875 root      20   0  312388  12652  10768 S   0.0   0.1   0:00.00 tor
 2876 root      20   0  312388  12652  10768 S   0.0   0.1   0:00.00 tor
 2877 root      20   0  312388  12652  10768 S   0.0   0.1   0:00.00 tor
 2878 root      20   0  312388  12652  10768 S   0.0   0.1   0:00.00 tor
```

### Flags in the consensus

`torflags` reads the consensus cached by tor, without any network request.
Line 2 is the relay, line 3 the totals of the network:

```text
# torflags
Consensus valid after 2026-12-02 05:00 UTC
Relay     : Fast Guard HSDir Running Stable V2Dir Valid, weight 38000
Network   : 7401 relays, 5946 Stable, 2076 Guard, 5336 HSDir, 886 Exit
```

When the relay is missing from a consensus, line 2 says so, as at 07:00 in
the incident below:

```text
# torflags
Consensus valid after 2026-12-02 07:00 UTC
Relay     : ABSENT from the consensus
Network   : 7400 relays, 5863 Stable, 2069 Guard, 5385 HSDir, 861 Exit
```

### Heartbeat and last start

`torhb` shows the last heartbeat block (every 6 hours): traffic, handshakes,
unique clients, DoS defenses.

```text
# torhb
Dec 02 09:12:03.146 [notice] Heartbeat: Tor's uptime is 6 days 0:00 hours, with 37758 circuits open. I've sent 1771.20 GB and received 1728.00 GB. I've received 4717440 connections on IPv4 and 311040 on IPv6. I've made 2695680 connections with IPv4 and 103680 with IPv6.
Dec 02 09:12:03.259 [notice] Circuit handshake stats since last time: 2/2 TAP, 114890347/179884800 NTor, 287/911 NTor (v3).
Dec 02 09:12:03.383 [notice] Heartbeat: Since last heartbeat message, I have seen 130272 unique clients.
Dec 02 09:12:03.398 [notice] While not bootstrapping, fetched this many bytes: 3198811 (server descriptor fetch), 812403 (server descriptor upload), 1203041 (consensus network-status fetch), 48217733 (microdescriptor fetch)
Dec 02 09:12:03.719 [notice] Heartbeat: DoS mitigation since startup: 3 circuits killed with too many cells, 14803 circuits rejected, 0 marked addresses, 0 marked addresses for max queue, 0 same address concurrent connections rejected, 0 single hop clients refused, 218 INTRODUCE2 rejected.
Dec 02 09:12:03.965 [notice] Since startup we initiated 0 and received 0 v1 connections; initiated 0 and received 0 v2 connections; initiated 0 and received 0 v3 connections; initiated 2695680 and received 4717440 v4 connections; initiated 0 and received 0 v5 connections.
```

`torboot` shows the last start of tor: version, reachability self-tests
(IPv4, then IPv6) and bootstrap. Warnings that follow are listed too.

```text
# torboot
Nov 26 09:12:03.787 [notice] Tor 0.4.9.11 running on Linux with Libevent 2.1.12-stable, OpenSSL 3.0.13, Zlib 1.3, Liblzma 5.4.5, Libzstd 1.5.5 and Glibc 2.39 as libc.
Nov 26 09:12:09.936 [notice] Bootstrapped 100% (done): Done
Nov 26 09:42:11.602 [notice] Self-testing indicates your ORPort 203.0.113.7:9001 is reachable from the outside. Excellent. Publishing server descriptor.
Nov 26 09:42:12.364 [notice] Self-testing indicates your ORPort [2001:db8::7]:9001 is reachable from the outside. Excellent.
```

### After the incident

`torhist` rebuilds the timeline from all the rotations of the log, compressed
or not: overloads, starts and stops as written in the log, and the dropped
onionskins summed per hour. With a day as argument, only that day:

```text
# torhist "Dec 02"
Dec 02 06:03:12.247 [notice] General overload -> Ntor dropped (3511200) fraction 63.8041% is above threshold of 1.0000%
Dec 02 06h  dropped: 32608533
Dec 02 07h  dropped: 32385920
```

Without argument, the whole available history:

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

`torflood` groups the drops in episodes. The sum of the two hours above is
the total of the second episode (32798138 + 32196315 = 64994453):

```text
# torflood
Nov 20 03:10 -> Nov 20 03:37     28 min       1203112 dropped  peak     98000/min
Dec 02 06:00 -> Dec 02 07:59    120 min      64994453 dropped  peak    712000/min
```

### Help and settings in use

`torhelp` lists the commands and, at the bottom, the settings in use: what
was detected and what you overrode. A quick way to check that the relay,
the log and the interface are the right ones:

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

## During and after an incident

A screen session with two windows covers the live side:

```sh
screen -S tor
torwatch          # window 0
# Ctrl-a c
tortrack          # window 1
```

To open both windows at once, put this in `~/.screenrc-tor` (drop the first
line if you have no `~/.screenrc`):

```text
source ~/.screenrc
screen -t torwatch bash -ic torwatch
screen -t tortrack bash -ic tortrack
select 0
```

Then start it:

```sh
screen -S tor -c ~/.screenrc-tor
```

The functions only exist in an interactive bash that reads `~/.bashrc`: this
is why the windows run `bash -ic` and not `torwatch` directly, which would
answer `command not found`. `-c` replaces `~/.screenrc` for this session
only, hence the `source` line. Detach with Ctrl-a d, come back with
`screen -r tor`.

The same thing with tmux, in one command:

```sh
tmux new-session -d -s tor -n torwatch 'bash -ic torwatch' \; new-window -n tortrack 'bash -ic tortrack' \; attach -t tor
```

Detach with Ctrl-b d, come back with `tmux attach -t tor`, switch windows
with Ctrl-b n and Ctrl-b p.

`tortrack` writes one line per sample, so that an incident can be dated
afterwards (illustrative figures):

```text
2026-12-02 06:05:00 UTC  processed 412.6/s  dropped 10625.0/s  BEGIN_DIR 0.9/s  <- DROPS
2026-12-02 07:05:00 UTC  processed 398.1/s  dropped 7429.0/s  BEGIN_DIR 0.8/s  <- DROPS
2026-12-02 07:05:00 UTC  consensus 2026-12-02 07:00: ABSENT from the consensus
```

Afterwards, `torflood` rebuilds the episodes from the logs and `torhist`
gives the hourly detail (illustrative figures):

```text
Dec 02 06:00 -> Dec 02 07:59    120 min      64994453 dropped  peak    712000/min
```

## Alerts

`tortrack` can call a command when drops start and stop, and when the
relay leaves the consensus or comes back. The command gets the message as
its last argument; `TOR_ALERT` is split into words, so it may carry
options. Two examples:

```sh
TOR_ALERT='logger -t tortrack -p daemon.warning'
TOR_ALERT='/usr/local/sbin/ntfy-send.sh -t tortools --'
```

The second one uses `ntfy-send.sh` from
[needrestart-ntfy](https://github.com/deuza/needrestart-ntfy).

## Daily report

```sh
install -o root -g root -m 0755 tor-report /usr/local/sbin/tor-report
install -o root -g root -m 0644 tor-report.cron /etc/cron.d/tor-report
```

Set `MAILTO` in `/etc/cron.d/tor-report` first; mail delivery needs a
working MTA. The report runs every day at 07:05, server time. Try it in an
environment as bare as the one of cron:

```sh
env -i HOME=/root LOGNAME=root SHELL=/bin/sh /usr/local/sbin/tor-report
```

## Notes

- `torflags` and `tortrack` read the consensus cached by tor itself. It can
  arrive a few minutes after the directory authorities publish it, and a
  relay saturated by a flood may fetch it late: its valid-after time is
  always shown.
- tor writes its "too slow" message at most once per minute, with the
  count of grouped messages: `torhist` and `torflood` are precise to about
  one minute.
- `torhist` and `torflood` sort by month name and ignore the year: logs
  spanning December and January come out of order.
- MetricsPort counters restart from zero with tor: `tortrack` detects it
  and takes a new baseline.
- `torhb` and `torboot` read a single file: the first of `TOR_LOG` and
  `TOR_LOG.1` that holds what they look for. `torboot` shows the lines
  that follow the start in that file only, and stops at 12: a flood right
  after a start fills them with `[warn]` lines, and warnings written to
  the next log after a rotation do not show up.

## Files

| File | Installed as |
| --- | --- |
| `tortools.sh` | `/usr/local/lib/tortools/tortools.sh` |
| `tor-report` | `/usr/local/sbin/tor-report` |
| `tor-report.cron` | `/etc/cron.d/tor-report` |

## License

[![CC0](https://mirrors.creativecommons.org/presskit/buttons/88x31/svg/cc-zero.svg)](https://creativecommons.org/publicdomain/zero/1.0/)

<p align="center">With ❤️ by <a href="https://github.com/deuza">DeuZa</a></p>

