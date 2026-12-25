"""Apply bounded, per-game script corrections to the owner's original code."""
import base64
import hashlib
import re
import zlib
from rgss_marshal import Reader, value


def compatible_variants(code, title):
    yield code
    try:
        code.decode('utf8')
    except UnicodeDecodeError:
        code = code.decode('cp1252').encode('utf8')
    yield code
    code = re.sub(rb'(?m)^(\s*when\s+[^:#\n]+):(\s*(?:#.*)?)$', rb'\1\2', code)
    code = re.sub(rb'(?m)^(\s*when[ \t]+[0-9][0-9, \t]*):([ \t]+)', rb'\1;\2', code)
    for status in (b'Paralyze', b'Burn', b'Freeze'):
        code = code.replace(b'break if !opponent.pbCan'+status+b'?(false)', b'return false if !opponent.pbCan'+status+b'?(false)')
    code = code.replace(b'retry if deleting==false', b'next if deleting==false')
    code = code.replace(rb'\x7f-\x9f', rb'\u007f-\u009f')
    code = re.sub(rb'(?m)^(\s*Events\.\w+\s*\+=\s*)proc(\s*\{\s*\|\s*\w+\s*,\s*\w+\s*\|)', rb'\1lambda\2', code)
    code = re.sub(rb'(?m)^(\s*EncounterModifier\.register\()proc(\s*\{\s*\|encounter\|)', rb'\1lambda\2', code)
    for guarded in (code, re.sub(rb'(?m)^(\s*alias (getbyte|setbyte)\s+\[\]=?)(\r?)$', rb'\1 unless method_defined?(:\2)\3', code)):
        alternatives = [guarded]
        if title == b'AudioUtilities':
            native = re.sub(rb'file\.read\(1\)\[0\]', b'file.read(1).getbyte(0)', guarded)
            native = re.sub(rb'rstr\[([0-9]+)\]', rb'rstr.getbyte(\1)', native)
            alternatives.append(native)
        for value in alternatives:
            yield value
            yield re.sub(rb'"(?:Data/)?LastSave\.dat"', b'RTP.getSaveFileName("LastSave.dat")', value)


def transform(raw, plan, root):
    from iberia_original import patch_scripts
    reader = Reader(raw)
    rows = reader.value()
    if reader.pos != len(raw):
        raise ValueError('El archivo de scripts tiene datos adicionales no reconocidos.')
    added = {(r['id'], base64.b64decode(r['name'])): base64.b64decode(r['port_code'])
             for r in plan['rows'] if 'port_code' in r}
    original = []
    for row in rows:
        if not isinstance(row, list) or len(row) != 3:
            raise ValueError('Formato de scripts no compatible con esta edición.')
        code = zlib.decompress(row[2])
        if added.get((row[0], row[1])) != code:
            original.append(row)
    expected = sum('source_index' in r for r in plan['rows'])
    if len(original) != expected:
        raise ValueError('Esta edición tiene otros scripts; revisa VERSION REQUERIDA.txt.')
    output = []
    for rule in plan['rows']:
        title = base64.b64decode(rule['name'])
        if 'port_code' in rule:
            output.append([rule['id'], title, zlib.compress(base64.b64decode(rule['port_code']), 9)])
            continue
        row = original[rule['source_index']]
        if row[0] != rule['id'] or row[1] != title:
            raise ValueError('Scripts de otra edición: ' + title.decode('utf8', errors='replace'))
        code = zlib.decompress(row[2])
        digest = hashlib.sha256(code).hexdigest()
        wanted = rule['code_sha256']
        if digest != wanted:
            patch = rule.get('patches', {}).get(digest)
            if patch:
                code = patch_scripts(code, (root / patch).read_bytes(), wanted)
            else:
                code = next((v for v in compatible_variants(code, title) if hashlib.sha256(v).hexdigest() == wanted), None)
                if code is None:
                    raise ValueError('Scripts originales no reconocidos para esta edición: ' + title.decode('utf8',errors='replace'))
            row = [row[0], row[1], zlib.compress(code, 9)]
        output.append(row)
    return b'\x04\x08' + value(output)
