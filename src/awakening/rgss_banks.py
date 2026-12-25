"""Rebuild exact RGBA ground-tile banks from the owner's original tilesets."""
import hashlib
import io
from pathlib import Path
import struct
import zlib


def rgba_png(data, prefer_pillow=True):
    try:
        from PIL import Image
    except ImportError:
        Image = None
    if Image and prefer_pillow:
        with Image.open(io.BytesIO(data)) as image:
            return image.width, image.height, image.convert('RGBA').tobytes()
    if data[:8] != b'\x89PNG\r\n\x1a\n':
        raise ValueError('El tileset original no es PNG.')
    cursor, compressed, palette, transparency = 8, bytearray(), b'', b''
    while cursor < len(data):
        length = int.from_bytes(data[cursor:cursor+4], 'big')
        kind = data[cursor+4:cursor+8]
        value = data[cursor+8:cursor+8+length]
        if kind == b'IHDR':
            width, height, depth, color, compression, filtering, interlace = struct.unpack('>IIBBBBB', value)
        elif kind == b'IDAT':
            compressed.extend(value)
        elif kind == b'PLTE':
            palette = value
        elif kind == b'tRNS':
            transparency = value
        cursor += length + 12
        if kind == b'IEND':
            break
    channels = {0:1, 2:3, 3:1, 4:2, 6:4}.get(color)
    if not channels or depth != 8 or interlace != 0 or width*height > 16_777_216:
        raise ValueError('Este tileset necesita Pillow para preparar sus bancos de píxeles.')
    raw = zlib.decompress(compressed)
    stride = width*channels
    if len(raw) != height*(stride+1):
        raise ValueError('Tileset PNG incompleto.')
    pixels = bytearray(width*height*4)
    previous = bytearray(stride)
    for y in range(height):
        start = y*(stride+1)
        method = raw[start]
        row = bytearray(raw[start+1:start+1+stride])
        if method not in range(5):
            raise ValueError('Filtro PNG no reconocido.')
        if method:
            for x in range(stride):
                a = row[x-channels] if x >= channels else 0
                b = previous[x]
                c = previous[x-channels] if x >= channels else 0
                if method == 1:
                    predict = a
                elif method == 2:
                    predict = b
                elif method == 3:
                    predict = (a+b)//2
                else:
                    p = a+b-c
                    pa,pb,pc = abs(p-a),abs(p-b),abs(p-c)
                    predict = a if pa <= pb and pa <= pc else b if pb <= pc else c
                row[x] = (row[x]+predict)&255
        if color == 6:
            pixels[y*width*4:(y+1)*width*4] = row
        else:
            for x in range(width):
                value = row[x*channels:(x+1)*channels]
                if color == 2:
                    r,g,b = value
                    a = 0 if transparency and transparency == bytes((0,r,0,g,0,b)) else 255
                elif color == 3:
                    index = value[0]
                    r,g,b = palette[index*3:index*3+3]
                    a = transparency[index] if index < len(transparency) else 255
                elif color == 4:
                    r = g = b = value[0]
                    a = value[1]
                else:
                    r = g = b = value[0]
                    a = 0 if transparency == bytes((0,r)) else 255
                offset = (y*width+x)*4
                pixels[offset:offset+4] = bytes((r,g,b,a))
        previous = row
    return width,height,bytes(pixels)


def build(source, rule, game):
    data = source.read(rule['source'])
    if hashlib.sha256(data).hexdigest() != rule['source_sha256']:
        raise ValueError('Tileset de otra edición: ' + rule['source'])
    width,height,pixels = rgba_png(data)
    if (width,height) != (rule['width'],rule['height']) or hashlib.sha256(pixels).hexdigest() != rule['rgba_sha256']:
        raise ValueError('No coinciden los píxeles originales de ' + rule['source'])
    bank = game / rule['bank']
    index = game / rule['index']
    bank.parent.mkdir(parents=True, exist_ok=True)
    next_bank = bank.with_suffix('.tdz.preparando')
    next_index = index.with_suffix('.idx.preparando')
    if next_bank.is_symlink() or next_index.is_symlink():
        raise ValueError('La caché temporal de tiles no puede ser un enlace.')
    offsets = bytearray()
    tile_count = 0
    with next_bank.open('wb') as output:
        for ty in range((height+31)//32):
            for tx in range(width//32):
                tile = bytearray(4096)
                for line in range(min(32,height-ty*32)):
                    start = ((ty*32+line)*width+tx*32)*4
                    tile[line*128:(line+1)*128] = pixels[start:start+128]
                compressed = zlib.compress(tile, rule.get('compression',1))
                offsets.extend(struct.pack('<QI', output.tell(), len(compressed)))
                output.write(compressed)
                tile_count += 1
    if tile_count != rule['tiles']:
        raise ValueError('Número de tiles no compatible: ' + rule['source'])
    next_index.write_bytes(offsets)
    next_bank.replace(bank)
    next_index.replace(index)
