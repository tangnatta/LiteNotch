#!/bin/sh
# Measures dist/LiteNotch.app in fixed scenarios, each against its own
# budget, plus the bundle size.
#
#   idle        nothing happening (the main budget)
#   timer       countdown running: the closed notch redraws its digits once a second
#   music       a track playing: artwork and pulsing bars in the closed notch
#   lyrics      the panel on Music showing stand-in synced lyrics (no network)
#   lyricswords the same with word stamps on every line (the word-by-word fill)
#   panel       the panel open on Home
#   island      the Island notch style with a countdown running
#   glass       the panel open on Home, drawn with Liquid Glass (macOS 26)
#   glassisland the panel open on Home in the Island style, drawn with
#               Liquid Glass (macOS 26)
#   calendar    an event about to start: the closed notch counts down to it
#   calendarpanel the panel open on the Calendar tab, six weeks of events
#               (three a day) in its window, as the tab would read them
#   pair        two countdowns side by side in the closed notch
#   body        the panel open on Home showing the water and stretch
#               gauges (their wave is a Core Animation loop)
#   bodyclosed  the closed notch showing a water gauge (redrawn once per
#               percent)
#   wellness    the panel open on Wellness › Overview
#   calendarscroll the Calendar tab on a stand-in calendar (ten events a
#               day), its list scrolled with the wheel through months and
#               back, reading further as it goes
#   notesbrowse the Notes tab on 100 stand-in notes (200 to 3800 lines),
#               another opened every 3 s while typing
#   settingsbrowse Settings, another section every 0.5 s
#   subpages    the panel open, another sub-page every second (Agents
#               Sessions/Usage, Music Cover/Lyrics; by name only)
#   closedglass the closed notch drawn with Liquid Glass (Island, Match
#               theme, light) with a countdown running; on a display with a
#               notch it is drawn black, so measure it on one without
#
# Memory is the physical footprint, the figure Activity Monitor shows as
# "Memory"; RSS is printed for reference only (it counts shared framework
# pages). The browse scenarios also have a budget on the peak footprint
# (vmmap's "Physical footprint (peak)"): freed memory stays with the
# process as free malloc pages, so the peak is what it keeps. CPU is measured after the app has settled. Every scenario uses its
# own empty data directory, so the real app and its state are untouched.
#
# The scenarios run side by side by default: each is its own process and
# CPU is that process's own time, so a whole run takes one settle plus one
# window (about 30 s) instead of that per scenario. --serial runs them one
# after another, for when a result looks disturbed by the others.
#
# Usage: scripts/bench.sh [--check] [--serial] [seconds] [scenario ...]
#   --check   exit 1 if any budget is exceeded
#   --serial  one scenario at a time
#   seconds   measuring window per scenario (default 20)
#   scenario  any of the above (default: all)
set -eu
cd "$(dirname "$0")/.."

MAX_BUNDLE_MB=15
SETTLE=8

CHECK=0
SERIAL=0
while :; do
    case "${1:-}" in
        --check) CHECK=1; shift ;;
        --serial) SERIAL=1; shift ;;
        *) break ;;
    esac
done
WINDOW=20
case "${1:-}" in ''|*[!0-9]*) ;; *) WINDOW=$1; shift ;; esac
ALL="idle timer music panel island glass glassisland calendar calendarpanel pair body bodyclosed closedglass day dayanim treeanim daypanel daypanelanim dayover notes notestyping notesbrowse calendarscroll settingsbrowse wellness homemusic lyrics lyricswords"
# By name only (`scripts/bench.sh tabs`, `subpages`), not in CI: its panel is sometimes
# not open while measuring, and switching tabs is not steady work.
SCENARIOS=${*:-$ALL}

# The benchmark build: only it reads the switches below. The bundle size
# is measured on the real app.
APP=dist/LiteNotch-bench.app
[ -x "$APP/Contents/MacOS/LiteNotch" ] || { echo "build first: scripts/build-app.sh --bench" >&2; exit 2; }

