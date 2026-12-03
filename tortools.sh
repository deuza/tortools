# tortools.sh: shell functions for Tor relay operators
#
# Version 1.0.0, https://github.com/deuza/tortools
# Released under CC0 1.0 Universal (public domain dedication), see LICENSE.
#
# This file is meant to be sourced, not executed. Add this line to the
# ~/.bashrc of the account that watches the relay (root on most setups):
#
#     [ -r /usr/local/lib/tortools/tortools.sh ] && . /usr/local/lib/tortools/tortools.sh
#
# On Debian, ~/.profile sources ~/.bashrc, and screen windows start a
# non-login bash that only reads ~/.bashrc: one line covers both cases.
#
# Written in POSIX sh (checked with dash and posh) to stay portable.
# Every function runs in a subshell ( ... ): no internal variable leaks into
# your interactive shell. None of them calls rm, so an alias on rm cannot
# get in the way.
#
# Requirements (Debian): apt install curl jq vnstat
# procps, iproute2, gzip, sed and coreutils (sort -M, basenc) are part of a
# standard install.
#
# The relay needs these torrc lines (keep the MetricsPort on localhost: the
# tor manual warns that exposing metrics publicly endangers Tor users):
#
#     MetricsPort 127.0.0.1:9035
#     MetricsPortPolicy accept 127.0.0.1
#     Log notice file /var/log/tor/notices.log
#
# Run torhelp for the list of commands.

# ---------------------------------------------------------------------------
# Settings. Each one can be set before sourcing this file, or in ~/.bashrc
# just above the line that sources it.
# ---------------------------------------------------------------------------

