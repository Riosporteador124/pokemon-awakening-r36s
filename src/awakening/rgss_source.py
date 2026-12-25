"""Read a Windows game folder or ZIP without unpacking unrelated files."""
import contextlib
import io
import os
from pathlib import Path, PurePosixPath
import tempfile
import unicodedata
import zipfile
import zlib


def key(name):
    return unicodedata.normalize('NFC', name.replace('\\', '/')).casefold()


def safe_name(name):
    value = PurePosixPath(name.replace('\\', '/'))
    if not value.parts or value.is_absolute() or '..' in value.parts or '\x00' in name or ':' in value.parts[0]:
        raise ValueError('Ruta no segura en los datos del juego.')
    return value.as_posix()


class Source:
    def __init__(self, path, root):
        self.path, self.root = Path(path), root
        self.archive = None
        self.files = {}
        self.signatures = {}
        self.temporary = []
        self.packed = None
        self.external_cache = None
        if self.path.is_file() and self.path.suffix.casefold() in ('.rar','.7z'):
            from rgss_archive import expand
            self.external_cache = expand(root,self.path)
            selected = discover(root,self.external_cache)
            if selected is None or (selected.is_file() and selected.suffix.casefold() not in ('.zip',)):
                raise ValueError('El RAR/7z no contiene una carpeta original reconocible con Game.ini.')
            self.path = selected
        if self.path.is_dir():
            for current, dirs, files in os.walk(self.path, followlinks=False):
                dirs[:] = [n for n in dirs if not (Path(current)/n).is_symlink() and n.casefold() not in ('userdata','saves','.git','backups')]
                for filename in files:
                    item = Path(current) / filename
                    if not item.is_symlink():
                        self.files[safe_name(item.relative_to(self.path).as_posix())] = item
        else:
            self.archive = zipfile.ZipFile(self.path)
            entries = {}
            for info in self.archive.infolist():
                if info.is_dir():
                    continue
                name = safe_name(info.filename)
                if name in entries or info.external_attr >> 16 & 0o170000 == 0o120000:
                    raise ValueError('El ZIP contiene rutas duplicadas o enlaces.')
                entries[name] = info
            folded = {key(n): n for n in entries}
            prefixes = [n[:-len('Game.ini')] for n in entries if n.rsplit('/',1)[-1].casefold() == 'game.ini'
                        and (key(n[:-len('Game.ini')] + 'Data/Scripts.rxdata') in folded or
                             key(n[:-len('Game.ini')] + 'Game.rgssad') in folded)]
            if not prefixes:
                raise ValueError('El ZIP no contiene Game.ini y los datos del juego.')
            depth = min(p.count('/') for p in prefixes)
            prefixes = [p for p in prefixes if p.count('/') == depth]
            if len(prefixes) != 1:
                raise ValueError('Pon los datos de un solo juego dentro de gamedata.')
            prefix = prefixes[0]
            self.files = {n[len(prefix):]: info for n, info in entries.items() if n.startswith(prefix)}
        self.folded = {key(n): n for n in self.files}
        archive_name = self.resolve('Game.rgssad')
        if archive_name and not self.resolve('Data/Scripts.rxdata'):
            from iberia_original import archive_index
            if self.archive:
                descriptor, filename = tempfile.mkstemp(prefix='.rgss-source-', suffix='.rgssad', dir=root)
                packed_path = Path(filename)
                self.temporary.append(packed_path)
                with os.fdopen(descriptor, 'wb') as output, self.open(archive_name) as stream:
                    for block in iter(lambda: stream.read(1024*1024), b''):
                        output.write(block)
            else:
                packed_path = self.files[archive_name]
            index = archive_index(packed_path)
            self.packed = packed_path.open('rb')
            for name, entry in index.items():
                if name not in self.files:
                    self.files[safe_name(name)] = ('rgssad', entry)
            self.folded = {key(n): n for n in self.files}

    def close(self):
        if self.packed:
            self.packed.close()
        if self.archive:
            self.archive.close()
        for p in self.temporary:
            p.unlink(missing_ok=True)

    def __del__(self):
        try:
            self.close()
        except (OSError, AttributeError):
            pass

    def complete(self):
        self.close()
        if self.external_cache:
            from rgss_archive import cleanup
            cleanup(self.root)

    def resolve(self, name):
        if name in self.files:
            return name
        for candidate in (name,):
            found = self.folded.get(key(candidate))
            if found:
                return found
        for encoding in ('cp437', 'cp866', 'cp1252'):
            try:
                alternate = name.encode(encoding).decode('utf8')
            except UnicodeError:
                continue
            found = self.folded.get(key(alternate))
            if found:
                return found
        return None

    def open(self, name):
        found = self.resolve(name)
        if found is None:
            raise ValueError('Falta en los datos originales: ' + name)
        value = self.files[found]
        if isinstance(value, tuple) and value[0] == 'rgssad':
            from iberia_original import read_member
            return io.BytesIO(read_member(self.packed, value[1]))
        return self.archive.open(self.files[found]) if self.archive else self.files[found].open('rb')

    def read(self, name):
        with self.open(name) as stream:
            limit = 64*1024*1024 if PurePosixPath(name).name.casefold() == 'scripts.rxdata' else 128*1024*1024
            parts = []
            total = 0
            while True:
                block = stream.read(min(65536,limit+1-total))
                if not block:
                    break
                parts.append(block)
                total += len(block)
                if total > limit:
                    raise ValueError('Recurso original demasiado grande: ' + name)
            return b''.join(parts)

    def identity(self, name):
        found = self.resolve(name)
        if found is None:
            return None
        value = self.files[found]
        if isinstance(value, tuple):
            data = self.read(found)
            return [len(data), zlib.crc32(data)]
        if self.archive:
            return [value.file_size, value.CRC]
        checksum = 0
        with value.open('rb') as stream:
            for block in iter(lambda: stream.read(1024*1024), b''):
                checksum = zlib.crc32(block, checksum)
        return [value.stat().st_size, checksum]

    @contextlib.contextmanager
    def local(self, name):
        found = self.resolve(name)
        if found is None:
            raise ValueError('Falta el sonido original ' + name)
        if isinstance(self.files[found], Path):
            yield self.files[found]
            return
        descriptor, filename = tempfile.mkstemp(prefix='.audio-source-', suffix=Path(name).suffix, dir=self.root)
        path = Path(filename)
        try:
            with os.fdopen(descriptor, 'wb') as output, self.open(found) as stream:
                for block in iter(lambda: stream.read(1024*1024), b''):
                    output.write(block)
            yield path
        finally:
            path.unlink(missing_ok=True)


def discover(root, explicit=None):
    base = explicit or root / 'gamedata'
    if base.is_file():
        return base
    if not base.is_dir():
        return None
    candidates = []
    for current, dirs, files in os.walk(base, followlinks=False):
        relative = Path(current).relative_to(base)
        dirs[:] = [d for d in dirs if d.casefold() not in ('audio','graphics','data','fonts','plugins','pbs','userdata','setup','runtime','backups') and not (Path(current)/d).is_symlink()]
        if len(relative.parts) >= 4:
            dirs[:] = []
        names = {n.casefold() for n in files}
        if 'game.ini' in names:
            candidates.append(Path(current))
            dirs[:] = []
    if len(candidates) == 1:
        return candidates[0]
    archives = [p for p in base.iterdir() if p.is_file() and p.suffix.casefold() in ('.zip','.rar','.7z')]
    if len(archives) == 1:
        return archives[0]
    if len(candidates) > 1 or len(archives) > 1:
        raise ValueError('Pon los datos de un solo juego en gamedata, sin mezclar ediciones.')
    return None