# Everything temporary lives here: the stand-in player and one data
# directory per scenario. Kept short: the socket path inside must fit in
# sun_path (104 bytes).
WORK=$(mktemp -d /tmp/ln-bench.XXXXXX)

# The stand-in player for the music scenarios.
FAKE_LIB="$WORK/libnowplaying-fake.dylib"
clang -dynamiclib -o "$FAKE_LIB" scripts/bench/nowplaying-fake.c

# Stand-in synced lyrics for the stand-in track: a line every 4 s for its
# 10 minutes. The lyrics scenario never asks lrclib.net.
LYRICS="$WORK/lyrics.json"
python3 -c 'import json; print(json.dumps({"syncedLyrics": "\n".join("[%02d:%02d.00]Line %d of the benchmark song" % (s // 60, s % 60, s // 4) for s in range(0, 600, 4))}))' > "$LYRICS"
# The same with word timings in LRCLIB's `lyricsfile` (YAML, where its
# word sync comes): a line every 4 s, a word every 0.5 s.
LYRICS_WORDS="$WORK/lyrics-words.json"
python3 -c '
import json
words = "Never gonna give you up never gonna let".split()
y = "version: \"1.0\"\nlines:\n" + "".join("- text: \"%s\"\n  start_ms: %d\n  words:\n" % (" ".join(words), s) + "".join("  - text: \"%s \"\n    start_ms: %d\n" % (w, s + 500 * i) for i, w in enumerate(words)) for s in range(0, 600000, 4000))
print(json.dumps({"syncedLyrics": "[00:00.00]x", "hasWordSync": True, "lyricsfile": y}))' > "$LYRICS_WORDS"

FAILED=0
# One line per running scenario: name pid cpu-budget memory-budget peak-budget
# (- for none), then cpu-before in the measured copy
RUNNING="$WORK/running"
: > "$RUNNING"

stop_all() {
    while read -r name pid _; do
        kill "$pid" 2>/dev/null || true
    done < "$RUNNING"
    while read -r name pid _; do
        for _ in 1 2 3 4 5 6 7 8 9 10; do
            kill -0 "$pid" 2>/dev/null || break
            sleep 0.3
        done
        if kill -0 "$pid" 2>/dev/null; then
            echo "$name: LiteNotch did not quit on SIGTERM; killed" >&2
            kill -9 "$pid" 2>/dev/null || true
            FAILED=1
        fi
    done < "$RUNNING"
    : > "$RUNNING"
}
trap 'stop_all; rm -rf "$WORK"' EXIT

cpu_seconds() { # cumulative CPU time as [[hh:]mm:]ss.cc
    ps -o time= -p "$1" | awk -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; print s }'
}
footprint_mb() { # the footprint now, or with `peak` its peak
    vmmap --summary "$1" 2>/dev/null | awk -v want="Physical footprint${2:+ (peak)}:" 'index($0, want) == 1 {
        v = $NF
        unit = substr(v, length(v)); n = substr(v, 1, length(v) - 1)
        if (unit == "K") n = n / 1024; else if (unit == "G") n = n * 1024
        print n; exit }'
}

# scenario name, CPU budget %, memory budget MB, then settings JSON and env.
# PEAK set before it is the peak footprint budget in MB.
start() {
    name=$1 max_cpu=$2 max_mem=$3 settings=$4
    shift 4
    data="$WORK/$name"
    rm -rf "$data"
    mkdir "$data"
    printf '{"settings":%s}' "$settings" > "$data/state.json"
    env LITENOTCH_DATA_DIR="$data" "$@" "$APP/Contents/MacOS/LiteNotch" >/dev/null 2>&1 &
    echo "$name $! $max_cpu $max_mem ${PEAK:--}" >> "$RUNNING"
    PEAK=
}

