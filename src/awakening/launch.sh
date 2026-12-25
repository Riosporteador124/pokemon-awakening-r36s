#!/bin/bash
PORT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P) || exit 1
if [ "${FRONTERA_DISPLAY_LOCK_HELD:-0}" != 1 ]; then
 exec 9>/tmp/ports-android-display.lock
 if command -v flock >/dev/null 2>&1; then flock -n 9 2>/dev/null || exit 3; fi
fi
cd "$PORT_DIR/game" || exit 1
exec >launch.log 2>&1
mkdir -p "$PORT_DIR/userdata/data" "$PORT_DIR/userdata/config"
source "$PORT_DIR/setup/portcompat.sh"
portcompat_detect
portcompat_load_control Y
source "$PORT_DIR/memory.sh"
awakening_memory_start
GAME_PID= WATCH_PID= CLOCK_GUARD_PID= CLOCKS_STARTED=0
pokemon_priv() { portcompat_priv "$@"; }
finish() {
 status=$?; trap - EXIT
 for pid in "$WATCH_PID" "$CLOCK_GUARD_PID"; do
  [ -z "$pid" ] || kill "$pid" 2>/dev/null || true
 done
 if [ -n "$GAME_PID" ] && kill -0 "$GAME_PID" 2>/dev/null; then
  kill -TERM "$GAME_PID" 2>/dev/null; wait "$GAME_PID" 2>/dev/null
 fi
 [ -z "$CLOCK_GUARD_PID" ] || wait "$CLOCK_GUARD_PID" 2>/dev/null || true
 unset LD_PRELOAD LD_LIBRARY_PATH
 if [ "$CLOCKS_STARTED" = 1 ] && [ -r "$PORT_DIR/port_clocks.py" ]; then
  pokemon_priv python3 "$PORT_DIR/port_clocks.py" restore >/dev/null 2>&1 || true
 fi
 awakening_memory_stop
 portcompat_finish
 exit "$status"
}
trap finish EXIT
trap 'exit 143' TERM INT
# Universal multi-SoC VDD_LOGIC-safe clocks (DDR -> GPU -> CPU + thermal guard).
if [[ ${PORTLANDIA_CLOCKS:-1} != 0 && ${PORTLANDIA_CLOCKS:-1} != off ]] && [ -r "$PORT_DIR/port_clocks.py" ]; then
 if pokemon_priv env POKEMON_GPU_MAX_HZ="${POKEMON_GPU_MAX_HZ:-400000000}" python3 "$PORT_DIR/port_clocks.py" start; then
  CLOCKS_STARTED=1
 fi
fi
source "$PORT_DIR/portable.sh"
pokemon_portable_prepare || exit $?
export XDG_DATA_HOME="$PORT_DIR/userdata/data" XDG_CONFIG_HOME="$PORT_DIR/userdata/config"
export MALLOC_ARENA_MAX=2
# 60 FPS unlock (set POKEMON_TARGET_FPS=40 to restore classic 40 Hz cadence if desired).
export POKEMON_TARGET_FPS="${POKEMON_TARGET_FPS:-60}"
export POKEMON_PORT_DIR="$PORT_DIR"
# Ruby 3.1 GC anti-stutter tuning (slashes stop-the-world major GC pauses during play).
export RUBY_GC_HEAP_INIT_SLOTS="${RUBY_GC_HEAP_INIT_SLOTS:-150000}"
export RUBY_GC_HEAP_FREE_SLOTS="${RUBY_GC_HEAP_FREE_SLOTS:-60000}"
export RUBY_GC_HEAP_GROWTH_FACTOR="${RUBY_GC_HEAP_GROWTH_FACTOR:-1.25}"
export RUBY_GC_MALLOC_LIMIT="${RUBY_GC_MALLOC_LIMIT:-25165824}"
export RUBY_GC_MALLOC_LIMIT_MAX="${RUBY_GC_MALLOC_LIMIT_MAX:-50331648}"
export RUBY_GC_OLDMALLOC_LIMIT="${RUBY_GC_OLDMALLOC_LIMIT:-33554432}"
export RUBY_GC_OLDMALLOC_LIMIT_MAX="${RUBY_GC_OLDMALLOC_LIMIT_MAX:-67108864}"
unset MKXPZ_SDL_DEBUG
pokemon_portable_run & GAME_PID=$!
if [ "$CLOCKS_STARTED" = 1 ] && [ -r "$PORT_DIR/port_clocks.py" ]; then
 pokemon_priv env POKEMON_GPU_MAX_HZ="${POKEMON_GPU_MAX_HZ:-400000000}" python3 "$PORT_DIR/port_clocks.py" guard "$GAME_PID" &
 CLOCK_GUARD_PID=$!
fi
"$PORT_DIR/runtime/exitwatch" "$GAME_PID" & WATCH_PID=$!
wait "$GAME_PID"; status=$?
echo "[awakening/exit] status=$status"
exit "$status"