TORTOOLS_VERSION=1.0.0
# systemd unit of the tor instance (Debian: tor@default).
TOR_INSTANCE=${TOR_INSTANCE:-tor@default}
# Tor DataDirectory, and CacheDirectory (which defaults to it).
TOR_DATADIR=${TOR_DATADIR:-/var/lib/tor}
TOR_CACHE=${TOR_CACHE:-$TOR_DATADIR}
TOR_METRICS_URL=${TOR_METRICS_URL:-http://127.0.0.1:9035/metrics}
TOR_LOG=${TOR_LOG:-/var/log/tor/notices.log}
TOR_ORPORT=${TOR_ORPORT:-9001}
# File written by tortrack. Keep it out of /var/log/tor, so that the log
# rotation of tor leaves it alone.
TOR_TRACK_LOG=${TOR_TRACK_LOG:-/var/log/tortrack.log}
# Alert command for tortrack, empty by default: no alerts.
TOR_ALERT=${TOR_ALERT:-}

# Detected when left empty: relay nickname and fingerprint from the
# DataDirectory (readable by root), identity in base64 as it appears in the
# consensus, and network interface of the default route.
if [ -z "${TOR_FP:-}" ] && [ -r "$TOR_DATADIR/fingerprint" ]; then
    read -r _tortools_n _tortools_f <"$TOR_DATADIR/fingerprint"
    TOR_FP=$(printf '%s' "$_tortools_f" | tr -d ' ')
    TOR_NICK=${TOR_NICK:-$_tortools_n}
    unset _tortools_n _tortools_f
fi
TOR_FP=${TOR_FP:-}
TOR_NICK=${TOR_NICK:-relay}
if [ -z "${TOR_ID64:-}" ] && [ -n "$TOR_FP" ] && command -v basenc >/dev/null 2>&1; then
    TOR_ID64=$(printf '%s' "$TOR_FP" | basenc --base16 -d 2>/dev/null | base64 | tr -d '=')
fi
TOR_ID64=${TOR_ID64:-}
if [ -z "${TOR_IFACE:-}" ]; then
    TOR_IFACE=$(ip -o route show default 2>/dev/null |
        awk '{ for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit } }')
fi
TOR_IFACE=${TOR_IFACE:-}

# ---------------------------------------------------------------------------
# Internal helpers.
# ---------------------------------------------------------------------------

# PID of the main tor process, as systemd knows it. TOR_PID, if you set it,
# takes precedence. Fails, with a message, if that PID does not match a
# live process (tor stopped, or stale PID).
_torpid() (
    p=${TOR_PID:-$(systemctl show -p MainPID --value "$TOR_INSTANCE" 2>/dev/null)}
    if [ -z "$p" ] || [ "$p" = 0 ] || [ ! -d "/proc/$p" ]; then
        echo "$TOR_INSTANCE is not running (no PID found)" >&2
        exit 1
    fi
    echo "$p"
)

# Fails, with a message, when the relay fingerprint is unknown.
_torneedfp() (
    if [ -z "$TOR_FP" ]; then
        echo "TOR_FP is not set: run as root, or set TOR_FP before sourcing tortools.sh" >&2
        exit 1
    fi
)

# Path of the locally cached consensus. A directory cache keeps the full
# consensus (cached-consensus); the microdesc flavour also works, as both
# carry the r, s and w lines read here.
_torcache() (
    for f in "$TOR_CACHE/cached-consensus" "$TOR_CACHE/cached-microdesc-consensus"; do
        if [ -r "$f" ]; then
            echo "$f"
            exit 0
        fi
    done
    echo "No cached consensus in $TOR_CACHE (see TOR_CACHE)" >&2
    exit 1
)

# Optional alert command (see tortrack). It gets the message as its last
# argument. TOR_ALERT is split into words on purpose, so that it can hold a
# script followed by its options. A failure is reported without stopping
# the caller.
_toralert() (
    [ -n "${TOR_ALERT:-}" ] || exit 0
    # shellcheck disable=SC2086
    $TOR_ALERT "$1" >/dev/null 2>&1 || echo "tortrack: alert command failed ($TOR_ALERT)" >&2
)

# ---------------------------------------------------------------------------
# Relay state.
# ---------------------------------------------------------------------------

# Process: age, resident memory, thread count, open file descriptors, and
# memory of the machine. Compare the RSS with MaxMemInQueues from your
# torrc, which only covers part of the process.
torstat() (
    pid=$(_torpid) || exit 1
    ps -o pid=,etime=,rss=,nlwp= -p "$pid" |
        awk '{ printf "PID %s, up for %s, RSS %.2f GiB, %s threads\n", $1, $2, $3 / 1048576, $4 }'
    nfd=$(find "/proc/$pid/fd" -type l | wc -l)
    lim=$(awk '/^Max open files/ { print $4 }' "/proc/$pid/limits")
    echo "Open file descriptors: $nfd / $lim"
    awk '/^(MemTotal|MemAvailable):/ { printf "%-14s %6.2f GiB\n", $1, $2 / 1048576 }' /proc/meminfo
)

# CPU load per thread, taken from the second pass of top (the first one
# gives an average since start, useless here). Apart from onionskin crypto,
# tor runs on a single thread: that main loop is usually what saturates,
# not the average of all cores. The thread whose TID equals the PID is the
# main loop; the others are the cpuworkers that handle onionskins.
torthreads() (
    pid=$(_torpid) || exit 1
    top -b -H -n 2 -d 1 -p "$pid" | awk -v main="$pid" '
        /^ *PID/ { frame++ }
        frame == 2 && NF > 0 {
            if ($1 == main) { print $0 "  <- main loop" } else { print }
        }'
)

# MetricsPort counters, cumulated since the tor process started.
# Without argument: summary of the three overload triggers (dropped ntor
# onionskins, internal OOM, TCP port exhaustion), plus sockets, rate
# limits, BEGIN_DIR streams, circuits and DoS defenses. With -r: raw lines.
# The -r option is only for interactive use, hence the directive below.
# shellcheck disable=SC2120
tormetrics() (
    # The answer is captured first: in a pipe, a curl failure would be
    # hidden and awk would print misleading zeros. It is then fed through a
    # here-document rather than printf: a shell without a builtin printf
    # (posh) would pass the whole text as an argument, limited to 128 KiB.
    m=$(curl -fsS --max-time 5 "$TOR_METRICS_URL") || {
        echo "MetricsPort unreachable: $TOR_METRICS_URL" >&2
        exit 1
    }
    if [ "${1:-}" = "-r" ]; then
        grep -E '^tor_relay_(load_|streams_|dos_|circuits_)' <<EOF
$m
EOF
        exit
    fi
    awk '
        /^#/ { next }
        index($0, "tor_relay_load_onionskins_total{type=\"ntor") == 1 {
            if (index($0, "action=\"dropped\"")) { dropped += $2 } else { processed += $2 }
        }
        index($0, "tor_relay_load_oom_bytes_total{") == 1 { oom += $2 }
        index($0, "tor_relay_load_tcp_exhaustion_total ") == 1 { tcp = $2 }
        index($0, "tor_relay_load_socket_total{state=\"opened\"}") == 1 { so = $2 }
        index($0, "tor_relay_load_socket_total ") == 1 { sm = $2 }
        index($0, "tor_relay_load_global_rate_limit_reached_total{side=\"read\"}") == 1 { rlr = $2 }
        index($0, "tor_relay_load_global_rate_limit_reached_total{side=\"write\"}") == 1 { rlw = $2 }
        index($0, "tor_relay_streams_total{type=\"BEGIN_DIR\"}") == 1 { bd = $2 }
        index($0, "tor_relay_circuits_total{state=\"opened\"}") == 1 { circ = $2 }
        index($0, "tor_relay_dos_total{type=\"circuit_rejected\"}") == 1 { dcr = $2 }
        index($0, "tor_relay_dos_total{type=\"circuit_killed_max_cell\"}") == 1 { dck = $2 }
        index($0, "tor_relay_dos_total{type=\"introduce2_rejected\"}") == 1 { di2 = $2 }
        END {
            pc = (processed + dropped > 0) ? 100 * dropped / (processed + dropped) : 0
            printf "Onionskins ntor + v3 : %.0f processed, %.0f dropped (%.3f %%)\n", processed, dropped, pc
            printf "Internal OOM         : %.0f bytes freed\n", oom
            printf "TCP port exhaustion  : %.0f times\n", tcp
            printf "Sockets              : %.0f open out of %.0f\n", so, sm
            printf "Rate limit           : reached %.0f times on read, %.0f on write\n", rlr, rlw
            printf "BEGIN_DIR streams    : %.0f\n", bd
            printf "Opened circuits      : %.0f\n", circ
            printf "DoS                  : %.0f circuits rejected, %.0f killed (queue full), %.0f INTRODUCE2 rejected\n", dcr, dck, di2
        }' <<EOF
$m
EOF
)

# Sockets and network resources behind the "TCP ports" overload trigger:
# ss summary, established connections on the ORPort and elsewhere,
# ephemeral port range, and conntrack usage if the module is loaded.
torconn() (
    ss -s | sed -n '1,2p'
    printf 'Established on ORPort %s: ' "$TOR_ORPORT"
    ss -Htn state established "( sport = :$TOR_ORPORT )" | wc -l
    printf 'Other established TCP (mostly outgoing from tor): '
    ss -Htn state established "( sport != :$TOR_ORPORT )" | wc -l
    printf 'Ephemeral port range: '
    tr '\t' ' ' </proc/sys/net/ipv4/ip_local_port_range
    if [ -r /proc/sys/net/netfilter/nf_conntrack_count ]; then
        printf 'conntrack: %s / %s\n' \
            "$(cat /proc/sys/net/netfilter/nf_conntrack_count)" \
            "$(cat /proc/sys/net/netfilter/nf_conntrack_max)"
    fi
)

# Hourly traffic of the interface according to vnstat, hours shown in UTC
# from the timestamp field, with the tx/rx ratio. A healthy relay stays
# close to 1; a circuit creation flood can push it to 4 or 5. Beware:
# vnstat stores local wall-clock time (UseUTC 0), so after a time zone
# change the earlier hours appear shifted accordingly.
torbw() (
    n=${1:-12}
    if [ -z "$TOR_IFACE" ]; then
        echo "TOR_IFACE is not set and no default route was found" >&2
        exit 1
    fi
    # Captured first, to stop right away if vnstat fails (it then prints
    # the reason itself).
    j=$(vnstat -i "$TOR_IFACE" --json h "$n") || exit 1
    jq -r '.interfaces[0].traffic.hour[] | [(.timestamp | strftime("%Y-%m-%d %H:%M")), .rx, .tx] | @tsv' <<EOF |
$j
EOF
        awk -F '\t' '{
            r = ($2 > 0) ? $3 / $2 : 0
            # Thresholds: tx/rx above 1.2 or below 1/1.2, and only for an
            # hour that moved more than 1 GiB (when idle, the ratio means
            # nothing).
            big = ($2 + $3 > 1073741824)
            flag = (big && (r > 1.2 || r < 0.83)) ? "  <- asymmetry" : ""
            printf "%s UTC  rx %8.2f GiB  tx %8.2f GiB  tx/rx %5.2f%s\n", $1, $2 / 1073741824, $3 / 1073741824, r, flag
        }'
)

