from montar import *
import uuid
from concurrent.futures import ThreadPoolExecutor

def autorizar(r,cofre,hoje):
    anteriores=cofre.saida
    inicio=cofre.ocupado
    pendentes=r('_pendentes',{})
    for x in pendentes:arquivo.copiar(r,cofre,x['dia'])
    n=int(sql('select count(*) from entrada_snapshots'))
    assert r('_liberar_diario',{'d':hoje})==n
    return dict(pendentes=len(pendentes),novos=cofre.ocupado-inicio,baixados=cofre.saida-anteriores)
def coletar(r,primeira,hoje):
    segundo=hoje=='2026-12-16'
    marcas=range(1,15) if primeira else range(15,28)
    lotes=vistos=gravados=0
    for m in marcas:
        itens=[]
        for i in range(m,62322,27):
            fib=''.join(hashlib.md5(f'{i}/{j}'.encode()).hexdigest() for j in range(1,9))[:225]
            itens.append(dict(id_externo='p-'+str(i),url=None,titulo='Peça de teste '+str(i),
                categoria_site='Categoria '+str(i%8),imagem_url=None,preco_original=200,
                preco_atual=(100 if segundo else 120) if i%10==0 else (140 if segundo and i%10==5 else 160),grade_por_tamanho={'P':True,'M':True,'G':i%10==5},
                composicao=fib,ofertavel=True))
        for pos in range(0,len(itens),500):
            grupo=itens[pos:pos+500]
            pedido=dict(p_marca=m,p_dia=hoje,p_requisicao=str(uuid.uuid4()),p_itens=grupo)
            res=r('_gravar_lote_varejo',pedido)
            assert res['visitados']==len(grupo) and res['gravados']==sum(int(x['id_externo'][2:])%5==0 for x in grupo)
            if lotes==0:assert r('_gravar_lote_varejo',pedido)==res
            lotes+=1;vistos+=len(grupo);gravados+=res['gravados']
    filtro=f"marca_id between {marcas.start} and {marcas.stop-1} and id<=62321"
    # Oráculo independente para os efeitos da coleta na base sem agrupamento.
    sql(f"""update produtos set ultimo_preco_atual=case when id%10=0 then {100 if segundo else 120} else {140 if segundo else 160} end,
     ultima_grade=jsonb_build_object('P',true,'M',true,'G',id%10=5)
     where {filtro} and id%5=0;
     update estado_dos_produtos e set ultimo_avistamento_em='{hoje}',
     ultimo_snapshot_em=case when p.id%5=0 then date '{hoje}' else e.ultimo_snapshot_em end
     from produtos p where {filtro} and e.produto_id=p.id;
     insert into snapshots(produto_id,data,preco_original,preco_atual,composicao,grade_por_tamanho,ofertavel)
     select id,'{hoje}',200,ultimo_preco_atual,_fibra(id),ultima_grade,true from produtos
     where {filtro} and id%5=0 order by marca_id,id;""",C)
    for db in (C,D):
        sql(f"""insert into saude(data,fonte,marca_id,visitados,gravados,alertas)
        select '{hoje}','varejo',marca_id,count(*),count(*) filter(where id%5=0),'{{}}'
        from produtos where {filtro} group by marca_id""",db)
    log('coleta',marcas=len(marcas),lotes=lotes,vistos=vistos,gravados=gravados)
def ler_remarcacoes(a):
    t=time.monotonic()
    lista=a('eventos_recentes',dict(tipo_evento='remarcacao',limite=200))
    duracao=round((time.monotonic()-t)*1000)
    assert len(lista)==200 and len({x['id'] for x in lista})==200
    return sha(json.dumps(lista,sort_keys=True).encode()),duracao
