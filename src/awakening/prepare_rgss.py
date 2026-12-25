"""Install the data from the matching original RPG Maker port ZIP."""
import json
import hashlib
import os
from pathlib import Path, PurePosixPath
import shutil
import sys
import zipfile
import contextlib
from cleanup_sources import rgss_install
import zlib


def report_progress(percent, title, detail='', complete=0):
    if complete > 0 and os.environ.get('DANI_DEFER_INSTALL_SUCCESS')=='1':
        percent=99;complete=0
    status = os.environ.get('DANI_PREP_STATUS')
    if status:
        pending = Path(status + '.writing')
        pending.write_text(str(int(percent)) + '\n' + title + '\n' + detail + '\n' + str(complete) + '\n', encoding='utf-8')
        pending.replace(status)


def install(root, source=None, check_only=False):
    manifest = (root / 'game-input.json').read_bytes()
    spec = json.loads(manifest)
    if spec.get('original_input') and (root / '.original-install.json').is_file():
        try:
            original_state = json.loads((root / '.original-install.json').read_text(encoding='utf8'))
            if set(original_state.get('files', {})) == set(spec['files']):
                from iberia_original import install_original
                install_original(root, spec, True, source if source and source.is_dir() else None)
                return
        except (ValueError, OSError):
            pass
    if (root / 'original-input.json').is_file():
        try:
            previous = json.loads((root / '.game-install.json').read_text(encoding='utf8'))
            revisions = [hashlib.sha256(manifest).hexdigest(), spec.get('prepared_revision'), *spec.get('compatible_prepared_revisions', [])]
            if previous.get('revision') in revisions and all(
                previous.get('files', {}).get(name) == [path.stat().st_size, path.stat().st_mtime_ns] and path.stat().st_size == entry[0]
                for name, entry in spec['files'].items() for path in [root / 'game' / name]):
                return
        except (ValueError, OSError):
            pass
        from rgss_original import try_install
        if try_install(root, spec, source, check_only):
            return
    if spec.get('original_input') and (source is None or source.is_dir()):
        original = (source if source is not None else root / 'gamedata') / 'Game.rgssad'
        if original.is_file() or (root / '.original-install.json').is_file():
            from iberia_original import install_original
            return install_original(root, spec, check_only, source)
    state = root / '.game-install.json'
    try:
        cached = json.loads(state.read_text(encoding='utf-8'))
    except (OSError, ValueError):
        cached = {}
    revision = hashlib.sha256(manifest).hexdigest()
    compatible = [revision, spec.get('prepared_revision'), *spec.get('compatible_prepared_revisions', [])]
    installed = cached.get('files', {}) if cached.get('revision') in compatible else {}
    game = root / 'game'
    if game.is_symlink():
        raise ValueError('La carpeta de datos es un enlace.')
    game.mkdir(exist_ok=True)
    remaining = {}
    for name, entry in spec['files'].items():
        path = PurePosixPath(name)
        target = game.joinpath(*path.parts)
        if path.is_absolute() or '..' in path.parts or os.path.commonpath([str(game.resolve()),str(target.resolve())])!=str(game.resolve()):
            raise ValueError('Ruta no segura: ' + name)
        try:
            found = target.stat()
            if installed.get(name) == [found.st_size, found.st_mtime_ns] and found.st_size == entry[0]:
                continue
        except FileNotFoundError:
            pass
        remaining[name] = target
    if not remaining:
        return
    if check_only:
        raise ValueError('Faltan los datos de ' + spec['title'])
    if (game / 'Game.ini').is_file():
        for name, target in list(remaining.items()):
            if not target.is_file() or target.stat().st_size != spec['files'][name][0]: continue
            checksum = 0
            with target.open('rb') as stream:
                for block in iter(lambda:stream.read(1024*1024),b''): checksum = zlib.crc32(block, checksum)
            if checksum == spec['files'][name][1]:
                found = target.stat()
                installed[name] = [found.st_size, found.st_mtime_ns]
                del remaining[name]
        if not remaining:
            pending = state.with_suffix('.tmp')
            pending.write_text(json.dumps({'revision': revision, 'files': installed}), encoding='utf-8')
            pending.replace(state)
            report_progress(100, 'DATOS VERIFICADOS', spec['title'], 1)
            return
    if source is None:
        directory = root / 'gamedata'
        folders = [directory, directory / 'game', directory / spec['folder'] / 'game']
        prepared = next((p for p in folders if (p / 'Game.ini').is_file() and (p / 'resources.zip').is_file()), None)
        def zip_inputs(path):
            return sorted(p for p in path.iterdir() if p.is_file() and p.suffix.lower() == '.zip') if path.is_dir() else []
        candidates = [prepared] if prepared else (zip_inputs(directory) or zip_inputs(root / 'entrada'))
    else:
        candidates = [source]
    if len(candidates) != 1:
        raise ValueError('No se encontraron los datos de ' + spec['title'] + '. Coloca su carpeta original o su ZIP en gamedata y consulta VERSION REQUERIDA.txt para la edición compatible.')
    source_directory = candidates[0] if candidates[0].is_dir() else None
    with (contextlib.nullcontext(None) if source_directory else zipfile.ZipFile(candidates[0])) as archive:
        infos = {}
        for info in archive.infolist() if archive else []:
            if info.filename in infos:
                raise ValueError('Entrada ZIP duplicada: ' + info.filename)
            infos[info.filename] = info
        prefix = next((p for p in (spec['folder'] + '/game/', 'game/', '')
                       if all(p + n in infos and
                              [infos[p+n].file_size, infos[p+n].CRC] == entry and
                              infos[p+n].external_attr >> 16 & 0o170000 != 0o120000
                               for n, entry in spec['files'].items())), None) if archive else ''
        if prefix is None:
            raise ValueError('Los datos no coinciden con la revisión de ' + spec['title'] + '.')
        total = sum(spec['files'][name][0] for name in remaining)
        growth = sum(max(0, spec['files'][name][0] -
                         (dest.stat().st_size if dest.is_file() else 0)) for name, dest in remaining.items())
        largest = max(spec['files'][name][0] for name in remaining)
        if shutil.disk_usage(root).free < growth + largest:
            raise ValueError('Falta espacio para extraer y verificar los datos.')

        def checkpoint():
            pending = state.with_suffix('.tmp')
            with pending.open('w', encoding='utf-8') as output:
                json.dump({'revision': revision, 'files': installed}, output)
                output.flush()
                os.fsync(output.fileno())
            pending.replace(state)

        completed = 0
        try:
            for count, (name, dest) in enumerate(remaining.items(), 1):
                dest.parent.mkdir(parents=True, exist_ok=True)
                pending = dest.with_name(dest.name + '.preparando')
                if pending.is_symlink():
                    raise ValueError('El destino temporal es un enlace.')
                local = source_directory / name if source_directory else None
                if local and (local.is_symlink() or os.path.commonpath([str(source_directory.resolve()), str(local.resolve())]) != str(source_directory.resolve())):
                    raise ValueError('Ruta de entrada no segura: ' + name)
                checksum = 0
                with (local.open('rb') if local else archive.open(infos[prefix+name])) as src, pending.open('wb') as dst:
                    for block in iter(lambda:src.read(1024*1024), b''):
                        dst.write(block)
                        checksum = zlib.crc32(block, checksum)
                    dst.flush()
                    os.fsync(dst.fileno())
                if [pending.stat().st_size, checksum] != spec['files'][name]:
                    raise ValueError('Los datos no coinciden con esta revisión: ' + name)
                pending.replace(dest)
                written = dest.stat()
                installed[name] = [written.st_size, written.st_mtime_ns]
                completed += written.st_size
                if count == 1 or count % 64 == 0 or written.st_size >= 64*1024*1024:
                    checkpoint()
                    report_progress(completed * 100 // max(1,total), 'PREPARANDO ' + spec['title'].upper(),
                                    str(count) + ' DE ' + str(len(remaining)) + ' ARCHIVOS')
                    print(f'Preparando {spec["title"]}: {completed * 100 // max(1,total)} %', flush=True)
        finally:
            checkpoint()
    print('Datos preparados y verificados.', flush=True)
    report_progress(100, 'INSTALACION COMPLETA', spec['title'], 1)


if __name__ == '__main__':
    import signal
    if os.name != 'nt':
        def cancel(signum, frame):
            raise KeyboardInterrupt
        signal.signal(signal.SIGTERM, cancel)
    try:
        check_only = '--check' in sys.argv[1:]
        arguments = [item for item in sys.argv[1:] if item != '--check']
        rgss_install(Path(__file__).resolve().parent, Path(arguments[0]) if arguments else None, check_only, install, report_progress)
    except KeyboardInterrupt:
        sys.exit(125)
    except (OSError, ValueError, zipfile.BadZipFile) as error:
        report_progress(0, 'NO SE PUDO INSTALAR', str(error), -1)
        sys.exit(str(error))