# Last heartbeat block (every 6 hours): traffic, requested and processed
# handshakes, DoS defenses. Looks in the current log, then in the previous
# one if the rotation is recent.
torhb() (
    for f in "$TOR_LOG" "$TOR_LOG.1"; do
        [ -r "$f" ] || continue
        ts=$(grep "Heartbeat: Tor's uptime" "$f" | tail -n 1 | cut -c1-15)
        if [ -n "$ts" ]; then
            grep -F "$ts" "$f" |
                grep -E 'Heartbeat|handshake stats|While not bootstrapping|Since startup'
            exit 0
        fi
    done
    echo "No heartbeat found in $TOR_LOG or $TOR_LOG.1" >&2
    exit 1
)

# Last start of tor: version, reachability self-tests (IPv4 and IPv6),
# bootstrap, and any warning that followed. Looks in the current log, then
# in the previous one.
torboot() (
    for f in "$TOR_LOG" "$TOR_LOG.1"; do
        [ -r "$f" ] || continue
        n=$(grep -n ' running on ' "$f" | tail -n 1 | cut -d: -f1)
        if [ -n "$n" ]; then
            tail -n "+$n" "$f" |
                grep -E ' running on |reachable from the outside|Bootstrapped 100|\[(warn|err)\]' |
                head -n 12
            exit 0
        fi
    done
    echo "No tor start found in $TOR_LOG or $TOR_LOG.1" >&2
    exit 1
)

