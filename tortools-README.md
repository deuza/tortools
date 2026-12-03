# tortools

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

| Command | What it shows |
| --- | --- |
| `torwatch` | important log lines as they come: warnings, overload, dropped onionskins, heartbeats |
| `tortrack [S]` | a timestamped sample every S seconds (300): processed and dropped circuit creations per second, BEGIN_DIR streams per second, and the relay flags at each new consensus; appended to `TOR_TRACK_LOG` |
| `torsummary` | local summary: `torstat`, `tormetrics`, `torconn`, `torbw 6` |
| `torstat` | tor process: age, resident memory, threads, file descriptors |
| `torthreads` | CPU per thread, with the main loop marked |
| `tormetrics [-r]` | MetricsPort counters: overload triggers, sockets, rate limits, BEGIN_DIR, circuits, DoS defenses (`-r`: raw lines) |
| `torconn` | sockets, ORPort connections, ephemeral ports, conntrack |
| `torbw [N]` | hourly traffic over N hours (12), flagging tx/rx asymmetry |
| `torhb` | last heartbeat block |
| `torboot` | last start of tor: version, reachability self-tests, bootstrap |
| `torflags` | flags and weight of the relay in the consensus cached by tor, plus network totals, without any network request |
| `toronionoo` | Onionoo view: flags, weight, selection probabilities, advertised bandwidth, overload |
| `torrank [F]` | rank by consensus weight with neighbours, among all relays or those with flag F |
| `torhist [D]` | dropped onionskins per hour, overloads, starts and stops, over all log rotations (D: a day such as `"Dec 02"`) |
| `torflood [G]` | flood episodes: start, end, duration, drops, peak per minute (G: minutes between two episodes, 15) |
| `torhelp` | list of commands and settings in use |

## During and after an incident

A screen session with two windows covers the live side:

```sh
screen -S tor
torwatch          # window 0
# Ctrl-a c
tortrack          # window 1
```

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

## Files

| File | Installed as |
| --- | --- |
| `tortools.sh` | `/usr/local/lib/tortools/tortools.sh` |
| `tor-report` | `/usr/local/sbin/tor-report` |
| `tor-report.cron` | `/etc/cron.d/tor-report` |

## License

[CC0 1.0 Universal](LICENSE): public domain dedication. Use it, change it,
share it, no strings attached.
