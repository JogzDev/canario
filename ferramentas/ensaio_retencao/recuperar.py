"""Um executor novo só recebe as cópias seladas e o esquema anterior."""
from guardar import *
from leitor import Leitor
from pathlib import Path
import contextlib,os,sys,time
BASE=Path(__file__).parent.resolve()
def ler_manifesto(pasta,esperado):
    assert Leitor(pasta).privado
    manifesto=(pasta/'manifesto.json').read_bytes()
    assert sha(manifesto)==esperado
    j=json.loads(manifesto)
    assert len(j['dias'])==len(set(x['dia'] for x in j['dias']))==22
    assert sum(x['n'] for x in j['dias'])==j['soma']==311605
    assert sha((pasta/'anterior.dump').read_bytes())==j['schema']
    for t,h in j['arquivos'].items():
        assert re.fullmatch('[a-z_]+',t) and sha(gzip.decompress((pasta/(t+'.bin.gz')).read_bytes()))==h
    cofre=Leitor(pasta/'objetos')
    for x in j['dias']:
        bruto,partes,volume=arquivo.ler(cofre,x)
        assert partes==x['partes'] and volume==x['bytes']
    return j
def restaurar_pg(pasta,nome,db,*opts):
    assert db in (D,C,V)
    r=subprocess.run([PG/'pg_restore','--exit-on-error','--no-owner','-h',B,'-p','54611','-U','lab','-d',db,*opts,pasta/nome],env=ENV,capture_output=True)
    if r.returncode:raise RuntimeError(r.stderr.decode()[:550])
def observacoes(cofre,m,db):
    for item in m['dias']:
        bruto,partes,volume=arquivo.ler(cofre,item)
        dia=item['dia']
        assert partes==item['partes'] and volume==item['bytes']
        assert b'\\.\n' not in bruto and b'\001' not in bruto and b'\002' not in bruto
        resultado=sql("""begin;create temp table copia(item json) on commit drop;
        copy copia from stdin with(format csv,quote E'\\x01',delimiter E'\\x02');
"""+bruto.decode()+"""\\.
        insert into snapshots select t.* from copia cross join lateral json_populate_record(null::snapshots,item) t;
        select count(*),encode(sha256(convert_to(string_agg(row_to_json(s)::text||chr(10),'' order by id),'UTF8')),'hex') from snapshots s where data='"""+dia+"';commit;",db)
        assert resultado==str(item['n'])+'|'+item['sha256']
def ler_tamanho(db):
    return int(sql("select pg_database_size(current_database())",db))
@contextlib.contextmanager
def medir_banco(db,med,nome):
    with (B/'picos').open('wb') as s:
        proc=subprocess.Popen(cmd(db),env=ENV,stdin=subprocess.PIPE,stdout=s)
        proc.stdin.write(b"select extract(epoch from clock_timestamp()),pg_database_size(current_database());\n\\watch 0.06\n")
        proc.stdin.flush()
        inicio=ler_tamanho(db)
        try:yield
        finally:
            proc.terminate();proc.wait(5); proc.stdin.close()
    fim=ler_tamanho(db)
    a=[l.split('|') for l in (B/'picos').read_text().splitlines() if '|' in l]
    assert a
    med[nome]=dict(inicio=inicio,fim=fim,pico=max([inicio,fim]+[int(z[1]) for z in a]),amostras=len(a),intervalo=round(max([0]+[float(y[0])-float(x[0]) for x,y in zip(a,a[1:])]),4))
    print(nome,med[nome])
def importar(pasta,m,db,med):
    with medir_banco(db,med,'dados'):
        restaurar_pg(pasta,'anterior.dump',db,'--section=pre-data')
        assert set(tabelas(db))==set(m['assinaturas'])
        sql("insert into cron.job(jobid,jobname) values(1,'canario-motor-dispatcher')",db)
        for t,h in m['arquivos'].items():
            b=gzip.decompress((pasta/(t+'.bin.gz')).read_bytes())
            assert sha(b)==h
            r=subprocess.run(cmd(db)+['-c',f'copy public.{t} from stdin (format binary)'],input=b,env=ENV,capture_output=True)
            if r.returncode:raise RuntimeError(t+':'+r.stderr.decode()[:300])
        observacoes(Leitor(pasta/'objetos'),m,db)
        for nome,v in m['chaves'].items():
            r=sql(f"select setval(pg_get_serial_sequence('public.{nome}','id'),greatest({int(v)},coalesce(max(id),1)),true) from public.{nome}",db)
            assert int(r)>=v
    with medir_banco(db,med,'indices'):
        restaurar_pg(pasta,'anterior.dump',db,'--section=post-data')
        sql("analyze;",db)
def conferir(m,db,compacto=False):
    ass=assinaturas(list(m['assinaturas']),db,compacto)
    assert ass==m['assinaturas'],[t for t in ass if ass[t]!=m['assinaturas'][t]]
    assert json.loads(json.dumps(assinatura(db)))==m['mercado']
    assert sql("select count(*),count(distinct (produto_id,data)),count(distinct id),count(distinct data) from snapshots",db)=='311605|311605|311605|22'
    assert sql("select count(*) from produto_termos where origem in ('manual','visao')",db)=='200'
    print('iguais',len(ass),len(m['mercado']))
def perfil(db):
    return {r:int(t) for r,t in (k.split('|') for k in sql("select relname,pg_total_relation_size(oid) from pg_class where relnamespace='public'::regnamespace and relkind='r' order by 1",db).splitlines())}
def inverter(pasta,esperado):
    m=ler_manifesto(pasta,esperado)
    med={}
    with cluster():
        assert not tabelas(D)
        importar(pasta,m,D,med)
        conferir(m,D)
        assert sql("select count(*) from pg_constraint where not convalidated and connamespace='public'::regnamespace")=='0'
        assert sql("select count(*) from pg_index i join pg_class c on c.oid=i.indrelid where not i.indisvalid and c.relnamespace='public'::regnamespace")=='0'
        assert sql("select count(*) from pg_class where relname in ('snapshots','produto_termos','eventos_dados') and relkind='r'")=='3'
        med['tamanhos']=perfil(D)
        med['status']='ok'
        log('anterior',metrica=med,tabelas=len(m['assinaturas']),mercado=len(m['mercado']),linhas=m['soma'],datas=len(m['dias']))
if __name__=='__main__':
    pasta=Path('/privado/copia')
    assert not (pasta/'origem.dump').exists()
    inverter(pasta,sys.argv[1])