# Settles, then measures every running scenario over the same window.
# With RECHECK set, a scenario over budget is only noted in $WORK/over, to
# be measured again alone, rather than failing the run.
RECHECK=0
measure() {
    [ -s "$RUNNING" ] || return 0
    sleep "$SETTLE"
    before="$WORK/before"
    : > "$before"
    while read -r name pid max_cpu max_mem max_peak; do
        if kill -0 "$pid" 2>/dev/null; then
            echo "$name $pid $max_cpu $max_mem $max_peak $(cpu_seconds "$pid")" >> "$before"
        else
            echo "$name: LiteNotch exited during startup" >&2; FAILED=1
        fi
    done < "$RUNNING"
    sleep "$WINDOW"
    while read -r name pid max_cpu max_mem max_peak cpu_before; do
        after=$(cpu_seconds "$pid")
        if [ -z "$after" ]; then
            echo "$name: LiteNotch exited while measured" >&2; FAILED=1; continue
        fi
        mem=$(footprint_mb "$pid")
        peak=$(footprint_mb "$pid" peak)
        rss=$(ps -o rss= -p "$pid" | tr -d ' ')
        [ -n "$mem" ] || { echo "$name: could not read the memory footprint (vmmap)" >&2; FAILED=1; }
        verdict=$(awk -v a="$cpu_before" -v b="$after" -v w="$WINDOW" -v mem="${mem:-0}" -v rss="$rss" \
            -v mc="$max_cpu" -v mm="$max_mem" -v name="$name" -v peak="${peak:-0}" -v mp="$max_peak" 'BEGIN {
            cpu = (b - a) / w * 100
            ok = (cpu <= mc && mem <= mm && (mp == "-" || peak <= mp)) ? "ok" : "OVER"
            p = mp == "-" ? "" : sprintf("   peak %5.1f MB (≤ %s)", peak, mp)
            printf "%-11s cpu %5.2f %% (≤ %s)   memory %5.1f MB (≤ %s)%s   rss %5.1f MB   %s\n",
                name, cpu, mc, mem, mm, p, rss / 1024, ok
        }')
        case "$verdict" in
            *OVER)
                if [ "$RECHECK" = 1 ]; then
                    echo "$verdict (with others running; measuring again alone)"
                    echo "$name" >> "$WORK/over"
                else
                    echo "$verdict"; FAILED=1
                fi ;;
            *) echo "$verdict" ;;
        esac
    done < "$before"
    stop_all
}

