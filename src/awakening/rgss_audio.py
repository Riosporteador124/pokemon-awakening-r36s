"""Decode owner-supplied MPEG audio to PCM; never resample game audio."""
import ctypes as C
import os
from pathlib import Path
import shutil
import struct
import subprocess
import wave


def ebml_integer(data, offset, identifier=False):
    if offset >= len(data) or data[offset] == 0:
        raise ValueError('Cabecera Matroska incompleta.')
    mask, length = 0x80, 1
    while not data[offset] & mask:
        mask >>= 1
        length += 1
    if offset+length > len(data) or length > 8:
        raise ValueError('Entero Matroska inválido.')
    value = int.from_bytes(data[offset:offset+length], 'big')
    if not identifier:
        value &= (1 << (7*length))-1
    return value, length


def ebml_fields(data, start=0, end=None):
    end = len(data) if end is None else end
    cursor = start
    while cursor < end:
        tag, used = ebml_integer(data, cursor, True)
        cursor += used
        size, used = ebml_integer(data, cursor)
        cursor += used
        limit = end if size == (1 << (7*used))-1 else cursor+size
        if limit > end or limit < cursor:
            raise ValueError('Bloque Matroska incompleto.')
        yield tag,cursor,limit
        cursor = limit


def decode_mkv_pcm(source, target):
    data = source.read_bytes()
    segments = [(a,b) for tag,a,b in ebml_fields(data) if tag == 0x18538067]
    if len(segments) != 1:
        raise ValueError('No se reconoce el segmento de sonido Matroska.')
    start,end = segments[0]
    tracks = []
    for tag,a,b in ebml_fields(data,start,end):
        if tag != 0x1654ae6b:
            continue
        for child,c,d in ebml_fields(data,a,b):
            if child != 0xae:
                continue
            track = {}
            for field,e,f in ebml_fields(data,c,d):
                raw = data[e:f]
                if field in (0xd7,0x83):
                    track['number' if field == 0xd7 else 'type'] = int.from_bytes(raw,'big')
                elif field == 0x86:
                    track['codec'] = raw
                elif field == 0xe1:
                    for audio,g,h in ebml_fields(data,e,f):
                        value = data[g:h]
                        if audio == 0xb5:
                            track['rate'] = round(struct.unpack('>d' if len(value)==8 else '>f',value)[0])
                        elif audio in (0x9f,0x6264):
                            track['channels' if audio==0x9f else 'bits'] = int.from_bytes(value,'big')
            if track.get('type') == 2:
                tracks.append(track)
    if len(tracks) != 1:
        raise ValueError('Este sonido necesita una sola pista PCM Matroska.')
    track = tracks[0]
    if track.get('codec') != b'A_PCM/INT/LIT' or track.get('bits') != 16 or track.get('channels',1) not in (1,2):
        raise ValueError('El audio Matroska de esta edición no es PCM de 16 bits.')
    with wave.open(str(target),'wb') as output:
        output.setnchannels(track.get('channels',1))
        output.setsampwidth(2)
        output.setframerate(track.get('rate',8000))
        def block(a,b):
            number,used = ebml_integer(data,a)
            if number != track['number']:
                return
            position = a+used
            if position+3 > b:
                raise ValueError('Bloque PCM incompleto.')
            flags = data[position+2]
            position += 3
            lacing = flags >> 1 & 3
            if not lacing:
                output.writeframesraw(data[position:b]);return
            count = data[position]+1
            position += 1
            lengths = []
            if lacing == 2:
                if (b-position)%count:
                    raise ValueError('Lacing PCM incompleto.')
                lengths = [(b-position)//count]*count
            elif lacing == 1:
                for _ in range(count-1):
                    length = 0
                    while True:
                        value = data[position];position += 1;length += value
                        if value != 255:
                            break
                    lengths.append(length)
            else:
                first,used = ebml_integer(data,position);position += used
                lengths.append(first)
                for _ in range(count-2):
                    value,used = ebml_integer(data,position);position += used
                    lengths.append(lengths[-1]+value-((1 << (7*used-1))-1))
            if lacing != 2:
                lengths.append(b-position-sum(lengths))
            for length in lengths:
                if length < 0 or position+length > b:
                    raise ValueError('Longitud PCM inválida.')
                output.writeframesraw(data[position:position+length]);position += length
        for tag,a,b in ebml_fields(data,start,end):
            if tag == 0x1f43b675:
                for child,c,d in ebml_fields(data,a,b):
                    if child == 0xa3:
                        block(c,d)
                    elif child == 0xa0:
                        for field,e,f in ebml_fields(data,c,d):
                            if field == 0xa1:
                                block(e,f)


def decode(source, target, root):
    with source.open('rb') as stream:
        matroska = stream.read(4) == b'\x1aE\xdf\xa3'
    ffmpeg = os.environ.get('DANI_FFMPEG') or shutil.which('ffmpeg')
    if matroska:
        decode_mkv_pcm(source,target)
    elif ffmpeg:
        result = subprocess.run([ffmpeg, '-hide_banner', '-loglevel', 'error', '-nostdin',
            '-y', '-i', str(source), '-vn', '-map', '0:a:0', '-map_metadata', '-1',
            '-c:a', 'pcm_s16le', '-f', 'wav', str(target)], capture_output=True)
        if result.returncode:
            raise ValueError('No se pudo preparar el sonido ' + source.name)
    else:
        lib = C.CDLL(str(root / 'setup/audio/libmpg123.so.0'))
        pointer = C.c_void_p
        lib.mpg123_init.restype = C.c_int
        lib.mpg123_new.argtypes = [C.c_char_p, C.POINTER(C.c_int)]
        lib.mpg123_new.restype = pointer
        lib.mpg123_open.argtypes = [pointer, C.c_char_p]
        lib.mpg123_format_none.argtypes = [pointer]
        lib.mpg123_format.argtypes = [pointer, C.c_long, C.c_int, C.c_int]
        lib.mpg123_getformat.argtypes = [pointer, C.POINTER(C.c_long), C.POINTER(C.c_int), C.POINTER(C.c_int)]
        lib.mpg123_read.argtypes = [pointer, pointer, C.c_size_t, C.POINTER(C.c_size_t)]
        lib.mpg123_close.argtypes = [pointer]
        lib.mpg123_delete.argtypes = [pointer]
        if lib.mpg123_init() != 0:
            raise ValueError('No se pudo iniciar el decodificador de audio.')
        error = C.c_int()
        handle = lib.mpg123_new(None, C.byref(error))
        if not handle:
            raise ValueError('No hay memoria para preparar el audio.')
        try:
            lib.mpg123_format_none(handle)
            for rate in (8000, 11025, 12000, 16000, 22050, 24000, 32000, 44100, 48000):
                if lib.mpg123_format(handle, rate, 3, 0xd0) != 0:
                    raise ValueError('El decodificador no admite PCM de 16 bits.')
            if lib.mpg123_open(handle, os.fsencode(source)) != 0:
                raise ValueError('Audio incompatible: ' + source.name)
            rate, channels, encoding = C.c_long(), C.c_int(), C.c_int()
            if lib.mpg123_getformat(handle, C.byref(rate), C.byref(channels), C.byref(encoding)) != 0:
                raise ValueError('No se reconoce el formato de ' + source.name)
            if channels.value not in (1, 2) or encoding.value != 0xd0:
                raise ValueError('Formato PCM no admitido: ' + source.name)
            initial = (rate.value, channels.value, encoding.value)
            buffer, count = C.create_string_buffer(65536), C.c_size_t()
            with wave.open(str(target), 'wb') as output:
                output.setnchannels(channels.value)
                output.setsampwidth(2)
                output.setframerate(rate.value)
                while True:
                    status = lib.mpg123_read(handle, buffer, len(buffer), C.byref(count))
                    if count.value:
                        output.writeframesraw(buffer.raw[:count.value])
                    if status == -12:
                        break
                    if status == -11:
                        lib.mpg123_getformat(handle, C.byref(rate), C.byref(channels), C.byref(encoding))
                        if (rate.value, channels.value, encoding.value) != initial:
                            raise ValueError('El audio cambia de formato: ' + source.name)
                    elif status != 0:
                        raise ValueError('No se pudo decodificar ' + source.name)
        finally:
            lib.mpg123_close(handle)
            lib.mpg123_delete(handle)
    with wave.open(str(target), 'rb') as output:
        if output.getnframes() < 1 or output.getsampwidth() != 2:
            raise ValueError('El sonido preparado está vacío o no es PCM: ' + source.name)
