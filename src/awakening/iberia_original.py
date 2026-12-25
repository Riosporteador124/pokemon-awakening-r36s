"""Prepare the verified Iberia XP archive with the port's existing script delta."""
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import shutil
import struct
import sys
import zipfile
import zlib


def sha_file(path):
    checksum = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(4 * 1024 * 1024), b''): checksum.update(block)
    return checksum.hexdigest()


def save_state(path, value):
    pending = path.with_suffix('.writing')
    with pending.open('w', encoding='utf-8') as stream:
        json.dump(value, stream)
        stream.flush()
        os.fsync(stream.fileno())
    pending.replace(path)


def archive_index(path):
    # RGSSAD version 1, as consumed by RPG Maker XP and mkxp's archive reader.
    # Metadata advances its rolling key independently of each member's bytes.
    key = 0xdeadcafe
    result = {}
    limit = path.stat().st_size
    with path.open('rb') as stream:
        if stream.read(8) != b'RGSSAD\x00\x01':
            raise ValueError('Esta revisión necesita el archivo Game.rgssad de RPG Maker XP.')
        while stream.tell() < limit:
            encoded = stream.read(4)
            if len(encoded) != 4: raise ValueError('Cabecera RGSSAD incompleta.')
            length = struct.unpack('<I', encoded)[0] ^ key
            key = (key * 7 + 3) & 0xffffffff
            if not 0 < length <= 4096: raise ValueError('Nombre RGSSAD inválido.')
            name = bytearray(stream.read(length))
            if len(name) != length: raise ValueError('Nombre RGSSAD incompleto.')
            for i in range(length):
                name[i] ^= key & 255
                key = (key * 7 + 3) & 0xffffffff
            try: name = name.decode('utf-8')
            except UnicodeDecodeError: name = name.decode('cp1252')
            name = name.replace('\\', '/')
            relative = PurePosixPath(name)
            if relative.is_absolute() or '..' in relative.parts or name in result or '\x00' in name:
                raise ValueError('Ruta RGSSAD inválida.')
            encoded = stream.read(4)
            if len(encoded) != 4: raise ValueError('Tamaño RGSSAD incompleto.')
            size = struct.unpack('<I', encoded)[0] ^ key
            key = (key * 7 + 3) & 0xffffffff
            offset = stream.tell()
            if size > 128 * 1024 * 1024 or offset + size > limit:
                raise ValueError('Archivo RGSSAD incompleto.')
            result[name] = (offset, size, key)
            stream.seek(size, 1)
    return result


def read_member(stream, row):
    offset, size, key = row
    stream.seek(offset)
    value = bytearray(stream.read(size))
    if len(value) != size: raise ValueError('Recurso incompleto en Game.rgssad.')
    whole = size // 4 * 4
    words = memoryview(value)[:whole].cast('I')
    for i in range(len(words)):
        word = words[i]
        if sys.byteorder != 'little': word = int.from_bytes(word.to_bytes(4, sys.byteorder), 'little')
        word ^= key
        if sys.byteorder != 'little': word = int.from_bytes(word.to_bytes(4, 'little'), sys.byteorder)
        words[i] = word
        key = (key * 7 + 3) & 0xffffffff
    for i in range(size - whole): value[whole + i] ^= key >> (i * 8) & 255
    return value


def patch_scripts(base, patch, expected):
    patch = zlib.decompress(patch)
    cursor = 0
    result = bytearray()
    while cursor < len(patch):
        if len(patch) - cursor < 8: raise ValueError('Parche de scripts incompleto.')
        offset, count = struct.unpack_from('<II', patch, cursor)
        cursor += 8
        if offset == 0xffffffff:
            value = patch[cursor:cursor + count]
            cursor += count
        else:
            value = base[offset:offset + count]
        if len(value) != count: raise ValueError('Bloque de parche incompleto.')
        result.extend(value)
    if hashlib.sha256(result).hexdigest() != expected:
        raise ValueError('Los scripts no coinciden con la revisión requerida.')
    return result