def publicar(r):
    execucao=str(uuid.uuid4())
    assert r('preparar_stage_motor',{})['formato']=='lotes-v1'
    hashes=[]
    carga=[]
    for n,ini in enumerate(range(1,134961,500)):
        lote=[]
        for i in range(ini,min(134961,ini+500)):
            termos=[1+i%8,9+(i//8)%24]
            if i<=56115:termos.append(33+(i//192)%16)
            # Mudança controlada para testar a substituição das classificações de título.
            if i%500==0:termos[1]=9+(i//8+1)%24
            lote.append([i,'feminino_casual_br' if (i-1)%27<14 else 'catalogo_candidato_br',sorted('t'+str(k) for k in termos)])
        txt=json.dumps(lote,ensure_ascii=False)
        h=sha(txt.encode());hashes.append(h)
        reg=dict(execucao=execucao,numero=n,quantidade=len(lote),assinatura=h,itens=lote)
        r.enviar('POST','/motor_lotes',[reg])
        carga.append('\t'.join(map(str,[execucao,n,len(lote),h,txt])))
    selo=sha(''.join(hashes).encode())
    sql("select preparar_stage_motor();copy motor_lotes(execucao,numero,quantidade,assinatura,itens) from stdin;\n"+'\n'.join(carga)+
        f"\n\\.\nselect solicitar_publicacao_lotes('{execucao}',134960,'{selo}');",C)
    assert r('solicitar_publicacao_lotes',{'p_execucao':execucao,'p_total':134960,'p_selo':selo})['status']=='queued'
    sql(ler('manutencao'))
    assert sql("select count(*) from motor_lotes")=='270'
    def rodar(db):
        sql('select executar_proxima_publicacao_motor();',db)
        res=json.loads(sql(f"select json_build_object('situacao',status,'erro',erro,'dados',resultado) from motor_execucoes where execucao='{execucao}'",db))
        assert res['situacao']=='success',res
        assert sql('select count(*) from motor_lotes',db)=='0'
        return res['dados']
    with api('anon') as leitor,ThreadPoolExecutor(max_workers=2) as pool:
        antes,_=ler_remarcacoes(leitor)
        t=time.monotonic()
        controle=pool.submit(rodar,C)
        teste=pool.submit(rodar,D)
        leituras=[]
        while not teste.done() and len(leituras)<15:
            leituras.append(ler_remarcacoes(leitor))
            time.sleep(.5)
        novo=teste.result()
        duracao=round(time.monotonic()-t,3)
        ref=controle.result()
        depois,_=ler_remarcacoes(leitor)
        assert leituras and all(h in (antes,depois) for h,ms in leituras)
        log('concorrencia',segundos_ate_conferencia=duracao,mudou=antes!=depois,
                leituras=len(leituras),ms=[ms for h,ms in leituras])

    assert ref==novo,(ref,novo)
    log('motor',selo=selo,lotes=len(carga),resultado=novo)
def preparar_dia(r,cofre,hoje):
    if hoje=='2026-12-15':
        arquivo.copiar(r,cofre,'2026-12-14')
        assert r('_liberar_diario',{'d':'2026-12-14'})==20322
    else:
        assert sql("select count(*) from ponto_verificado where data='2026-12-15' and n=12464")=='1'
        # Mais de doze horas desde a prova anterior. O histórico fica intacto.
        sql("update respaldo set verificado=verificado-interval '24 hours'")
        negar("select _exigir_copia('2026-11-24',true)",'copia privada pendente')
    for db in (C,D):
        sql(f"create or replace function public._data_laboratorio() returns date language sql stable as $$select date '{hoje}'$$;",db)
    sql(ler('manutencao')+'\n'+ler('manutencao'))
    assert sql('select count(*) from entrada_snapshots')=='0'
    assert sql("select count(*) from diario_local where resultado='fechado'")==('1' if hoje=='2026-12-15' else '2')
def testes_acesso():
    for perfil in ['anon','authenticated']:
        with api(perfil) as a:
            for t in ['produto_termos','dicionario','blocos']:
                negado=a.enviar('GET','/'+t+'?limit=1',esperado=(401,403,404))
                assert negado['code'] in ('42501','PGRST205')
            assert len(a.enviar('GET','/eventos?select=id,tipo,produto_id,data,detalhe&limit=2'))==2
    log('perfis',negados=6,permitidos=2)
def rodar():
    cofre=Cofre('objetos')
    abertura=montar(cofre)
    testes_acesso()
    for dia,hoje in enumerate(('2026-12-15','2026-12-16')):
        if dia:
            anteriores=sql("select count(*) from respaldo")
            assert anteriores=='22'
            subprocess.run([PG/'pg_ctl','-D',B/'pg','-w','-l',B/'postgres.log','-m','fast','restart'],env=ENV,check=True)
            assert sql("select count(*) from respaldo")==anteriores
            cofre=Cofre('objetos')
            log('reinicio',provas=int(anteriores),ocupado=cofre.ocupado)
        with api() as r:
            assert len(r.enviar('GET','/produto_termos?select=produto_id,termo_id&produto_id=eq.1'))==4
            sufixo='_d2' if dia else ''
            with medir('manutencao'+sufixo,abertura):preparar_dia(r,cofre,hoje)
            for primeira in [True,False]:
                nome=('painel' if primeira else 'candidatas')+sufixo
                with medir(nome,abertura):
                    ant=r.bytes
                    coletar(r,primeira,hoje)
                    negar("select publicar_motor(gen_random_uuid(),134960)",'copia privada pendente')
                    if dia and primeira:
                        negar('select podar_snapshots(21)','copia privada pendente')
                        assert sql("select count(*) from snapshots where data='2026-11-24'")=='12464'
                    registro=autorizar(r,cofre,hoje)
                    assert registro['pendentes']==((6 if dia else 22) if primeira else 5)
                    publicar(r)
                    log('arquivo',rodada=nome,bytes_api=r.bytes-ant,**registro)
                from conferir import qualidade
                qualidade(primeira,hoje)
            assert sql('select count(*) from snapshots')=='311605'
            if dia:
                assert sql("select min(data),max(data) from snapshots")=='2026-11-25|2026-12-16'
                log('continuidade',datas=22,provas=int(sql('select count(*) from respaldo')),ocupado=cofre.ocupado)
    from conferir import recuperar
    recuperar(abertura,cofre)
if __name__=='__main__':
    with cluster():rodar()
