"""A bounded reader/writer for script arrays; does not instantiate Ruby objects."""
import struct
PorterError = ValueError


class Reader:
    def __init__(self,data):
        if data[:2]!=b'\x04\x08' or len(data)>64*1024*1024: raise PorterError('Archivo de scripts Marshal inválido o demasiado grande.')
        self.data=data;self.pos=2;self.objects=[];self.symbols=[];self.nodes=0
    def read(self,n):
        if n<0 or n>len(self.data)-self.pos: raise PorterError('Rango inválido en Marshal.')
        b=self.data[self.pos:self.pos+n];self.pos+=n;return b
    def integer(self):
        v=struct.unpack('b',self.read(1))[0]
        if not v:return 0
        if v>4:return v-5
        if v<-4:return v+5
        return int.from_bytes(self.read(abs(v)),'little')-(1<<(-v*8) if v<0 else 0)
    def value(self,depth=0):
        self.nodes+=1
        if self.nodes>100000 or depth>64: raise PorterError('Marshal supera el límite de complejidad.')
        tag=self.read(1)
        if tag==b'0':return None
        if tag==b'T':return True
        if tag==b'F':return False
        if tag==b'i':return self.integer()
        if tag==b'[':
            n=self.integer()
            if not 0<=n<=20000: raise PorterError('Lista Marshal inválida.')
            out=[];self.objects.append(out)
            for _ in range(n):out.append(self.value(depth+1))
            return out
        if tag==b'"':
            out=self.read(self.integer());self.objects.append(out);return out
        if tag==b':':
            out=self.read(self.integer());self.symbols.append(out);return out
        if tag in (b';',b'@'):
            index=self.integer();table=self.symbols if tag==b';' else self.objects
            if not 0<=index<len(table): raise PorterError('Referencia Marshal inválida.')
            return table[index]
        if tag==b'I':
            out=self.value(depth+1);n=self.integer()
            if not 0<=n<=32: raise PorterError('Atributos Marshal inválidos.')
            for _ in range(n):self.value(depth+1);self.value(depth+1)
            return out
        raise PorterError('Tipo Marshal no admitido para scripts: '+repr(tag))


def integer(n):
    if n==0:return b'\0'
    if 0<n<123:return bytes([n+5])
    if -124<n<0:return bytes([(n-5)&255])
    if n>0:
        size=(n.bit_length()+7)//8
        if size>4:raise PorterError('Entero Marshal fuera de rango.')
        return bytes([size])+n.to_bytes(size,'little')
    size=next(i for i in range(1,5) if n>=-(1<<(i*8)))
    return bytes([(-size)&255])+(n+(1<<(size*8))).to_bytes(size,'little')


def value(x):
    if x is None:return b'0'
    if isinstance(x,int):return b'i'+integer(x)
    if isinstance(x,bytes):return b'"'+integer(len(x))+x
    if isinstance(x,list):return b'['+integer(len(x))+b''.join(value(v) for v in x)
    raise PorterError('Valor no admitido en scripts Marshal.')
