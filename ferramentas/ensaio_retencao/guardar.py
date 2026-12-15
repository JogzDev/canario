"""Exportação independente em laboratório e provas de equivalência de todas as colunas."""
from banco import *
import gzip,re
from leitor import Leitor
import arquivo
from conferir import assinatura
def tabelas(db):
    return sql("select tablename from pg_tables where schemaname='public' order by 1",db).splitlines()
def fonte(t,compacto):
    assert re.fullmatch('[a-z_]+',t)
    if compacto and t=='eventos_dados':return '(select * from public.eventos_dados union all select * from arquivo_interno.eventos_recuperados)'
    return 'public.'+t
def assinaturas(nomes,db,compacto):
    s='\n'.join(f"""select '{t}',count(*),encode(sha256(coalesce(string_agg(h,''::bytea order by h),''::bytea)),'hex')
    from (select sha256(record_send(x)) h from (select * from {fonte(t,compacto)} as rel) x) a;""" for t in nomes)
    return {t:[int(n),h] for t,n,h in (l.split('|') for l in sql(s,db).splitlines())}
def exportar(nome,rel,db):
    s=f'copy (select * from {rel} as rel) to stdout (format binary);'
    z=subprocess.run(cmd(db),input=s.encode(),env=ENV,capture_output=True)
    assert not z.returncode,z.stderr.decode()[:140]
    return z.stdout
def seq(t,db):
    v=sql(f"select pg_get_serial_sequence('public.{t}','id')",db)
    assert re.fullmatch('public.[a-z_]+',v)
    return int(sql(f"select last_value from {v}",db))
def extrair(pasta):
    nomes=tabelas(C)
    assert set(['snapshots','produto_termos','eventos_dados','motor_lotes']).issubset(nomes)
    print('Tabelas',len(nomes))
    dados=dict(schema=sha((pasta/'anterior.dump').read_bytes()),origem=sha((pasta/'origem.dump').read_bytes()),chaves={},dias=[],arquivos={},soma=0)
    dados['assinaturas']=assinaturas(nomes,D,True)
    dados['mercado']=assinatura(D)
    dados['tamanhos']={k:int(v) for k,v in (l.split('|') for l in sql("select relname,pg_total_relation_size(oid) from pg_class where relnamespace in ('public'::regnamespace,'arquivo_interno'::regnamespace) and relkind='r' order by 1").splitlines())}
    print('Assinaturas',len(dados['assinaturas']))
    ids=sql("select table_name from information_schema.columns where table_schema='public' and column_name='id' and is_identity='YES' order by 1",C).splitlines()
    for t in ids:
        dados['chaves'][t]=seq('entrada_snapshots' if t=='snapshots' else t,D)
    for nome in nomes:
        if nome=='snapshots':continue
        bruto=exportar(nome,fonte(nome,True),D)
        dados['arquivos'][nome]=sha(bruto)
        (pasta/(nome+'.bin.gz')).write_bytes(gzip.compress(bruto,compresslevel=2,mtime=0))
    pasta_obj=Leitor(pasta/'objetos')
    for linha in sql("""select data,count(*),encode(sha256(convert_to(string_agg(row_to_json(x)::text||chr(10),'' order by id),'utf8')),'hex')
    from public.snapshots x group by data order by data""").splitlines():
        dia,n,h=linha.split('|')
        info=dict(dia=dia,n=int(n),sha256=h)
        bruto,partes,volume=arquivo.ler(pasta_obj,info)
        info.update(partes=partes,bytes=volume)
        dados['dias'].append(info)
        dados['soma']+=int(n)
    assert len(dados['dias'])==22 and dados['soma']==311605
    assert any(r['partes']>1 for r in dados['dias'])
    manifesto=json.dumps(dados,sort_keys=True,ensure_ascii=False,indent=2).encode()
    (pasta/'manifesto.json').write_bytes(manifesto)
    print('SELO',sha(manifesto))