TIMER='[{"cmd":"timer_set","secs":3600},{"cmd":"timer_toggle"}]'
QUIET='{}'
day() { printf '{"day":{"enabled":true,"start_min":%s,"end_min":%s,"days":127,"icons":"%s","motion":%s,"home_card":"day"}}' "${3:-0}" "${4:-1440}" "$1" "$2"; }
launch() {
    case "$1" in
        idle) PEAK=80 start idle 0.5 30 "$QUIET" ;;
        timer) start timer 1.0 30 "$QUIET" LITENOTCH_BENCH_COMMANDS="$TIMER" ;;
        music) start music 1.0 30 "$QUIET" LITENOTCH_BENCH_NOWPLAYING_LIB="$FAKE_LIB" ;;
        panel) start panel 1.5 40 "$QUIET" LITENOTCH_BENCH_OPEN=1 ;;
        # Home with the small and wide music tiles playing: two progress
        # rings (Core Animation) and time left redrawn once a second.
        homemusic) start homemusic 1.5 40 '{"home":{"tiles":[{"kind":"now_playing","size":"wide"},{"kind":"timer","size":"wide"},{"kind":"event","size":"small"}]}}' \
            LITENOTCH_BENCH_OPEN=1 LITENOTCH_BENCH_NOWPLAYING_LIB="$FAKE_LIB" ;;
        # The lyrics view on the stand-in track: the current line moves every 4 s.
        lyrics) start lyrics 1.5 40 '{"media":{"enabled":true,"progress_ring":true,"lyrics":true}}' \
            LITENOTCH_BENCH_NOWPLAYING_LIB="$FAKE_LIB" LITENOTCH_BENCH_LYRICS="$LYRICS" ;;
        lyricswords) start lyricswords 1.5 40 '{"media":{"enabled":true,"progress_ring":true,"lyrics":true}}' \
            LITENOTCH_BENCH_NOWPLAYING_LIB="$FAKE_LIB" LITENOTCH_BENCH_LYRICS="$LYRICS_WORDS" ;;
        notes) start notes 1.5 40 '{"notes":{"enabled":true}}' LITENOTCH_BENCH_OPEN=1 LITENOTCH_BENCH_NOTES=1 ;;
        notestyping) start notestyping 8.0 40 '{"notes":{"enabled":true}}' LITENOTCH_BENCH_OPEN=1 \
            LITENOTCH_BENCH_NOTES=1 LITENOTCH_BENCH_NOTES_TYPE=0.15 ;;
        # Peaks: freed memory is kept as free malloc pages, so these hold
        # what a minute of scrolling or opening notes leaves behind.
        notesbrowse) PEAK=120 start notesbrowse 15.0 120 '{"notes":{"enabled":true}}' LITENOTCH_BENCH_OPEN=1 \
            LITENOTCH_BENCH_NOTES=1 LITENOTCH_BENCH_NOTES_TYPE=0.15 LITENOTCH_BENCH_NOTES_BROWSE=3 ;;
        calendarscroll) PEAK=100 start calendarscroll 60.0 90 '{"calendar":{"enabled":true}}' \
            LITENOTCH_BENCH_CALENDAR_SCROLL=0.05 ;;
        settingsbrowse) PEAK=80 start settingsbrowse 20.0 60 "$QUIET" LITENOTCH_BENCH_SETTINGS=0.5 ;;
        wellness) start wellness 1.5 40 '{"wellness":{"enabled":true},"body":{"water_mins":90,"stretch_mins":60}}' \
            LITENOTCH_BENCH_OPEN=1 LITENOTCH_BENCH_TAB=wellness ;;
        subpages) start subpages 10.0 40 '{"media":{"enabled":true,"lyrics":true}}' LITENOTCH_BENCH_OPEN=1 \
            LITENOTCH_BENCH_SUBPAGES=1 LITENOTCH_BENCH_NOWPLAYING_LIB="$FAKE_LIB" LITENOTCH_BENCH_LYRICS="$LYRICS" ;;
        tabs) start tabs 10.0 40 "$QUIET" LITENOTCH_BENCH_OPEN=1 LITENOTCH_BENCH_TABS=1 ;;
        island) start island 1.0 30 '{"appearance":{"notch_style":"island"}}' \
            LITENOTCH_BENCH_COMMANDS="$TIMER" ;;
        glass) start glass 1.5 40 '{"appearance":{"material":"glass"}}' LITENOTCH_BENCH_OPEN=1 ;;
        glassisland) start glassisland 1.5 40 '{"appearance":{"notch_style":"island","material":"glass"}}' \
            LITENOTCH_BENCH_OPEN=1 ;;
        calendar)
            # An event 50 minutes away with a 60-minute reminder, so the
            # countdown shows for the whole window. The real calendar is not
            # read in a benchmark run (see `Bench` in main.swift).
            begin=$(( ($(date +%s) + 3000) * 1000 ))
            start calendar 1.0 30 '{"calendar":{"enabled":true,"alert_minutes":60}}' \
                LITENOTCH_BENCH_COMMANDS="[{\"cmd\":\"calendar_events\",\"events\":[{\"id\":\"bench\",\"title\":\"Review\",\"start_ms\":$begin,\"end_ms\":$((begin + 1800000))}]},{\"cmd\":\"notify_dismiss_banner\"}]" ;;
        calendarpanel)
            # The tab's own window (two weeks back, four ahead), sent as the
            # shell would after reading EventKit, which a bench run never does.
            range=$(python3 -c '
import json, time
day = 86400000
now = int(time.time() * 1000) // day * day
evs = [{"id": f"e{d}-{k}", "title": f"Event {k}", "start_ms": now + d * day + (9 + 3 * k) * 3600000,
        "end_ms": now + d * day + (10 + 3 * k) * 3600000} for d in range(-14, 28) for k in range(3)]
print(json.dumps([{"cmd": "calendar_range", "from_ms": now - 14 * day, "to_ms": now + 28 * day, "events": evs}]))')
            start calendarpanel 1.5 40 '{"calendar":{"enabled":true}}' LITENOTCH_BENCH_OPEN=1 LITENOTCH_BENCH_TAB=calendar \
                LITENOTCH_BENCH_COMMANDS="$range" ;;
        pair) start pair 1.0 30 "$QUIET" \
            LITENOTCH_BENCH_COMMANDS='[{"cmd":"timer_set","secs":3600},{"cmd":"timer_toggle"},{"cmd":"pomodoro_toggle"}]' ;;
        body) start body 1.5 40 '{"body":{"water_mins":60,"stretch_mins":45},"day":{"home_card":"body"}}' \
            LITENOTCH_BENCH_OPEN=1 LITENOTCH_BENCH_COMMANDS='[{"cmd":"body_drink"},{"cmd":"body_stretch"}]' ;;
        bodyclosed) start bodyclosed 1.0 30 '{"body":{"water_mins":90}}' ;;
        closedglass) start closedglass 1.0 30 '{"appearance":{"notch_style":"island","closed_notch":"theme","theme":"light","material":"glass"}}' \
            LITENOTCH_BENCH_COMMANDS="$TIMER" ;;
        # The day icon still and moving (day.motion). Office hours cover
        # the whole day, so the sun is up whenever this runs, except from
        # 00:00 to 03:00, which still belongs to the day before (over).
        day) start day 1.0 30 "$(day sun false)" ;;
        dayanim) start dayanim 1.0 30 "$(day sun true)" ;;
        treeanim) start treeanim 1.0 30 "$(day tree true)" ;;
        daypanel) start daypanel 1.5 40 "$(day sun false)" LITENOTCH_BENCH_OPEN=1 ;;
        daypanelanim) start daypanelanim 1.5 40 "$(day sun true)" LITENOTCH_BENCH_OPEN=1 ;;
        # A day already over (00:00-00:30) whenever this runs: every icon
        # change is past. Its schedule once redrew the notch nonstop then.
        dayover) start dayover 1.0 30 "$(day sun false 0 30)" ;;
    esac
}