# Local summary in one command, timestamped in UTC.
torsummary() (
    printf '=== %s UTC ===\n' "$(date -u '+%Y-%m-%d %H:%M:%S')"
    torstat
    echo
    # The summary wants the digest, hence tormetrics without argument.
    # shellcheck disable=SC2119
    tormetrics
    echo
    torconn
    echo
    torbw 6
)

# ---------------------------------------------------------------------------
# Network view.
# ---------------------------------------------------------------------------

# Flags and weight of the relay in the consensus that tor downloaded
# itself, without any network request: the answer is there even when
# Onionoo or other dashboards lag by an hour. This consensus may arrive a
# few minutes after the directory authorities publish it: its valid-after
# time is shown. Line 2: the relay, or ABSENT. Line 3: network totals.
torflags() (
    c=$(_torcache) || exit 1
    if [ -z "$TOR_ID64" ]; then
        echo "TOR_ID64 is not set: set TOR_FP (and install coreutils basenc) or TOR_ID64" >&2
        exit 1
    fi
    awk -v id="$TOR_ID64" '
        /^valid-after / { va = $2 " " substr($3, 1, 5) }
        /^r / { me = ($3 == id) }
        /^s / {
            n++
            for (i = 2; i <= NF; i++) cnt[$i]++
            if (me) { fl = substr($0, 3) }
        }
        /^w / && me { w = $2; sub(/^Bandwidth=/, "", w) }
        END {
            printf "Consensus valid after %s UTC\n", va
            if (fl != "") { printf "Relay     : %s, weight %s\n", fl, w }
            else { print "Relay     : ABSENT from the consensus" }
            printf "Network   : %d relays, %d Stable, %d Guard, %d HSDir, %d Exit\n", n, cnt["Stable"], cnt["Guard"], cnt["HSDir"], cnt["Exit"]
        }' "$c"
)

