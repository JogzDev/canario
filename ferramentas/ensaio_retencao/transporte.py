"""Transporte entre dois executores de teste. Entrada estritamente sintética."""
import sys
from pathlib import Path
from banco import B, D, ENV, PG, cluster, sql, api, log, tamanho
from recuperar import restaurar_pg, medir_banco, conferir
from fluxo import ler_remarcacoes, testes_acesso
from montar import Cofre
import pacotes as p
from pacotes import sha, exigir, json, serializar

def preparar(origem,destino,selo):
    exigir(p.Leitor(destino).privado)
    exigir(not list(destino.iterdir()))
    manifesto=(origem/'manifesto.json').read_bytes()
    exigir(sha(manifesto)==selo)
    j=json.loads(manifesto)
    exigir(j['soma']==311605 and len(j['dias'])==22)
    dump=(origem/'origem.dump').read_bytes()
    exigir(sha(dump)==j['origem'])
    esperados=[]
    def registros():
        for x,b,t in p.fontes(origem/'objetos'):
            esperados.append((x['dia'],x['sha256'],x['n']))
            yield x,b,t
    historico,antes=p.consolidar(registros(),destino)
    provas=p.conferir(destino,historico,esperados)
    exigir(provas['versoes']==26 and provas['datas']==24)
    exigir(set((x['dia'],x['sha256'],x['n']) for x in j['dias'])<=set(esperados))
    depois=p.volume(destino)
    exigir(depois<antes)
    partes=p.dividir(destino,dump)
    pacote=serializar(dict(m=j,historico=historico,versoes=esperados,partes=partes))
    p.gravar(destino/'copia.json',pacote)
    exigir(all(x.is_file() and not x.is_symlink() and x.stat().st_size<=p.PARTE for x in destino.iterdir()))
    log('envio',antes=antes,depois=depois,total=p.volume(destino),banco=len(dump),partes=len(partes),
        objetos=len(list(destino.iterdir())),**provas)
    print('PACOTE',sha(pacote),flush=True)

def abrir(pasta,selo):
    exigir(p.Leitor(pasta).privado)
    arq=pasta/'copia.json'
    exigir(not arq.is_symlink() and 0<arq.stat().st_size<=p.MAX_INVENTARIO)
    b=arq.read_bytes()
    exigir(sha(b)==selo)
    x=json.loads(b)
    dump=p.juntar(pasta,x['partes'])
    exigir(sha(dump)==x['m']['origem'])
    return x,dump

def recuperar(pasta,selo):
    x,dump=abrir(pasta,selo)
    m=x['m']
    med={}
    with cluster():
        exigir(not sql("select tablename from pg_tables where schemaname='public'"))
        p.gravar(B/'restaurar.dump',dump)
        with medir_banco(D,med,'restauracao'):
            restaurar_pg(B,'restaurar.dump',D)
            sql('analyze;select _validar_aberta();select _conferir_historico();')
        conferir(m,D,True)
        testes_acesso()
        cofre=Cofre('restaurados')
        esperados=[tuple(k) for k in x['versoes']]
        encontrados=[]
        ativos={(d['dia'],d['sha256']):d for d in m['dias']}
        multipartes=linhas=0
        for info,bruto in p.restaurar(pasta,x['historico']):
            d=info['dia']
            h=info['sha256']
            dados,n,t=p.arquivo.guardar(cofre,info,bruto)
            exigir(dados==bruto)
            encontrados.append((d,h,info['n']))
            if (d,h) in ativos:
                anterior=ativos.pop((d,h))
                exigir(n==anterior['partes'] and anterior['n']==info['n'])
                multipartes+=int(n>1)
                linhas+=info['n']
        exigir(not ativos and multipartes>=1 and linhas==311605 and sorted(encontrados)==sorted(esperados))
        with api('anon') as leitor:
            a,ms=ler_remarcacoes(leitor)
        exigir(len(a)==64)
        # As amostras do gerador têm IDs explícitos. Impedir que o próximo ID reutilize um valor arquivado.
        topo=int(sql('select max(id) from snapshots'))
        seq=int(sql('select last_value from entrada_snapshots_id_seq'))
        if seq<topo:
            sql(f"select setval('entrada_snapshots_id_seq',{topo},true)")
        exigir(int(sql("select nextval('entrada_snapshots_id_seq')"))>topo)
        # Reparo efetivo usando SOMENTE a cópia recebida da outra máquina.
        from conferir import recuperar as reparar
        cofre.pasta.rename(B/'objetos')
        cofre.pasta=B/'objetos'
        reparar(int(sys.argv[3]),cofre)
        conferir(m,D,True)
        with api('anon') as leitor:
            exigir(ler_remarcacoes(leitor)[0]==a)
        ajustado=med['restauracao']['pico']+379558709-int(sys.argv[3])
        exigir(ajustado<=415000000)
        log('outra_maquina',metrica=med,pico_projetado=ajustado,observacoes=linhas,ativas=len(m['dias']),
            tabela=len(m['assinaturas']),mercado=len(m['mercado']),versoes=len(encontrados),multipartes=multipartes,
            total=p.volume(pasta),id_ajustado=seq<topo,leitura_ms=ms,status='ok')

if __name__=='__main__':
    if not __debug__:raise RuntimeError('As verificações devem estar ativas.')
    if sys.argv[1]=='preparar':preparar(Path('/privado/copia'),Path('/envio'),sys.argv[2])
    elif sys.argv[1]=='receber':recuperar(Path('/envio'),sys.argv[2])
    else:raise ValueError('etapa desconhecida')
