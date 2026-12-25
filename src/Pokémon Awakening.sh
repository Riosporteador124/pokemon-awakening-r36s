#!/bin/bash
case ":${PATH:-}:" in *:/bin:*) ;; *) PATH="${PATH:+$PATH:}/usr/local/bin:/usr/bin:/bin";; esac
export PATH
pc_initial_mapping=${SDL_GAMECONTROLLERCONFIG:-}
[[ ${#pc_initial_mapping} -le 100000 ]] || unset SDL_GAMECONTROLLERCONFIG
unset pc_initial_mapping
export -n sdl_controllerconfig 2>/dev/null || true
export PM_SCRIPTNAME="${PM_SCRIPTNAME:-${0##*/}}"

pc_write_log() {
 local log_dir=$1 phase=$2 rc=$3 out_file=${4:-} inner_log=${5:-}
 local target="$log_dir/log.txt"
 local model os_name mem_line lf latest_dir cand
 model=$(tr -d '\0\r\n' </proc/device-tree/model 2>/dev/null || true)
 os_name=$(grep -m1 '^PRETTY_NAME=' /etc/os-release /usr/lib/os-release 2>/dev/null | cut -d= -f2- | tr -d '"\r' || true)
 [[ -n $os_name ]] || os_name=$(grep -m1 '^NAME=' /etc/os-release /usr/lib/os-release 2>/dev/null | cut -d= -f2- | tr -d '"\r' || true)
 mem_line=$(awk '/^(MemTotal|MemAvailable|SwapTotal|SwapFree):/{printf "%s %s kB | ",$1,$2}' /proc/meminfo 2>/dev/null || true)
 {
  printf '=== PORTLANDIA LOG: %s ===\n' "${PM_SCRIPTNAME:-${0##*/}}"
  printf 'Fecha UTC: %s | Fase: %s | Salida: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || true)" "$phase" "$rc"
  printf 'Script: %s\nCarpeta: %s\n' "$0" "$log_dir"
  printf 'Sistema: %s | Modelo: %s | OS: %s | CFW: %s\n' "$(uname -srm 2>/dev/null || true)" "${model:-desconocido}" "${os_name:-desconocido}" "${CFW_NAME:-${PORTLANDIA_FIRMWARE:-auto}}"
  printf 'Entorno: DISPLAY=%s WAYLAND=%s VIDEO=%s AUDIO=%s UID=%s\n' "${DISPLAY:-}" "${WAYLAND_DISPLAY:-}" "${SDL_VIDEODRIVER:-auto}" "${SDL_AUDIODRIVER:-auto}" "$(id -u 2>/dev/null || true)"
  [[ -z $mem_line ]] || printf 'Memoria: %s\n' "$mem_line"
  if [[ -n $out_file && -s $out_file ]]; then
   printf '\n--- Salida lanzador ---\n'
   tail -n 120 "$out_file" 2>/dev/null || cat "$out_file" 2>/dev/null || true
  fi
  if [[ -n $inner_log && -s $inner_log ]]; then
   printf '\n--- Registro interno ---\n'
   tail -n 160 "$inner_log" 2>/dev/null || cat "$inner_log" 2>/dev/null || true
  fi
  for lf in \
   "$log_dir/reports/ports.log" "$log_dir/reports/latest.log" "$log_dir/reports/last-run.log" \
   "$log_dir/reports/instalacion.log" "$log_dir/reports/dependencias.log" \
   "$log_dir/launch.log" "$log_dir/game/launch.log" "$log_dir/installer.log" \
   "$log_dir/gpu.log" "$log_dir/last-run.log" "$log_dir/preparador.log" "$log_dir/runtime-check.log"; do
   if [[ -r $lf && -s $lf ]]; then
    printf '\n--- %s (ultimas 80 lineas) ---\n' "${lf#$log_dir/}"
    tail -n 80 "$lf" 2>/dev/null || true
   fi
  done
  if [[ -d $log_dir/reports ]]; then
   latest_dir=$(ls -1dt "$log_dir"/reports/run-* "$log_dir"/reports/compat-* "$log_dir"/reports/session-* "$log_dir"/reports/probe-* "$log_dir"/reports/firmware-* "$log_dir"/reports/setup-* 2>/dev/null | head -n 1 || true)
   if [[ -n $latest_dir && -d $latest_dir ]]; then
    for cand in launcher.log supervisor.log setup.log display.log dependencies.txt game.log; do
     if [[ -r $latest_dir/$cand && -s $latest_dir/$cand ]]; then
      printf '\n--- %s (ultimas 80 lineas) ---\n' "${latest_dir#$log_dir/}/$cand"
      tail -n 80 "$latest_dir/$cand" 2>/dev/null || true
     fi
    done
   fi
  fi
 } > "$target" 2>/dev/null || true
}

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P) || exit 2
script_real=$0
if command -v readlink >/dev/null 2>&1; then
 script_real=$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")
fi
real_dir=$(CDPATH= cd -- "$(dirname -- "$script_real")" && pwd -P 2>/dev/null || printf '%s' "$script_dir")
parent_dir=$(CDPATH= cd -- "$script_dir/.." && pwd -P 2>/dev/null || true)
grand_dir=$(CDPATH= cd -- "$script_dir/../.." && pwd -P 2>/dev/null || true)
pm_dir=
if [[ -n ${directory:-} ]]; then pm_dir="/${directory#/}"; fi
ports=$script_dir
root=
for base in \
 "$script_dir" "$real_dir" "$parent_dir" "$grand_dir" \
 "$pm_dir" "${HM_PORTS_DIR:-}" "${PORTS_DIR:-}" "${GAMEDIR:-}" "${TEMP_DATA_DIR:-}" "${EMU_DIR:-}" "${SDCARD_PATH:-}" "${ROM_DIR:-}" \
 /roms/ports /roms2/ports /opt/roms/ports \
 /userdata/roms/ports /storage/roms/ports /storage/roms2/ports \
 /mnt/union/ports /mnt/sdcard/ports /mnt/mmc/ports /mnt/usb/ports \
 /mnt/union/ROMS/Ports /mnt/sdcard/ROMS/Ports /mnt/mmc/ROMS/Ports /mnt/usb/ROMS/Ports \
 /mnt/mmc/Roms/PORTS /mnt/sdcard/Roms/PORTS /mnt/mmc/Roms/Ports /mnt/sdcard/Roms/Ports \
 /mnt/SDCARD/Data/ports /mnt/SDCARD/Roms/PORTS /mnt/SDCARD/Roms/Ports /mnt/SDCARD/Ports \
 "/mnt/SDCARD/Roms/PORTS (PORTS)" "/mnt/SDCARD/Roms/Ports (PORTS)" \
 "${HOME:-/tmp}/retrodeck/roms/portmaster" "${HOME:-/tmp}/Ports" "${HOME:-/tmp}/ports"; do
 [[ -n $base ]] || continue
 for candidate in \
  "$base/awakening" "$base/.ports/awakening" \
  "$base/ports/awakening" "$base/ports/.ports/awakening" \
  "$base/Ports/awakening" "$base/PORTS/awakening" \
  "$base/Roms/PORTS/awakening" "$base/Roms/Ports/awakening" \
  "$base/ROMS/Ports/awakening" "$base/ROMS/PORTS/awakening" \
  "$base/Data/ports/awakening" "$base/roms/ports/awakening" "$base/roms/portmaster/awakening"; do
  if [[ -r "$candidate/game-input.json" ]]; then root=$(CDPATH= cd -- "$candidate" && pwd -P); break 2; fi
 done
 if [[ ${base##*/} == "awakening" ]] && [[ -r "$base/game-input.json" ]]; then root=$(CDPATH= cd -- "$base" && pwd -P); break; fi
done
if [[ -z $root ]]; then
 msg='Falta la carpeta awakening y su lanzador en Ports.'
 printf '%s\n' "$msg" >&2
 _pc_miss=$(mktemp /tmp/portlandia-miss.XXXXXX 2>/dev/null || printf '/tmp/portlandia-miss-%s' "$$")
 printf '%s\n' "$msg" >"$_pc_miss" 2>/dev/null || true
 pc_write_log "$ports" CARPETA_FALTANTE 4 "$_pc_miss" ""
 rm -f -- "$_pc_miss" 2>/dev/null || true
 exit 4
fi
# Exclusive frontend handoff only for SSH testing on systemd RK3326 4.4 profiles.
if [[ -n ${SSH_CONNECTION:-${SSH_CLIENT:-}} && ${PORTLANDIA_FRONTEND_HELD:-0} != 1 && ${PORTLANDIA_SSH_FRONTEND:-auto} != 0 ]]; then
 case $(uname -r) in
  4.4.*)
   if [[ -c /dev/mali0 && -r /proc/device-tree/compatible ]] &&
      tr '\0' '\n' </proc/device-tree/compatible 2>/dev/null | grep -Fq 'rockchip,rk3326' &&
      command -v systemctl >/dev/null 2>&1 &&
      { [[ $(id -u) == 0 ]] || command -v sudo >/dev/null 2>&1; } &&
      [[ $(systemctl show emulationstation.service -p LoadState --value 2>/dev/null) == loaded ]]; then
    pc_lock_dir=/tmp
    [[ -d /dev/shm && -w /dev/shm ]] && pc_lock_dir=/dev/shm
    exec 11>"$pc_lock_dir/portlandia-ssh-frontend-$(id -u).lock"
    if command -v flock >/dev/null 2>&1; then
     pc_locked=0; pc_try=0
     while (( pc_try < 150 )); do
      if flock -n 11 2>/dev/null; then pc_locked=1; break; fi
      sleep 0.2 2>/dev/null || sleep 1
      pc_try=$(( pc_try + 1 ))
     done
     [[ $pc_locked == 1 ]] || { echo 'Otra prueba SSH sigue cerrando; espera a que termine.'; exit 9; }
    fi
    pc_frontend_previous=$(systemctl show emulationstation.service -p ActiveState --value 2>/dev/null || true)
    pc_frontend_child=
    pc_frontend_privileged(){ if [[ $(id -u) == 0 ]]; then "$@"; elif command -v sudo >/dev/null 2>&1; then sudo -n "$@"; else return 1; fi; }
    pc_frontend_restore(){
     local result=$? tick
     trap - EXIT HUP INT TERM
     if [[ -n $pc_frontend_child ]] && kill -0 "$pc_frontend_child" 2>/dev/null; then
      kill -TERM "$pc_frontend_child" 2>/dev/null || true
      for tick in {1..30}; do kill -0 "$pc_frontend_child" 2>/dev/null || break; sleep 0.1 2>/dev/null || sleep 1; done
      kill -KILL "$pc_frontend_child" 2>/dev/null || true
      wait "$pc_frontend_child" 2>/dev/null || true
     fi
     unset LD_PRELOAD LD_LIBRARY_PATH
     if [[ $pc_frontend_previous != inactive && $pc_frontend_previous != failed ]]; then
      pc_frontend_privileged systemctl start emulationstation.service || true
     fi
     exit "$result"
    }
    pc_frontend_privileged systemctl stop emulationstation.service || { echo 'No se pudo liberar la pantalla. Abre el juego desde Ports.'; exit 9; }
    if systemctl is-active --quiet emulationstation.service 2>/dev/null; then
     echo 'El frontend conserva la pantalla; prueba cancelada.'; exit 9
    fi
    trap pc_frontend_restore EXIT
    trap 'exit 143' HUP TERM
    trap 'exit 130' INT
    echo '[portcompat/frontend] exclusive SSH session; frontend restored on exit'
    PORTLANDIA_FRONTEND_HELD=1 bash "$script_dir/${0##*/}" "$@" &
    pc_frontend_child=$!
    if wait "$pc_frontend_child"; then pc_frontend_result=0; else pc_frontend_result=$?; fi
    pc_frontend_child=
    exit "$pc_frontend_result"
   fi
  ;;
 esac
fi

_pc_out=$(mktemp /tmp/portlandia-out.XXXXXX 2>/dev/null || printf '/tmp/portlandia-out-%s' "$$")
_pc_inner=$(mktemp /tmp/portlandia-inner.XXXXXX 2>/dev/null || printf '/tmp/portlandia-inner-%s' "$$")
_pc_child=
rm -f -- "$root/log.txt" 2>/dev/null || true
_pc_sig() {
 if [[ -n $_pc_child ]] && kill -0 "$_pc_child" 2>/dev/null; then
  kill -TERM "$_pc_child" 2>/dev/null || true
  wait "$_pc_child" 2>/dev/null || true
 fi
}
trap '_pc_sig; exit 143' TERM HUP
trap '_pc_sig; exit 130' INT

rc=0
bash "$root/setup/start.sh" "$root" >"$_pc_out" 2>&1 &
_pc_child=$!
wait "$_pc_child" || rc=$?
_pc_child=
if (( rc != 0 )); then
 if [[ -t 1 && -s $_pc_out ]]; then cat "$_pc_out"; fi
 pc_write_log "$root" PREPARADOR "$rc" "$_pc_out" ""
 rm -f -- "$_pc_out" "$_pc_inner" 2>/dev/null || true
 exit "$rc"
fi
: >"$_pc_out" 2>/dev/null || true
bash "$root/launch.sh" "$@" >"$_pc_out" 2>&1 &
_pc_child=$!
wait "$_pc_child" || rc=$?
_pc_child=
if [[ -t 1 && -s $_pc_out ]]; then cat "$_pc_out"; fi
if [[ -s $root/log.txt ]]; then cp -f -- "$root/log.txt" "$_pc_inner" 2>/dev/null || true; fi
pc_write_log "$root" LANZADOR "$rc" "$_pc_out" "$_pc_inner"
rm -f -- "$_pc_out" "$_pc_inner" 2>/dev/null || true
exit "$rc"
