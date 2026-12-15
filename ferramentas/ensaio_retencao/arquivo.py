"""Escrita e restauração de arquivos privados. Somente o adaptador de teste fornece o destino."""
from copias import MAX_ARQUIVO,MAX_DIA,TETO,validar,decodificar,empacotar,chave,exigir
import json,hashlib
def nomes(info):
 k=chave(info)
 return 'v1/'+k+'.jsonl.gz','v2/'+k+'.json','v2/'+k+'-'
def validar_meta(info):
 exigir(type(info['n']) is int and info['n']>0 and info['dia']==chave(info)[:10])
def ler(destino,info):
 validar_meta(info)
 unico,indice,prefixo=nomes(info)
 exigir(destino.privado is True and destino.existe(unico)!=destino.existe(indice))
 if destino.existe(unico):arquivos=[unico]
 else:
  meta=destino.ler(indice)
  exigir(0<len(meta)<=512)
  m=json.loads(meta)
  n=m['partes']
  exigir(type(n) is int and 2<=n<=64 and type(m['n']) is int and
         m==dict(dia=info['dia'],n=info['n'],sha256=info['sha256'],partes=n))
  arquivos=[prefixo+str(i)+'.jsonl.gz' for i in range(n)]
 total=0; gzip=[]
 for caminho in arquivos:
  exigir(destino.existe(caminho))
  b=destino.ler(caminho)
  total+=len(b)
  exigir(0<len(b)<=MAX_ARQUIVO and total<=MAX_DIA+100000)
  gzip.append(b)
 dados=decodificar(gzip)
 validar(dados,info)
 return dados,len(gzip),total
def guardar(destino,info,bruto):
 validar_meta(info)
 exigir(destino.privado is True and 0<=destino.ocupado<TETO)
 unico,indice,prefixo=nomes(info)
 if not destino.existe(unico) and not destino.existe(indice):
  validar(bruto,info)
  pacotes=empacotar(bruto)
  n=len(pacotes)
  exigir(1<=n<=64)
  plano=[(unico if n==1 else prefixo+str(i)+'.jsonl.gz',b) for i,b in enumerate(pacotes)]
  manifesto=json.dumps(dict(dia=info['dia'],n=info['n'],sha256=info['sha256'],partes=n),sort_keys=True).encode()
  custo=sum(len(b) for k,b in plano if not destino.existe(k))+(len(manifesto) if n>1 else 0)
  exigir(destino.ocupado+custo<TETO)
  for k,b in plano:
   if not destino.existe(k):destino.criar(k,b)
   exigir(destino.ler(k)==b)
  if n>1 and not destino.existe(indice):destino.criar(indice,manifesto)
 return ler(destino,info)
def copiar(rpc,destino,d):
 exigir(rpc('_abrir_prova',{'d':d}) is True)
 exigir(destino.privado is True and 0<=destino.ocupado<TETO)
 info=rpc('_exportar_recente',{'d':d})
 validar_meta(info)
 exigir(info['dia']==d)
 unico,indice,_=nomes(info)
 bruto=None
 if not destino.existe(unico) and not destino.existe(indice):
  bruto=rpc('_exportar_recente',{'d':d,'integral':True})['jsonl'].encode('utf8')
 dados,n,total=guardar(destino,info,bruto)
 resposta=rpc('_aceitar_copia',dict(d=d,restaurar=validar(dados,info),partes=n,volume=total))
 exigir(resposta==dict(n=info['n'],sha256=info['sha256']))
 return n,total