def install_original(root, spec, check_only=False, source_root=None):
    from prepare_rgss import report_progress
    rules = spec['original_input']
    source = source_root if source_root is not None else root / 'gamedata'
    archive = source / 'Game.rgssad'
    state_path = root / '.original-install.json'
    revision = hashlib.sha256(json.dumps(rules, sort_keys=True).encode()).hexdigest()
    try: state = json.loads(state_path.read_text())
    except (OSError, ValueError): state = {}
    def identity(path):
        stat = path.stat()
        return [stat.st_size, stat.st_mtime_ns]
    valid_source = not archive.exists() or state.get('source') == identity(archive)
    if (state.get('revision') == revision and state.get('complete') and valid_source and
            len(state.get('files', {})) == len(spec['files'])):
        try:
            if all(identity(root / 'game' / name) == value for name, value in state['files'].items()): return
        except OSError: pass
    if check_only: raise ValueError('Hay datos de Iberia pendientes de preparar.')
    report_progress(1, 'COMPROBANDO POKEMON IBERIA', 'ARCHIVO ORIGINAL RPG MAKER XP')
    if not archive.is_file() or sha_file(archive) != rules['archive_sha256']:
        raise ValueError('Game.rgssad no corresponde a Pokémon Iberia V2.03 de esta revisión.')
    loose = []
    for name, expected in spec['files'].items():
        if not (name.startswith(('Audio/', 'Fonts/')) or name == 'Game.ini'): continue
        candidates = [name]
        for encoding in ('cp866', 'cp437'):
            try: candidates.insert(0, name.encode(encoding).decode('utf-8'))
            except UnicodeError: pass
        resolved = next((item for item in candidates if (source / item).is_file()), None)
        if resolved is None: raise ValueError('Falta ' + name + ' en gamedata.')
        loose.append((resolved, expected))
    if shutil.disk_usage(root).free < 300 * 1024 * 1024:
        raise ValueError('Se necesitan al menos 300 MiB libres para preparar Iberia.')
    old = state.get('files', {}) if state.get('revision') == revision else {}
    state = {'revision': revision, 'source': identity(archive), 'complete': False, 'files': old}
    game = root / 'game'
    game.mkdir(exist_ok=True)
    index = archive_index(archive)
    if len(index) != rules['member_count']: raise ValueError('El archivo original tiene otros recursos.')
    def valid(name):
        try: return old.get(name) == identity(game / name)
        except OSError: return False
    def publish(name, value):
        destination = game / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        pending = destination.with_name(destination.name + '.preparando')
        with pending.open('wb') as stream:
            stream.write(value); stream.flush(); os.fsync(stream.fileno())
        pending.replace(destination)
        state['files'][name] = identity(destination)
    with archive.open('rb') as stream:
        data = [(n, r) for n, r in index.items() if n.startswith('Data/')]
        for i, (name, row) in enumerate(data, 1):
            if not valid(name):
                value = read_member(stream, row)
                if name == 'Data/Scripts.rxdata':
                    if hashlib.sha256(value).hexdigest() != rules['scripts_source_sha256']:
                        raise ValueError('Scripts originales incompatibles.')
                    value = patch_scripts(value, (root / rules['scripts_delta']).read_bytes(), rules['scripts_target_sha256'])
                if [len(value), zlib.crc32(value)] != spec['files'][name]:
                    raise ValueError('No coincide el recurso original ' + name)
                publish(name, value)
            if i % 64 == 0:
                save_state(state_path, state)
                report_progress(3 + 12 * i // len(data), 'PREPARANDO DATOS Y MANDO', str(i) + ' ARCHIVOS')
        if not valid('resources.zip'):
            pending = game / 'resources.zip.preparando'
            try:
                with zipfile.ZipFile(pending) as previous:
                    completed = {info.filename: [info.file_size, info.CRC] for info in previous.infolist()}
            except (OSError, zipfile.BadZipFile):
                completed = {}
                pending.unlink(missing_ok=True)
            images = [(n, r) for n, r in index.items() if n.startswith('Graphics/')]
            with zipfile.ZipFile(pending, 'a', zipfile.ZIP_STORED) as output:
                for i, (name, row) in enumerate(images, 1):
                    expected = rules['graphics'][name]
                    if completed.get(name) != expected:
                        if name in completed: raise ValueError('Recurso incompleto. Retira resources.zip.preparando y vuelve a abrir.')
                        value = read_member(stream, row)
                        if [len(value), zlib.crc32(value)] != expected: raise ValueError('Imagen original incompatible: ' + name)
                        output.writestr(name, value)
                    if i % 128 == 0:
                        report_progress(15 + 45 * i // len(images), 'PREPARANDO IMAGENES', str(i) + ' DE ' + str(len(images)))
            with zipfile.ZipFile(pending) as verify:
                if verify.testzip() is not None: raise ValueError('No se pudo verificar el archivo de imágenes.')
            pending.replace(game / 'resources.zip')
            state['files']['resources.zip'] = identity(game / 'resources.zip')
    for i, (name, expected) in enumerate(loose, 1):
        if not valid(name):
            path = source / name
            value = path.read_bytes()
            if [len(value), zlib.crc32(value)] != expected: raise ValueError('Falta o cambió ' + name + ' en gamedata.')
            publish(name, value)
        if i % 64 == 0:
            save_state(state_path, state)
            report_progress(60 + 38 * i // len(loose), 'PREPARANDO SONIDO Y FUENTES', str(i) + ' ARCHIVOS')
    publish('soundfont.sf2', (root / 'runtime/soundfont.sf2').read_bytes())
    state['complete'] = True
    save_state(state_path, state)
    report_progress(100, 'IBERIA PREPARADO', 'INICIANDO EL JUEGO', 1)
    print('Iberia original preparado. Se conservan el mando, los parches y las partidas.', flush=True)
