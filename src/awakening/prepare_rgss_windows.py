"""Run the existing RGSS data preparer from a Windows CMD."""

import argparse
import json
import msvcrt
import os
from pathlib import Path
import sys
import zipfile

ROOT = Path(__file__).resolve().parent
TOOLS = ROOT / "tools" / "windows"

# Embedded Python keeps a fixed module search path.
sys.path.insert(0, str(ROOT))
import prepare_rgss
from rgss_portable_state import create_manifest


def show_progress(percent, title, detail="", complete=0):
    description = f" | {detail}" if detail else ""
    print(f"{percent:3d}%  {title}{description}", flush=True)


def main():
    parser = argparse.ArgumentParser(description="Prepara datos RPG Maker en Windows para Ports.")
    parser.add_argument("source", nargs="?", type=Path, help="Carpeta, ZIP, RAR o 7z de la edición original")
    parser.add_argument("--check", action="store_true", help="Comprueba los datos preparados")
    parser.add_argument("--no-pause", action="store_true", help=argparse.SUPPRESS)
    options = parser.parse_args()

    with (ROOT / ".windows-prepare.lock").open("a+b") as lock:
        try:
            msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
        except OSError:
            raise ValueError("Ya hay otra preparación abierta para este adaptador.") from None

        for name, executable in (("DANI_7ZIP", "7zip/7z.exe"), ("DANI_FFMPEG", "ffmpeg/ffmpeg.exe")):
            tool = TOOLS / executable
            if tool.is_file():
                os.environ[name] = str(tool)

        prepare_rgss.report_progress = show_progress
        if not options.check:
            print("Preparando los datos de gamedata. Ctrl+C cancela. Vuelve a abrir el CMD para continuar.")

        prepare_rgss.install(ROOT, options.source, options.check)
        if not options.check:
            prepare_rgss.install(ROOT, None, True)
            print("Verificando los datos para copiarlos a la microSD...", flush=True)
            create_manifest(ROOT)

        title = json.loads((ROOT / "game-input.json").read_bytes())["title"]
        print(f"{title}: datos preparados y verificados.")
        if not options.check:
            print("Copia el lanzador .sh y la carpeta completa del port a Ports.")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        print("\nPreparación cancelada. Vuelve a abrir el CMD para reanudar.", file=sys.stderr)
        sys.exit(125)
    except (OSError, ValueError, zipfile.BadZipFile) as error:
        print(f"Preparación pendiente. {error}", file=sys.stderr)
        sys.exit(1)
