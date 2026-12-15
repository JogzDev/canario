"""Arquivo imutável de versões de observações. Os testes só usam pastas privadas."""
import hashlib, json, lzma, os, re
from datetime import date
from pathlib import Path
from leitor import Leitor
from copias import MAX_DIA, decodificar as descompactar_gzip, exigir, validar
import arquivo

PARTE=4_000_000
MAX_BLOCO=64_000_000
MAX_INVENTARIO=1_000_000
TEXTO=b',"composicao":'
GRADE=b',"grade_por_tamanho":'
def sha(b):
    return hashlib.sha256(b).hexdigest()
def serializar(v):
    return json.dumps(v,sort_keys=True,ensure_ascii=False,separators=(',',':')).encode()
def empacotar(dados):
    exigir(0<len(dados)<=MAX_BLOCO)
    return lzma.compress(dados,preset=3)
def expandir(b):
    x=lzma.LZMADecompressor(memlimit=96_000_000)
    dados=x.decompress(b,max_length=MAX_BLOCO+1)
    exigir(x.eof and not x.unused_data and 0<len(dados)<=MAX_BLOCO)
    return dados
def gravar(p,b):
    if p.exists():
        exigir(not p.is_symlink() and p.read_bytes()==b)
        return
    with p.open('xb') as f:
        f.write(b)
        f.flush()
        os.fsync(f.fileno())
    exigir(p.read_bytes()==b)
def dividir(destino,b):
    exigir(0<len(b)<=MAX_BLOCO+1_000_000)
    hashes=[]
    for ini in range(0,len(b),PARTE):
        pedaco=b[ini:ini+PARTE]
        h=sha(pedaco)
        gravar(destino/h,pedaco)
        hashes.append(h)
    return hashes
def juntar(destino,hashes):
    exigir(Leitor(destino).privado and 1<=len(hashes)<=17)
    b=bytearray()
    for h in hashes:
        exigir(re.fullmatch('[a-f0-9]{64}',h))
        p=destino/h
        exigir(not p.is_symlink() and 0<p.stat().st_size<=PARTE)
        parte=p.read_bytes()
        exigir(sha(parte)==h)
        b.extend(parte)
    return bytes(b)
def fontes(pasta):
    leitor=Leitor(pasta)
    exigir(leitor.privado)
    arquivos=sorted(pasta.glob("*/*"),key=lambda f:(f.name[:10],f.stat().st_size,f.name))
    exigir(arquivos)
    usados=set()
    for p in arquivos:
        k=p.relative_to(pasta).as_posix()
        if k in usados:continue
        achou=re.fullmatch(r'v([12])/(\d{4}-\d{2}-\d{2})-([a-f0-9]{64})(\.jsonl\.gz|\.json)',k)
        if not achou:continue
        versao,d,h,_=achou.groups()
        exigir(date.fromisoformat(d).isoformat()==d)
        info=dict(dia=d,sha256=h)
        uma,indice,prefixo=arquivo.nomes(info)
        if versao=='1':
            exigir(k==uma)
            bruto=descompactar_gzip([leitor.ler(k)])
            info['n']=bruto.count(b'\n')
        else:
            exigir(k==indice and p.stat().st_size<=512)
            info['n']=json.loads(leitor.ler(k))['n']
        dados,partes,tam=arquivo.ler(leitor,info)
        usados.add(k)
        if versao=='2':
            usados.update(prefixo+str(i)+'.jsonl.gz' for i in range(partes))
            tam+=p.stat().st_size
        yield info,dados,tam
    exigir(usados=={p.relative_to(pasta).as_posix() for p in arquivos})
def codificar(b,dicionario):
    saida=bytearray()
    for linha in b.split(b'\n')[:-1]:
        a,t,s=linha.partition(TEXTO)
        texto,g,c=s.partition(GRADE)
        if t and g:
            numero=dicionario.setdefault(texto,len(dicionario))
            saida.extend(b'1'+str(numero).encode()+b' '+a+t+g+c+b'\n')
        else:
            saida.extend(b'0'+linha+b'\n')
    return bytes(saida)
