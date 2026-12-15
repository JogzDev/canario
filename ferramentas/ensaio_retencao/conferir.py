from montar import *
from concurrent.futures import ThreadPoolExecutor
CAMPOS={
'produtos':'*',
'produto_termos':'produto_id,termo_id,origem',
'estado_dos_produtos':'*',
'snapshots':'id,produto_id,data,preco_original,preco_atual,composicao,grade_por_tamanho,ofertavel',
'eventos':'produto_id,tipo,data,detalhe',
'series_semanais':"termo_id,segmento,fonte,semana,valor_bruto,z,n_amostra,meta-'computado_em'",
'indices_semanais':"termo_id,segmento,semana,indice,estado,pernas_ativas,n_pernas,meta-'computado_em'",
'curva_tamanhos':"termo_id,segmento,semana,sistema,faixa,rotulo,n_grades,n_pares,n_indisponivel,n_quebrou,share_indisponivel,meta-'computado_em',n_em_risco,taxa_quebra",
'sortimento_diario':'*',
'raridade_do_atributo':'categoria,termo_id,dimensao,pecas,pecas_na_dimensao,termos_na_dimensao,p_observado,p_prior,m,lambda,p_ajustado,peso,papel',
'observacoes_publicadas_do_painel':'segmento,observado_em,produtos_observados,marcas_observadas'}
def assinatura(db):
    s='\n'.join(f"""select '{t}',count(*),encode(sha256(coalesce(string_agg(h,''::bytea order by h),''::bytea)),'hex')
    from (select sha256(record_send(x)) h from (select {campos} from {t}) x) a;""" for t,campos in CAMPOS.items())
    return {k:(int(n),h) for k,n,h in (l.split('|') for l in sql(s,db).splitlines())}
def qualidade(primeira,hoje):
    with ThreadPoolExecutor(max_workers=2) as pool:a,b=pool.map(assinatura,[C,D])
    assert len(a)==11 and a==b,[(k,a[k],b[k]) for k in a if a[k]!=b[k]]
    assert all(n>0 for n,_ in a.values()),"conjunto vazio na comparação"
    assert sql('select count(distinct data),count(*)-count(distinct(produto_id,data)) from snapshots')=='22|0'
    assert sql("select count(*) from produto_termos where origem in ('manual','visao')")=='200'
    marcas=sql("select segmento,observado_em,produtos_observados,marcas_observadas from observacoes_publicadas_do_painel order by segmento").splitlines()
    assert len(marcas)==2 and marcas[0].endswith('|13') and marcas[1].endswith('|14')
    ontem='2026-12-14' if hoje=='2026-12-15' else '2026-12-15'
    assert marcas[1].split('|')[1]==hoje and marcas[0].split('|')[1]==(ontem if primeira else hoje)
    log('qualidade',primeira=primeira,contagens={k:x[0] for k,x in a.items()},sha256=sha(json.dumps(a,sort_keys=True).encode()),painel=marcas)
def recuperar(abertura,cofre):
    d='2026-12-13'
    def assinatura():
        return sql("""select encode(sha256(string_agg(record_send(s),''::bytea order by id)),'hex') from snapshots s""")
    antes=assinatura()
    info=json.loads(sql(f"select _exportar_recente('{d}')"))
    bruto,n,t=arquivo.ler(Cofre('objetos'),info)
    assert n==2 and info['n']==41999
    txt=arquivo.validar(bruto,info)
    assert '$dia$' not in txt
    sql(f"delete from historico_dia where data='{d}'")
    assert assinatura()!=antes
    negar('select podar_snapshots(21)','historico divergente')
    negar('select publicar_motor(gen_random_uuid(),134960)','historico divergente')
    negar(f"select _repor_dia('{d}','[]')",'copia divergente')
    recuperar_dia=f"select _repor_dia('{d}',$dia$"+txt+'$dia$)'
    with medir('reparo',abertura):
        assert sql(recuperar_dia)=='41999'
        assert sql(recuperar_dia)=='0'
    sql('select _conferir_historico();select _validar_aberta()')
    assert assinatura()==antes
    log('final',linhas=41999,partes=n,bytes=t,assinatura=antes,ocupado=cofre.ocupado,resultado='ok')
