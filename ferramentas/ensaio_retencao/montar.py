from banco import *
import arquivo
class Cofre:
    privado=True
    def __init__(self,nome):
        self.pasta=B/nome
        self.pasta.mkdir(mode=0o700,exist_ok=True)
        self.saida=0
    def existe(self,k):return (self.pasta/k).is_file()
    def ler(self,k):
        v=(self.pasta/k).read_bytes();self.saida+=len(v);return v
    @property
    def ocupado(self):return sum(f.stat().st_size for f in self.pasta.glob('*/*'))
    def criar(self,k,v):
        f=self.pasta/k
        f.parent.mkdir(mode=0o700,exist_ok=True)
        with f.open('xb') as s:s.write(v)
def restaurar(d,bruto):
    assert bruto.endswith(b'\n') and b'\\.\n' not in bruto
    r=sql("""begin;create temp table copia(item json) on commit drop;
    copy copia from stdin with (format csv,quote E'\\x01',delimiter E'\\x02');
"""+bruto.decode()+"""\\.
    insert into snapshots select t.* from copia cross join lateral json_populate_record(null::snapshots,item) t;
    commit;
    select count(*),encode(sha256(convert_to(string_agg(row_to_json(s)::text||chr(10),'' order by id),'utf8')),'hex')
    from snapshots s where data='"""+d+"';",V)
    assert r==str(bruto.count(b'\n'))+'|'+sha(bruto)
def prova(cofre):
    valores=[]
    for d in ('2026-12-13','2026-12-14'):
        b=sql("select row_to_json(s) from snapshots s where data='"+d+"' order by id").encode()+b'\n'
        m={'n':b.count(b'\n'),'dia':d,'sha256':sha(b)}
        x,n,t=arquivo.guardar(cofre,m,b)
        assert x==b
        if d.endswith('13'):
            assert t>5000000 and n>=2
            _,idx,prefixo=arquivo.nomes(m)
            a=cofre.pasta/(prefixo+'0.jsonl.gz')
            antigo=a.read_bytes()
            for conteudo in [None,antigo[:-8],cofre.ler(prefixo+'1.jsonl.gz')]:
                if conteudo is None:a.unlink()
                else:a.write_bytes(conteudo)
                try:arquivo.ler(cofre,m)
                except (OSError,ValueError,EOFError):pass
                else:raise AssertionError('parte inválida aceita')
            a.write_bytes(antigo)
        lido=arquivo.ler(Cofre('objetos'),m)[0]
        restaurar(d,lido)
        log('restauracao',dia=d,linhas=m['n'],bruto=len(b),partes=n,compactado=t,sha256=sha(lido))
        valores.append("('%s',%d,'%s',clock_timestamp())"%(d,m['n'],m['sha256']))
    return "create temp table prova_recente(data date primary key,n bigint,h text,conferida timestamptz);insert into prova_recente values "+','.join(valores)+';\n'
def montar(cofre):
    p32=Path(os.environ['P32']).read_bytes()
    assert sha(p32)=='ceddea5a3f4293693ebf3eafc6d9bf0fc76f2224a06090dd61af5cc5a5dcc977'
    sql(ler('estrutura'),V)
    sql('alter table snapshots add primary key(id),add unique(produto_id,data);',V)
    sql(ler('estrutura')+'\n'+ler('gerar')+'\n'+ler('indices'))
    sql("revoke all on all functions in schema public from public;grant usage on schema public to anon,authenticated,service_role;grant select on produtos,marcas,termos,snapshots,estado_dos_produtos,motor_execucoes to service_role;")
    sql('begin;'+p32.decode()+'commit;')
    sql(ler('perfis'))
    sql('vacuum analyze;')
    sql('create database '+C+' template '+D,'postgres')
    abertura=tamanho()
    log('inicio',bytes=abertura,versao=sql('show server_version'),p32=sha(p32))
    pacote=prova(cofre)
    with medir('conversao',abertura):
        sql(pacote+ler('integrada'))
    assert sql('select count(*) from produto_termos')=='326235'
    with medir('janela_cheia',abertura):
        for de in range(2,22,4):
            sql(ler('janela').replace('2,21',f'{de},{de+3}')+"""
        select gravar_blocos('origem_ret','2026-12-13');""")
        sql("""
        insert into manifesto_dias select * from selos_atuais where data<'2026-12-13';
        select _conferir_historico();select _validar_aberta();analyze;""")
    sql("""create function public._data_laboratorio() returns date language sql stable as $$select date '2026-12-14'$$;"""+ler('janela')+"""
        insert into snapshots select * from origem_ret;analyze;""",C)
    assert sql("select count(*) from snapshots")==sql("select count(*) from snapshots",C)
    log('base',linhas=sql('select count(*),count(distinct data) from snapshots'))
    return abertura
if __name__=='__main__':
    with cluster():montar(Cofre('objetos'))
