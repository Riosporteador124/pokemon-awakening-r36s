"""Verify prepared RGSS files when ZIP extraction or copying changes timestamps."""

import hashlib
import json
import os
from pathlib import Path
import tempfile

from rgss_source import safe_name


MANIFEST_NAME = 'prepared-windows.json'
STATE_NAME = '.windows-install.json'
SCHEMA = 1


def _write_json(path, value):
    temporary = None
    try:
        with tempfile.NamedTemporaryFile(mode='w', encoding='utf-8', dir=path.parent,
                                         prefix=path.name + '.', suffix='.tmp', delete=False) as stream:
            temporary = Path(stream.name)
            json.dump(value, stream, ensure_ascii=True, sort_keys=True)
            stream.write('\n')
            stream.flush()
            os.fsync(stream.fileno())
        temporary.replace(path)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


def _game_directory(root):
    game = root / 'game'
    if game.is_symlink() or game.resolve().parent != root.resolve() or not game.is_dir():
        raise ValueError('La carpeta game no es un directorio local del adaptador.')
    return game


def _read_file(game, directory, name, expected_size):
    if safe_name(name) != name or any(':' in part for part in name.split('/')):
        raise ValueError('Ruta no segura en los datos preparados: ' + name)
    path = game / name
    if path.is_symlink() or directory not in path.resolve().parents or not path.is_file():
        raise ValueError('Falta un archivo local de los datos preparados: ' + name)
    with path.open('rb') as stream:
        before = os.fstat(stream.fileno())
        if before.st_size != expected_size:
            raise ValueError('Tamano incorrecto de los datos preparados: ' + name)
        digest = hashlib.sha256()
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(block)
        after = path.stat()
        if (before.st_ino, before.st_dev, before.st_size, before.st_mtime_ns) != (
            after.st_ino, after.st_dev, after.st_size, after.st_mtime_ns
        ):
            raise ValueError('Un archivo cambio durante la verificacion: ' + name)
    return [after.st_size, after.st_mtime_ns], digest.hexdigest()


def create_manifest(root):
    """Write a portable digest list for the complete, successfully installed recipe."""
    from rgss_original import expected_recipe_files

    root = Path(root)
    recipe_data = (root / 'original-input.json').read_bytes()
    revision = hashlib.sha256(recipe_data).hexdigest()
    expected = expected_recipe_files(json.loads(recipe_data))
    state = json.loads((root / STATE_NAME).read_text(encoding='utf-8'))
    if state.get('complete') is not True or state.get('revision') != revision or set(state.get('files', {})) != expected:
        raise ValueError('Completa primero la preparacion de los datos originales.')
    game = _game_directory(root)
    directory = game.resolve()
    files = {}
    for name in sorted(expected):
        prior = state['files'][name]
        identity, digest = _read_file(game, directory, name, prior[0])
        if identity != prior:
            raise ValueError('Los datos cambiaron despues de la preparacion: ' + name)
        files[name] = [identity[0], digest]
    manifest = root / MANIFEST_NAME
    _write_json(manifest, {'schema': SCHEMA, 'revision': revision, 'files': files})
    return manifest


def restore_manifest(root, revision, expected):
    """Rebuild fast local state after verifying every file against the same recipe."""
    manifest = root / MANIFEST_NAME
    if manifest.is_symlink():
        return False
    try:
        prepared = json.loads(manifest.read_text(encoding='utf-8'))
        if not isinstance(prepared, dict) or prepared.get('schema') != SCHEMA or prepared.get('revision') != revision:
            return False
        records = prepared.get('files')
        if not isinstance(records, dict) or set(records) != expected:
            return False
        game = _game_directory(root)
        directory = game.resolve()
        files = {}
        for name, record in records.items():
            if not isinstance(record, list) or len(record) != 2 or type(record[0]) is not int:
                return False
            size, digest = record
            identity, actual_digest = _read_file(game, directory, name, size)
            if actual_digest != digest:
                return False
            files[name] = identity
    except (OSError, RuntimeError, ValueError):
        return False
    _write_json(root / STATE_NAME, {'revision': revision, 'complete': True, 'files': files, 'source_watch': None})
    return True
