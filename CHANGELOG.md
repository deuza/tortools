# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added

- `README.md`: "Examples" section with the output of `torsummary`,
  `tormetrics -r`, `torthreads`, `torflags` (present and absent), `torhb`,
  `torboot`, `torhist` and `torflood`, produced on a test relay.
- `README.md`: launchers that open the `torwatch` and `tortrack` windows
  in one command, with screen and with tmux.
- `README.md`: last line expected from `--verify-config`, and a note on
  the reach of `torhb` and `torboot`.
- `README.md`: "Example" column in the table of commands, linking each
  command to its sample output, and a `torhelp` example.
- `README.fr.md`: French version of the examples, the launchers, the "Example"
  column and the notes.

### Removed

- `tortools-README.md`, a copy of `README.md` as it was before the examples.

## [1.0.0] - 2026-12-03

First public release, derived from private shell functions written to
watch a relay during the flood campaign against HSDir relays in autumn 2026.

### Added

- `tortools.sh`, a POSIX sh function library to source from `~/.bashrc`:
  - live: `torwatch`, `tortrack` (timestamped sampler with rates, consensus
    changes, restart detection and optional alerts through `TOR_ALERT`);
  - relay state: `torsummary`, `torstat`, `torthreads`, `tormetrics`,
    `torconn`, `torbw`, `torhb`, `torboot`;
  - network view: `torflags` (cached consensus, no network request),
    `toronionoo`, `torrank`;
  - after the fact: `torhist`, `torflood`;
  - `torhelp`, with the settings in use.
- Detection of the relay fingerprint and nickname from the DataDirectory,
  of the consensus identity from the fingerprint, and of the network
  interface from the default route.
- Settings through `TOR_*` variables, with Debian `tor@default` defaults.
- `tor-report`, a daily report for cron, and `tor-report.cron`, its
  `/etc/cron.d` entry.
- `README.md` in English and `README.fr.md` in French.
