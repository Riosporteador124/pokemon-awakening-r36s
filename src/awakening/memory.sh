#!/bin/bash
# Per-launch LZ4 ZRAM reserve (768 MiB) with page-cluster=0 and exact restore.
# Respects existing firmware swap >= 256 MiB and PORTLANDIA_MEMORY=0.
pokemon_memory_priv(){
 if [[ $(id -u) == 0 ]];then "$@";elif command -v sudo >/dev/null 2>&1;then sudo -n "$@";else return 1;fi
}
pokemon_memory_set(){
 printf '%s\n' "$2" | pokemon_memory_priv tee "$1" >/dev/null 2>&1
}
pokemon_memory_tool(){
 local tool=$1 candidate;shift
 for candidate in "/usr/sbin/$tool" "/sbin/$tool" "/usr/bin/$tool" "/bin/$tool";do
  if [[ -x $candidate ]];then pokemon_memory_priv "$candidate" "$@";return $?;fi
 done
 for candidate in /usr/bin/busybox /bin/busybox;do
  if [[ -x $candidate ]];then pokemon_memory_priv "$candidate" "$tool" "$@";return $?;fi
 done
 return 127
}
AWAKENING_OWNS_ZRAM=0
AWAKENING_OLD_SWAPPINESS=
AWAKENING_OLD_CLUSTER=
awakening_memory_start() {
 local size total swap alg algorithms
 case ${PORTLANDIA_MEMORY:-auto} in
  0|off) return 0;;
  auto) [[ $(uname -r) == 4.4.* ]] && tr '\0' '\n' </proc/device-tree/compatible 2>/dev/null | grep -Fq 'rockchip,rk3326' || return 0;;
  1|on) ;;
  *) return 2;;
 esac
 [ -r /sys/block/zram0/disksize ] || return 0
 total=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
 swap=$(awk '/^SwapTotal:/ {print $2}' /proc/meminfo)
 [ "${total:-0}" -gt 0 ] && [ "$total" -le 2097152 ] || return 0
 if [ "${swap:-0}" -ge 262144 ]; then
  echo '[awakening/memory] firmware swap active; preserving configuration'
  return 0
 fi
 exec 12>/tmp/pokemon-awakening-zram.lock || return 0
 if command -v flock >/dev/null 2>&1; then flock -n 12 2>/dev/null || return 0; fi
 size=$(cat /sys/block/zram0/disksize)
 [ "$size" = 0 ] || return 0
 grep -q '^/dev/zram0 ' /proc/swaps && return 0
 grep -q '^/dev/zram0 ' /proc/mounts && return 0
 algorithms=$(cat /sys/block/zram0/comp_algorithm 2>/dev/null || true)
 alg=
 for cand in lz4 lzo deflate; do
  if grep -qw "$cand" <<<"$algorithms"; then alg=$cand; break; fi
 done
 [ -z "$alg" ] || pokemon_memory_set /sys/block/zram0/comp_algorithm "$alg" || true
 pokemon_memory_set /sys/block/zram0/disksize 805306368 || return 0
 if pokemon_memory_tool mkswap /dev/zram0 >/dev/null 2>&1 && pokemon_memory_tool swapon -p 100 /dev/zram0; then
  AWAKENING_OWNS_ZRAM=1
  AWAKENING_OLD_SWAPPINESS=$(cat /proc/sys/vm/swappiness 2>/dev/null || true)
  AWAKENING_OLD_CLUSTER=$(cat /proc/sys/vm/page-cluster 2>/dev/null || true)
  pokemon_memory_set /proc/sys/vm/swappiness 100 || true
  pokemon_memory_set /proc/sys/vm/page-cluster 0 || true
  echo "[awakening/memory] 768 MiB logical zram active (alg=${alg:-default}, page-cluster=0)"
 else
  pokemon_memory_set /sys/block/zram0/reset 1 || true
 fi
 return 0
}
awakening_memory_stop() {
 if [ "${AWAKENING_OWNS_ZRAM}" = 1 ]; then
  if pokemon_memory_tool swapoff /dev/zram0; then
   pokemon_memory_set /sys/block/zram0/reset 1 || true
  fi
  if [[ -n ${AWAKENING_OLD_SWAPPINESS} && ${AWAKENING_OLD_SWAPPINESS} =~ ^[0-9]+$ ]]; then
   pokemon_memory_set /proc/sys/vm/swappiness "${AWAKENING_OLD_SWAPPINESS}" || true
  fi
  if [[ -n ${AWAKENING_OLD_CLUSTER} && ${AWAKENING_OLD_CLUSTER} =~ ^[0-9]+$ ]]; then
   pokemon_memory_set /proc/sys/vm/page-cluster "${AWAKENING_OLD_CLUSTER}" || true
  fi
  AWAKENING_OWNS_ZRAM=0
 fi
 exec 12>&-
}