# Every name is checked before anything starts.
for s in $SCENARIOS; do
    case " $ALL tabs subpages " in *" $s "*) ;; *) echo "unknown scenario: $s" >&2; exit 2 ;; esac
done

if [ "$SERIAL" = 1 ]; then
    for s in $SCENARIOS; do launch "$s"; measure; done
else
    # All together; whatever comes out over budget is measured again
    # alone, and only that result counts, so the others cannot fail a run.
    RECHECK=1
    : > "$WORK/over"
    for s in $SCENARIOS; do launch "$s"; done
    measure
    RECHECK=0
    for s in $(cat "$WORK/over"); do launch "$s"; measure; done
fi

BUNDLE_MB=$(du -sk "dist/LiteNotch.app" | awk '{printf "%.1f", $1 / 1024}')
if awk -v b="$BUNDLE_MB" -v m="$MAX_BUNDLE_MB" 'BEGIN { exit !(b > m) }'; then
    echo "app bundle  $BUNDLE_MB MB (≤ $MAX_BUNDLE_MB)   OVER"; FAILED=1
else
    echo "app bundle  $BUNDLE_MB MB (≤ $MAX_BUNDLE_MB)   ok"
fi

if [ "$FAILED" = 1 ]; then
    echo "OVER BUDGET"
    [ "$CHECK" = 0 ] || exit 1
fi
