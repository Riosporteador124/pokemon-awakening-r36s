#!/bin/bash
set -u
root=$1
unset LD_PRELOAD LD_LIBRARY_PATH PYTHONPATH PYTHONHOME
if [[ -d /opt/python/bin && ":$PATH:" != *":/opt/python/bin:"* ]]; then export PATH="/opt/python/bin:$PATH"; fi
title=$(cat "$root/setup/title.txt")
cd -- "$root" || exit 2
if command -v python3 >/dev/null 2>&1 && python3 -B ./prepare_rgss.py --check >/dev/null 2>&1; then exit 0; fi
setup="$root/setup"
source "$setup/portcompat.sh"
exec 8>/tmp/ports-android-setup.lock
portcompat_lock 8 0 || exit 3
exec 9>/tmp/ports-android-display.lock
portcompat_lock 9 10 || exit 3
mkdir -p reports || exit 2
ui=$(mktemp -d "$(portcompat_tmp_dir)/rgss-setup.XXXXXX") || exit 2
export DANI_PREP_STATUS="$ui/status"
printf '1\nPREPARANDO DATOS\nVERIFICANDO LOS ARCHIVOS\n0\n' >"$DANI_PREP_STATUS"
child=
names='libMali.so libmali.so libEGL.so libEGL.so.1 libGLESv2.so libGLESv2.so.2 libgbm.so libgbm.so.1'
finish(){
 status=$?; trap - EXIT INT TERM HUP
 if [[ -n $child ]] && kill -0 "$child" 2>/dev/null; then kill -TERM "$child" 2>/dev/null || true; wait "$child" 2>/dev/null || true; fi
 for name in $names status status.writing; do rm -f -- "$ui/$name"; done
 rmdir -- "$ui" 2>/dev/null || true
 exit "$status"
}
trap finish EXIT
trap 'exit 143' INT TERM HUP
portcompat_detect
portcompat_load_control Y
portcompat_controls "$root/controls/gamecontrollerdb.txt"
portcompat_before_exec "$setup/progress" || true
if ! command -v python3 >/dev/null 2>&1; then
 echo 'Falta Python 3 para preparar los datos.' >preparador.log
 exit 2
fi
python3 -B ./prepare_rgss.py >preparador.log 2>&1 &
child=$!
if [[ $(uname -m) != aarch64 ]]; then
 wait "$child"; result=$?; child=
 exit "$result"
fi
private=0
if portcompat_is_r36_validated && [[ -r $setup/graphics/libMali.so && -x $setup/runtime/ld-linux-aarch64.so.1 ]]; then
 private=1
fi
if [[ $private == 1 ]]; then
 for name in $names; do ln -s "$setup/graphics/libMali.so" "$ui/$name" || exit 2; done
 SDL_VIDEO_EGL_DRIVER="$setup/graphics/libMali.so" SDL_VIDEO_GL_DRIVER="$setup/graphics/libMali.so" \
 SDL_VIDEODRIVER=kmsdrm SDL_AUDIODRIVER=alsa \
 "$setup/runtime/ld-linux-aarch64.so.1" --library-path "$ui:$setup/runtime/lib" \
 "$setup/progress" "$DANI_PREP_STATUS" "$child" "$title" >reports/installer-display.log 2>&1
 result=$?
else
 portcompat_apply_backends
 "$setup/progress" "$DANI_PREP_STATUS" "$child" "$title" >reports/installer-display.log 2>&1
 result=$?
fi
if [[ $result != 0 ]]; then exit "$result"; fi
wait "$child"; result=$?; child=
exit "$result"
