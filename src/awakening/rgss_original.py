"""Prepare original Windows RPG Maker data, keeping adapter hooks separate."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import zipfile
import zlib
from rgss_source import Source, discover, safe_name


def file_identity(path):
    info = path.stat()
    return [info.st_size, info.st_mtime_ns]


def write_state(path, state):
    pending = path.with_suffix('.writing')
    with pending.open('w', encoding='utf8') as stream:
        json.dump(state, stream)
        stream.flush()
        os.fsync(stream.fileno())
    pending.replace(path)


def expected_recipe_files(recipe):
    names = set(recipe['files']) | set(recipe.get('audio', {})) | set(recipe.get('copies', {}))
    names.update(('Data/Scripts.rxdata', 'resources.zip', 'soundfont.sf2'))
    names.update(name for bank in recipe.get('banks', []) for name in (bank['bank'], bank['index']))
    return names


def try_install(root, spec, source_path=None, check_only=False):
    from prepare_rgss import report_progress
    recipe_path = root / 'original-input.json'
    if not recipe_path.is_file():
        return False
    recipe_data = recipe_path.read_bytes()
    recipe = json.loads(recipe_data)
    revision = hashlib.sha256(recipe_data).hexdigest()
    expected_names = expected_recipe_files(recipe)
    state_path = root / '.windows-install.json'
    try:
        state = json.loads(state_path.read_text(encoding='utf8'))
    except (ValueError, OSError):
        state = {}
    game = root / 'game'
    source_changed = False
    if state.get('source_watch'):
        path, identity = state['source_watch']
        source_changed = Path(path).exists() and file_identity(Path(path)) != identity
    if state.get('complete') and state.get('revision') == revision and not source_changed and set(state.get('files', {})) == expected_names:
        try:
            if all(file_identity(game / n) == value for n, value in state['files'].items()):
                if (root / '.original-unpacked').exists():
                    if check_only:
                        raise ValueError('Falta finalizar la limpieza de la extracción original.')
                    from rgss_archive import cleanup
                    report_progress(99,'FINALIZANDO INSTALACION','LIBERANDO EL ESPACIO TEMPORAL')
                    cleanup(root)
                return True
        except OSError:
            pass
    if (source_path is None and not source_changed and (root / 'prepared-windows.json').is_file()
            and not (root / '.original-unpacked').exists()):
        from rgss_portable_state import restore_manifest
        if restore_manifest(root, revision, expected_names):
            report_progress(100, 'DATOS VERIFICADOS', spec['title'], 1)
            return True
    selected = discover(root, source_path)
    if selected is None:
        if state.get('revision') == revision:
            raise ValueError('Faltan datos preparados de ' + spec['title'] + '. Vuelve a colocar sus archivos originales en gamedata.')
        return False
    if check_only:
        if selected.is_dir():
            names = {p.name.casefold() for p in selected.iterdir()}
            looks_original = 'graphics' in names or 'game.rgssad' in names
        elif selected.suffix.casefold() in ('.rar','.7z'):
            looks_original = True
        else:
            with zipfile.ZipFile(selected) as check:
                names = [n.replace('\\','/').casefold() for n in check.namelist()]
            looks_original = any('/graphics/' in '/' + n or n.endswith('/game.rgssad') or n == 'game.rgssad' for n in names)
        if looks_original:
            raise ValueError('Los datos originales de ' + spec['title'] + ' están pendientes de preparar.')
        return False
    report_progress(1, 'LEYENDO DATOS ORIGINALES', recipe['edition'])
    original = Source(selected, root)
    try:
        if not any(key.casefold().startswith('graphics/') for key in original.files):
            return False
        report_progress(3, 'COMPROBANDO DATOS ORIGINALES', recipe['edition'])
        # A wrong game's scripts must be rejected before writing any resources.
        scripts = original.read('Data/Scripts.rxdata')
        script_rule = recipe['scripts']
        if script_rule.get('source_sha256'):
            if hashlib.sha256(scripts).hexdigest() != script_rule['source_sha256']:
                raise ValueError('La edición de Scripts.rxdata no corresponde a ' + recipe['edition'])
            from iberia_original import patch_scripts
            scripts = patch_scripts(scripts, (root / script_rule['delta']).read_bytes(), script_rule['target_sha256'])
        else:
            from rgss_scripts import transform
            scripts = transform(scripts, script_rule, root)
        expected_files = recipe['files']
        graphics = recipe['graphics']
        audio = recipe.get('audio', {})
        if game.is_symlink():
            raise ValueError('La carpeta del juego no puede ser un enlace.')
        game.mkdir(exist_ok=True)
        previous = state.get('files', {}) if state.get('revision') == revision else {}
        watch = selected if selected.is_file() else original.files.get(original.resolve('Data/Scripts.rxdata'))
        if not isinstance(watch, Path) and selected.is_dir() and (selected / 'Game.rgssad').is_file():
            watch = selected / 'Game.rgssad'
        state = {'revision': revision, 'complete': False, 'files': previous,
                 'source_watch': [str(watch.resolve()), file_identity(watch)] if isinstance(watch, Path) else None}
        def destination(name):
            safe_name(name)
            path = game / name
            if os.path.commonpath([str(game.resolve()), str(path.resolve())]) != str(game.resolve()):
                raise ValueError('Ruta de destino no segura: ' + name)
            return path
        def valid(name):
            try:
                return previous.get(name) == file_identity(destination(name))
            except OSError:
                return False
        need_bytes = sum(entry[0] for name, entry in expected_files.items() if not valid(name))
        need_bytes += sum(spec['files'][name][0] for name in audio if not valid(name))
        need_bytes += sum(spec['files'][name][0] for bank in recipe.get('banks', []) for name in (bank['bank'],bank['index']) if not valid(name))
        if not valid('resources.zip'):
            pending_graphics = game / 'resources.zip.preparando'
            need_bytes += max(0, sum(entry[0] for entry in graphics.values()) - (pending_graphics.stat().st_size if pending_graphics.is_file() else 0))
        if shutil.disk_usage(root).free < need_bytes + 16*1024*1024:
            raise ValueError('No hay espacio suficiente para preparar los datos originales de ' + spec['title'])
        def publish(name, data):
            path = destination(name)
            path.parent.mkdir(parents=True, exist_ok=True)
            pending = path.with_name(path.name + '.preparando')
            if pending.is_symlink():
                raise ValueError('El destino temporal es un enlace.')
            with pending.open('wb') as stream:
                stream.write(data)
                stream.flush()
                os.fsync(stream.fileno())
            pending.replace(path)
            state['files'][name] = file_identity(path)
        if not valid('Data/Scripts.rxdata'):
            publish('Data/Scripts.rxdata', scripts)
        for name, adapter_source in recipe.get('copies', {}).items():
            if not valid(name):
                safe_name(adapter_source)
                publish(name, (root / adapter_source).read_bytes())
        write_state(state_path, state)
        for i, (name, identity) in enumerate(expected_files.items(), 1):
            if not valid(name):
                alternate = None
                if not original.resolve(name) and name.casefold().startswith('audio/') and name.casefold().endswith('.wav'):
                    alternate = next((name[:-4]+ext for ext in ('.mp3','.MP3') if original.resolve(name[:-4]+ext)), None)
                if alternate:
                    from rgss_audio import decode
                    path = destination(name)
                    path.parent.mkdir(parents=True, exist_ok=True)
                    pending = path.with_name(path.name + '.preparando')
                    if pending.is_symlink():
                        raise ValueError('El destino temporal de audio es un enlace.')
                    with original.local(alternate) as local:
                        decode(local, pending, root)
                    pending.replace(path)
                    state['files'][name] = file_identity(path)
                else:
                    data = original.read(name)
                    if [len(data), zlib.crc32(data)] != identity:
                        raise ValueError('Archivo original incompatible con ' + recipe['edition'] + ': ' + name)
                    publish(name, data)
            if i % 64 == 0:
                write_state(state_path, state)
                report_progress(3 + 37*i//max(1,len(expected_files)), 'PREPARANDO DATOS Y FUENTES', str(i)+' / '+str(len(expected_files)))
        if not valid('resources.zip'):
            pending = game / 'resources.zip.preparando'
            if pending.is_symlink():
                raise ValueError('El archivo temporal de imágenes es un enlace.')
            try:
                with zipfile.ZipFile(pending) as prior:
                    completed = {v.filename: [v.file_size, v.CRC] for v in prior.infolist()}
            except (OSError, zipfile.BadZipFile):
                completed = {}
                pending.unlink(missing_ok=True)
            with zipfile.ZipFile(pending, 'a', zipfile.ZIP_STORED, allowZip64=True) as output:
                for i, (name, identity) in enumerate(graphics.items(), 1):
                    if completed.get(name) != identity:
                        if name in completed:
                            raise ValueError('Imagen temporal dañada; retira resources.zip.preparando: ' + name)
                        data = original.read(name)
                        if [len(data), zlib.crc32(data)] != identity:
                            raise ValueError('Imagen de otra edición o dañada: ' + name)
                        output.writestr(name, data)
                    if i % 128 == 0:
                        report_progress(40 + 35*i//max(1,len(graphics)), 'PREPARANDO GRAFICOS', str(i)+' / '+str(len(graphics)))
            with zipfile.ZipFile(pending) as check:
                if check.testzip() is not None:
                    raise ValueError('No se pudo verificar la preparación de imágenes.')
            pending.replace(game / 'resources.zip')
            state['files']['resources.zip'] = file_identity(game / 'resources.zip')
            write_state(state_path, state)
        for i, rule in enumerate(recipe.get('banks', []), 1):
            if not valid(rule['bank']) or not valid(rule['index']):
                from rgss_banks import build
                destination(rule['bank']); destination(rule['index'])
                build(original, rule, game)
                for name in (rule['bank'],rule['index']):
                    state['files'][name] = file_identity(game / name)
                write_state(state_path, state)
            report_progress(75 + 8*i//len(recipe['banks']), 'PREPARANDO CACHE DE MAPAS', str(i)+' / '+str(len(recipe['banks'])))
        for i, (target, source_name) in enumerate(audio.items(), 1):
            if not valid(target):
                from rgss_audio import decode
                path = destination(target)
                path.parent.mkdir(parents=True, exist_ok=True)
                pending = path.with_name(path.name + '.preparando')
                if pending.is_symlink():
                    raise ValueError('El audio temporal es un enlace.')
                with original.local(source_name) as local:
                    decode(local, pending, root)
                pending.replace(path)
                state['files'][target] = file_identity(path)
                write_state(state_path, state)
            report_progress(75 + 24*i//max(1,len(audio)), 'PREPARANDO SONIDO', str(i)+' / '+str(len(audio)))
        if not valid('soundfont.sf2'):
            if original.resolve('soundfont.sf2'):
                publish('soundfont.sf2', original.read('soundfont.sf2'))
            else:
                publish('soundfont.sf2', (root / 'runtime/soundfont.sf2').read_bytes())
        state['complete'] = True
        write_state(state_path, state)
        report_progress(99,'FINALIZANDO INSTALACION','LIBERANDO EL ESPACIO TEMPORAL')
        original.complete()
        report_progress(100, 'INSTALACION COMPLETA', spec['title'], 1)
        print(spec['title'] + ': datos originales preparados; no se necesita un port anterior.', flush=True)
        return True
    finally:
        original.close()