def decodificar(b,dicionario):
    s=bytearray()
    exigir(b.endswith(b'\n'))
    for linha in b.split(b'\n')[:-1]:
        if linha.startswith(b'0'):
            s.extend(linha[1:]+b'\n')
        else:
            exigir(linha.startswith(b'1'))
            numero,_,resto=linha[1:].partition(b' ')
            exigir(numero.isdigit() and len(numero)<=9 and int(numero)<len(dicionario))
            a,t,c=resto.partition(TEXTO+GRADE)
            exigir(t)
            s.extend(a+TEXTO+dicionario[int(numero)]+GRADE+c+b'\n')
        exigir(len(s)<=MAX_DIA)
    return bytes(s)
def consolidar(entradas,destino):
    exigir(Leitor(destino).privado)
    dicionario={}
    dias={}
    anterior=b''
    ultimo=None
    originais=0
    for info,bruto,tamanho in entradas:
        validar(bruto,info)
        d=info['dia']
        exigir(date.fromisoformat(d).isoformat()==d and len(bruto)<=MAX_DIA)
        if d!=ultimo:
            exigir(d not in dias)
            ultimo=d
            anterior=b''
            dias[d]=[]
        exigir(len(dias)<=31 and len(dias[d])<64)
        exigir(all(x['sha256']!=info['sha256'] for x in dias[d]))
        prefixo=len(anterior) if anterior and bruto.startswith(anterior) else 0
        b=codificar(bruto[prefixo:],dicionario)
        dias[d].append(dict(**info,prefixo=prefixo,partes=dividir(destino,empacotar(b))))
        anterior=bruto
        originais+=tamanho
    exigir(dias)
    termos=b'\n'.join(dicionario.keys())+b'\n'
    ind=dict(formato=3,dias=dias,dicionario=dividir(destino,empacotar(termos)),termos=len(dicionario))
    dados=serializar(ind)
    exigir(len(dados)<=MAX_INVENTARIO)
    selo=sha(dados)
    gravar(destino/(selo+'.json'),dados)
    return selo,originais
def indice(destino,selo):
    exigir(Leitor(destino).privado and re.fullmatch('[0-9a-f]{64}',selo))
    p=destino/(selo+'.json')
    exigir(not p.is_symlink() and 0<p.stat().st_size<=MAX_INVENTARIO)
    dados=p.read_bytes()
    exigir(sha(dados)==selo)
    ind=json.loads(dados)
    exigir(ind['formato']==3 and 1<=len(ind['dias'])<=31)
    return ind
def restaurar(destino,selo):
    ind=indice(destino,selo)
    termos=expandir(juntar(destino,ind['dicionario'])).split(b'\n')[:-1]
    if ind['termos']==0:termos=[]
    exigir(len(termos)==ind['termos'])
    for d,versoes in ind['dias'].items():
        exigir(1<=len(versoes)<=64)
        anterior=b''
        for x in versoes:
            exigir(x['dia']==d and x['prefixo'] in (0,len(anterior)))
            info={k:x[k] for k in ['dia','n','sha256']}
            arquivo.validar_meta(info)
            bruto=anterior[:x['prefixo']]+decodificar(expandir(juntar(destino,x['partes'])),termos)
            exigir(len(bruto)<=MAX_DIA)
            validar(bruto,info)
            yield info,bruto
            anterior=bruto
def conferir(destino,selo,esperados):
    resultados=[]
    for info,bruto in restaurar(destino,selo):
        resultados.append((info['dia'],info['sha256'],info['n']))
    exigir(sorted(resultados)==sorted(esperados))
    return dict(datas=len(set(k[0] for k in resultados)),versoes=len(resultados),linhas=sum(k[2] for k in resultados))
def volume(pasta):
    return sum(f.stat().st_size for f in pasta.rglob('*') if f.is_file())
