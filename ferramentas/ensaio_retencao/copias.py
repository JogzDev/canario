"""Protótipo de arquivo. Trabalha com uma interface de objetos privados injetada pelo teste."""
import gzip,hashlib,io,json,re
from datetime import date
MAX_ARQUIVO=5000000
MAX_DIA=26000000
TETO=800000000
def exigir(condicao):
 if not condicao:raise ValueError('prova de arquivo recusada')
def empacotar(bruto,limite=MAX_ARQUIVO):
 exigir(0<len(bruto)<=MAX_DIA and bruto.endswith(b'\n'))
 gz=gzip.compress(bruto,compresslevel=6,mtime=0)
 if len(gz)<=limite:return [gz]
 i=bruto.rfind(b'\n',0,len(bruto)//2)+1
 if not i:i=bruto.find(b'\n')+1
 exigir(0<i<len(bruto))
 return empacotar(bruto[:i],limite)+empacotar(bruto[i:],limite)
def decodificar(partes):
 exigir(1<=len(partes)<=64)
 bruto=bytearray()
 for p in partes:
  exigir(0<len(p)<=MAX_ARQUIVO)
  with gzip.GzipFile(fileobj=io.BytesIO(p)) as f:
   dados=f.read(MAX_DIA+1-len(bruto))
  exigir(len(dados)+len(bruto)<=MAX_DIA and dados.endswith(b'\n'))
  bruto.extend(dados)
 return bytes(bruto)
def validar(bruto,info):
 exigir(hashlib.sha256(bruto).hexdigest()==info['sha256'])
 exigir(bruto.endswith(b'\n') and bruto.count(b'\n')==info['n'])
 return '['+bruto[:-1].decode('utf-8').replace('\n',',')+']'
def chave(info):
 d=date.fromisoformat(info['dia']).isoformat()
 h=info['sha256']
 exigir(re.fullmatch('[0-9a-f]{64}',h))
 return d+'-'+h
