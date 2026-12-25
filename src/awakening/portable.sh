#!/bin/bash
# Private userspace; only kernel-matched graphics/GBM come from the console.
POKEMON_LOADER="$PORT_DIR/runtime/ld-linux-armhf.so.3"
POKEMON_LIBRARY_PATH="$PORT_DIR/runtime:/usr/local/lib/arm-linux-gnueabihf:/usr/lib/arm-linux-gnueabihf:/lib/arm-linux-gnueabihf:/usr/lib32:/lib32:/usr/lib:/lib"
pokemon_portable_prepare() {
 local line key value report
 report="$PORT_DIR/runtime-check.log"
 if ! env -u LD_PRELOAD -u LD_LIBRARY_PATH "$POKEMON_LOADER" --library-path "$POKEMON_LIBRARY_PATH" --list "$PORT_DIR/runtime/mkxp-z" >"$report" 2>&1; then
  echo '[pokemon/runtime] El kernel no ejecuta ARM32 o falta un archivo del runtime privado.'
  cat "$report";return 8
 fi
 if ! env -u LD_PRELOAD -u LD_LIBRARY_PATH "$POKEMON_LOADER" --library-path "$POKEMON_LIBRARY_PATH" "$PORT_DIR/runtime/check-runtime" >"$PORT_DIR/driver-selection.txt" 2>>"$report"; then
  echo '[pokemon/runtime] El firmware necesita controladores gráficos ARM32 compatibles. Consulta runtime-check.log.'
  cat "$report";return 9
 fi
 while IFS=$'\t' read -r key value; do
  if [ "$key" = SDL_VIDEO_EGL_DRIVER ]; then
   export SDL_VIDEO_EGL_DRIVER="$value"
  elif [ "$key" = SDL_VIDEO_GL_DRIVER ]; then
   export SDL_VIDEO_GL_DRIVER="$value"
  fi
 done <"$PORT_DIR/driver-selection.txt"
 # Keep the CFW's controller mappings and selected audio/video backends.
 source "$PORT_DIR/setup/portcompat.sh"
 portcompat_detect
 portcompat_controls "$PORT_DIR/controls/gamecontrollerdb.txt" "$PORT_DIR/userdata/controller.txt"
 if portcompat_is_r36_validated;then
  export SDL_VIDEODRIVER="${SDL_VIDEODRIVER:-kmsdrm}" SDL_AUDIODRIVER="${SDL_AUDIODRIVER:-alsa}"
  export ALSOFT_DRIVERS="${ALSOFT_DRIVERS:-alsa}"
  export ALSA_CONFIG_DIR="${ALSA_CONFIG_DIR:-$PORT_DIR/runtime/alsa}"
  export ALSA_CONFIG_PATH="${ALSA_CONFIG_PATH:-$ALSA_CONFIG_DIR/alsa.conf}"
 else
  portcompat_apply_backends
 fi
 portcompat_before_exec "$PORT_DIR/runtime/mkxp-z" || true
 echo '[pokemon/runtime] Bibliotecas privadas y mandos locales; controlador gráfico del firmware.'
}
pokemon_portable_run() {
 local preload=
 [ ! -r "$PORT_DIR/runtime/libfrontera_gles.so" ] || preload="$PORT_DIR/runtime/libfrontera_gles.so"
 exec env LD_LIBRARY_PATH="$POKEMON_LIBRARY_PATH" LD_PRELOAD="$preload" "$POKEMON_LOADER" --library-path "$POKEMON_LIBRARY_PATH" "$PORT_DIR/runtime/mkxp-z"
}