# View of the network through the Onionoo API of the Tor Project (refreshed
# every hour), as used by most dashboards. The overload timestamp stays
# there 72 hours after the last trigger.
# Probabilities are those of being picked at each position in a circuit;
# for a relay that is neither Guard nor Exit, only the middle one matters.
# The published rate is the one from the descriptor, that is your
# RelayBandwidthRate and RelayBandwidthBurst as the network sees them.
toronionoo() (
    _torneedfp || exit 1
    j=$(curl -fsS --max-time 20 "https://onionoo.torproject.org/details?lookup=$TOR_FP&fields=nickname,running,flags,consensus_weight,consensus_weight_fraction,guard_probability,middle_probability,exit_probability,advertised_bandwidth,bandwidth_rate,bandwidth_burst,version_status,first_seen,last_restarted,overload_general_timestamp") || {
        echo "Onionoo unreachable" >&2
        exit 1
    }
    # Missing (null) fields count as 0 in computations: an empty field can
    # never shift the display.
    jq -r '
            def pct: (. // 0) * 100000 | round / 1000;
            def mbit: (. // 0) * 8 / 1000000 | round;
            .relays_published as $pub
            | if (.relays | length) == 0 then "Relay not found in Onionoo"
              else .relays[0]
                | "Onionoo data      : \($pub) UTC",
                  "Relay             : \(.nickname), running \(.running)",
                  "Flags             : \(.flags | join(" "))",
                  "Consensus weight  : \(.consensus_weight) (\(.consensus_weight_fraction | pct) % of the network)",
                  "Probabilities     : guard \(.guard_probability | pct) %, middle \(.middle_probability | pct) %, exit \(.exit_probability | pct) %",
                  "Advertised bw     : \(.advertised_bandwidth | mbit) Mbit/s",
                  "Published rate    : average \(.bandwidth_rate | mbit) Mbit/s, burst \(.bandwidth_burst | mbit) Mbit/s",
                  "Version           : \(.version_status)",
                  "First seen        : \(.first_seen) UTC",
                  "Last restarted    : \(.last_restarted) UTC",
                  "General overload  : \(if .overload_general_timestamp then (.overload_general_timestamp / 1000 | todate) else "none" end)"
              end' <<EOF
$j
EOF
)

# Rank of the relay by consensus weight, with its neighbours 3 ranks above
# and below. Without argument: among all running relays; with a flag:
# among those carrying it (torrank HSDir, torrank Guard, torrank Exit...).
# Only running relays count (running=true). A relay missing from the
# ranking is reported as such.
# The rank is a competition rank: 1 + the number of relays with a strictly
# higher weight, so that ties share the same rank (many relays sit on the
# same weight steps).
torrank() (
    _torneedfp || exit 1
    url="https://onionoo.torproject.org/details?running=true&order=-consensus_weight&fields=nickname,fingerprint,consensus_weight,country"
    if [ -n "${1:-}" ]; then
        url="$url&flag=$1"
    fi
    j=$(curl -fsS --max-time 60 "$url") || {
        echo "Onionoo unreachable" >&2
        exit 1
    }
    # Sorting is done again in jq, so as not to depend on the returned
    # order. The full list exceeds 500 KiB: the here-document avoids the
    # 128 KiB argument limit a non-builtin printf would hit.
    jq -r --arg fp "$TOR_FP" --arg scope "${1:-all flags}" '
            [.relays[] | select(.consensus_weight != null)]
            | sort_by(-.consensus_weight) as $r
            | ($r | length) as $n
            | ($r | map(.fingerprint) | index($fp)) as $i
            | if $i == null then "Not ranked (\($scope), \($n) relays running)"
              else
                ($r[$i].consensus_weight) as $cw
                | ([$r[] | select(.consensus_weight > $cw)] | length + 1) as $rank
                | ([$r[] | select(.consensus_weight == $cw)] | length - 1) as $ties
                | "Rank \($rank) / \($n) (\($scope)), top \($rank * 1000 / $n | ceil / 10) %"
                  + (if $ties > 0 then ", tied with \($ties) others at CW \($cw)" else "" end),
                  (([$i - 3, 0] | max) as $s
                    | $r[$s:($i + 4)][]
                    | . as $e
                    | ([$r[] | select(.consensus_weight > $e.consensus_weight)] | length + 1) as $k
                    | (if $e.fingerprint == $fp then ">>> " else "    " end)
                      + "#\($k) \($e.nickname) (\($e.country // "??")) CW \($e.consensus_weight)")
              end' <<EOF
$j
EOF
)

# ---------------------------------------------------------------------------
# Live watch.
# ---------------------------------------------------------------------------

# Live view of the log lines that matter for overload.
# Shows the last 3 matching lines first, for context, then waits for new
# ones (Ctrl-C to quit). Silence is normal: outside incidents, only the
# heartbeats (every 6 hours) match. tail -F keeps following the file
# across rotations.
torwatch() (
    pattern='\[(warn|err)\]|General overload|too slow|low on memory|Heartbeat|handshake stats'
    grep -E "$pattern" "$TOR_LOG" | tail -n 3
    echo "--- torwatch: waiting for new lines (Ctrl-C to quit) ---" >&2
    tail -n 0 -F "$TOR_LOG" | grep --line-buffered -E "$pattern"
)

# Periodic sampler, to run in a screen window (Ctrl-C to quit).
# Every S seconds (default 300): rates of processed and dropped circuit
# creations, and of BEGIN_DIR streams, computed over the interval; then, at
# each new cached consensus, flags and weight of the relay.
# Each line is timestamped in UTC and appended to TOR_TRACK_LOG, so that
# an incident can be dated afterwards. Expect about 60 KiB per day at 300 s.
# A tor restart resets the counters: it is reported, then a new baseline
# is taken.
# Alerts: if TOR_ALERT holds a command, it gets a message when drops start
# and stop, and when the relay leaves or comes back into the consensus.
# Nothing is sent while TOR_ALERT is empty.
tortrack() (
    iv=${1:-300}
    log=$TOR_TRACK_LOG
    if ! : >>"$log"; then
        echo "Cannot write to $log (see TOR_TRACK_LOG)" >&2
        exit 1
    fi
    p0='' d0='' b0='' t0='' va0='' drop=0 abs=0
    printf '%s UTC  tortrack started, interval %s s\n' "$(date -u '+%Y-%m-%d %H:%M:%S')" "$iv" | tee -a "$log"
    while :; do
        h=$(date -u '+%Y-%m-%d %H:%M:%S')
        t=$(date -u +%s)
        if m=$(curl -fsS --max-time 5 "$TOR_METRICS_URL" 2>/dev/null); then
            v=$(
                awk '
                index($0, "tor_relay_load_onionskins_total{type=\"ntor") == 1 {
                    if (index($0, "action=\"dropped\"")) { d += $2 } else { p += $2 }
                }
                index($0, "tor_relay_streams_total{type=\"BEGIN_DIR\"}") == 1 { b = $2 }
                END { printf "%.0f %.0f %.0f\n", p, d, b }' <<EOF
$m
EOF
            )
            p=${v%% *}
            r=${v#* }
            d=${r%% *}
            b=${r#* }
            if [ -z "$t0" ]; then
                l="baseline: $p processed, $d dropped, $b BEGIN_DIR (totals since tor started)"
                rc=0
            else
                l=$(awk -v p="$p" -v d="$d" -v b="$b" -v p0="$p0" -v d0="$d0" -v b0="$b0" -v dt="$((t - t0))" 'BEGIN {
                    if (p < p0 || d < d0 || b < b0) {
                        print "counters went backwards, tor restarted? New baseline"
                        exit 2
                    }
                    if (dt < 1) dt = 1
                    printf "processed %.1f/s  dropped %.1f/s  BEGIN_DIR %.1f/s", (p - p0) / dt, (d - d0) / dt, (b - b0) / dt
                    if (d > d0) { printf "  <- DROPS"; exit 1 }
                }')
                rc=$?
            fi
            p0=$p
            d0=$d
            b0=$b
            t0=$t
            if [ "$rc" = 1 ] && [ "$drop" = 0 ]; then
                drop=1
                _toralert "$TOR_NICK: onionskins are being dropped ($h UTC)"
            elif [ "$rc" != 1 ] && [ "$drop" = 1 ]; then
                drop=0
                _toralert "$TOR_NICK: onionskin drops stopped ($h UTC)"
            fi
        else
            # During a flood, the saturated main loop may answer late: this
            # message is then a signal in itself.
            l="MetricsPort unreachable or too slow (5 s)"
        fi
        printf '%s UTC  %s\n' "$h" "$l" | tee -a "$log"
        if [ -n "$TOR_ID64" ] && c=$(_torcache 2>/dev/null); then
            va=$(sed -n '/^valid-after /{p;q;}' "$c")
            va=${va#valid-after }
            if [ -n "$va" ] && [ "$va" != "$va0" ]; then
                va0=$va
                st=$(torflags | sed -n 2p)
                st=${st#Relay     : }
                printf '%s UTC  consensus %s: %s\n' "$h" "${va%:00}" "$st" | tee -a "$log"
                case $st in
                ABSENT*)
                    if [ "$abs" = 0 ]; then
                        abs=1
                        _toralert "$TOR_NICK: absent from the ${va%:00} UTC consensus"
                    fi
                    ;;
                *)
                    if [ "$abs" = 1 ]; then
                        abs=0
                        _toralert "$TOR_NICK: back in the ${va%:00} UTC consensus ($st)"
                    fi
                    ;;
                esac
            fi
        fi
        sleep "$iv"
    done
)

# ---------------------------------------------------------------------------
# After the fact.
# ---------------------------------------------------------------------------

# Condensed timeline over all rotations of the log, compressed or not:
# dropped onionskins ("too slow") summed per hour, grouped messages
# included, plus overloads, starts and stops of tor.
# Optional argument: beginning of the lines to keep, for example "Dec 02".
# Sorting by month (sort -M, in the C locale for the English month names
# of the log) ignores the year: logs spanning December and January would
# come out of order.
torhist() (
    zcat -f "$TOR_LOG"* 2>/dev/null |
        awk -v j="${1:-}" '
            j != "" && index($0, j) != 1 { next }
            /too slow/ {
                n = 1
                if (match($0, /\[[0-9]+ similar/)) n += substr($0, RSTART + 1, RLENGTH - 9)
                s[substr($0, 1, 9)] += n
                next
            }
            /General overload| running on |exiting cleanly|Clean shutdown/ { print }
            END { for (h in s) print h "h  dropped: " s[h] }' |
        LC_ALL=C sort -k1,1M -k2,2n -k3,3
)

# Flood episodes rebuilt from the "too slow" messages of all rotations:
# start, end, duration, drops and peak per minute. tor writes this message
# at most once per minute, adding the count of grouped messages: precision
# is therefore about one minute.
# Two drops more than G minutes apart (default 15) open two separate
# episodes. Same year limit as torhist.
torflood() (
    g=${1:-15}
    zcat -f "$TOR_LOG"* 2>/dev/null | grep 'too slow' |
        LC_ALL=C sort -k1,1M -k2,2n -k3,3 |
        awk -v g="$g" '
            # Approximate absolute minute, increasing within one year.
            function key(t, mo) {
                mo = (index("JanFebMarAprMayJunJulAugSepOctNovDec", $1) + 2) / 3
                split($3, t, ":")
                return ((mo * 31 + $2) * 24 + t[1]) * 60 + t[2]
            }
            function done() {
                printf "%s -> %s  %5d min  %12.0f dropped  peak %9.0f/min\n", first, last, k1 - k0 + 1, tot, peak
            }
            {
                k = key()
                n = 1
                if (match($0, /\[[0-9]+ similar/)) n += substr($0, RSTART + 1, RLENGTH - 9)
                if (first == "" || k - k1 > g) {
                    if (first != "") done()
                    first = $1 " " $2 " " substr($3, 1, 5)
                    k0 = k
                    tot = 0
                    peak = 0
                }
                last = $1 " " $2 " " substr($3, 1, 5)
                k1 = k
                tot += n
                if (n > peak) peak = n
            }
            END {
                if (first == "") print "No dropped onionskins in the available logs"
                else done()
            }'
)

# ---------------------------------------------------------------------------
# Help.
# ---------------------------------------------------------------------------

torhelp() (
    cat <<EOF
tortools $TORTOOLS_VERSION, https://github.com/deuza/tortools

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
    relay            ${TOR_NICK} ${TOR_FP:-(fingerprint unknown)}
    TOR_INSTANCE     $TOR_INSTANCE
    TOR_LOG          $TOR_LOG
    TOR_METRICS_URL  $TOR_METRICS_URL
    TOR_CACHE        $TOR_CACHE
    TOR_IFACE        ${TOR_IFACE:-(none)}
    TOR_ORPORT       $TOR_ORPORT
    TOR_TRACK_LOG    $TOR_TRACK_LOG
    TOR_ALERT        ${TOR_ALERT:-(none)}
EOF
)
