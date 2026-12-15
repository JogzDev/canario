-- Todos os dados são gerados nesta sessão. As lojas não existem.
insert into marcas(id,nome,dominio,plataforma,segmento,papel,status_teste)
 select i,'Teste '||i,i||'.invalid','shopify',
 case when i<=14 then 'feminino_casual_br' else 'catalogo_candidato_br' end,
 'nucleo','shopify' from generate_series(1,27) i;
insert into termos(id,rotulo,dimensao,exclusiva,status)
 select 't'||i,'Termo '||i,case when i<=8 then 'categoria' when i<=32 then 'cor' else 'estampa' end,true,'aprovado'
 from generate_series(1,48) i;
create function public._fibra(p bigint) returns text language sql immutable strict as $$
 select left(string_agg(md5(p::text||'/'||j::text),'' order by j),225) from generate_series(1,8) j
$$;
insert into produtos(id,marca_id,id_externo,titulo,categoria_site,segmento,primeiro_avistamento,ultimo_preco_original,ultimo_preco_atual,ultima_grade)
 select i,m.id,'p-'||i,'Peça de teste '||i,'Categoria '||(i%8),m.segmento,date '2026-07-20',200,160,
 '{"P":true,"M":true,"G":false}'::jsonb
 from generate_series(1,134960) i join marcas m on m.id=(i-1)%27+1 order by i;
insert into produto_termos
 select i, 't'||k, 'titulo' from generate_series(1,134960) i
 cross join lateral (values (1+i%8),(9+(i/8)%24),(33+(i/192)%16)) t(k)
 where k<=32 or i<=56115;
insert into produto_termos select i, 't'||(1+(i+1)%8),
 case when i<=100 then 'manual' else 'visao' end from generate_series(1,200)i;
insert into estado_dos_produtos
 select id,d,true,d from produtos
 cross join lateral (select case when id<=41999 then date '2026-12-13' when id<=62321 then date '2026-12-14'
 else date '2026-09-20' end d) v order by id;
insert into snapshots (id,produto_id,data,preco_original,preco_atual,composicao,grade_por_tamanho,capturado_em,ofertavel)
 select p.id,p.id,e.ultimo_snapshot_em,200,160,_fibra(p.id),p.ultima_grade,
 e.ultimo_snapshot_em::timestamptz+p.id*interval '1 millisecond',true
 from produtos p join estado_dos_produtos e on e.produto_id=p.id where p.id<=62321 order by p.id;
insert into eventos_dados(id,produto_id,tipo,data,detalhe)
 select i,1+(i-1)%134960,case when i>62321 and i<=134960 then 'saida_de_linha' else 'remarcacao' end,
 date '2026-10-01'+(i/134960),jsonb_build_object('sequencia',i,'teste',true)
 from generate_series(1,170324)i;
insert into saude(data,fonte,marca_id,visitados,gravados,alertas)
 select date '2026-12-14','varejo',i,2308,700,'{}' from generate_series(1,27)i;
insert into observacoes_publicadas_do_painel(segmento,observado_em,produtos_observados,marcas_observadas)
 select segmento,date '2026-12-14',count(*),count(distinct marca_id) from produtos
 where id between 42000 and 62321 group by segmento;

-- Série com as duas fontes de confirmação e uma perna de contexto.
insert into denominador_editorial
 select 'editorial_br',date '2026-12-14'-7*s,1200,300 from generate_series(0,215)s;
insert into series_semanais_dados(termo_id,segmento,fonte,semana,valor_bruto,n_amostra,meta)
 select 't'||i,'feminino_casual_br',f,date '2026-12-14'-7*s,
  1+(s*3+i)%97,15+(i+5*s)%42,jsonb_build_object('simulado',true)
 from generate_series(1,48)i cross join generate_series(0,215)s
 cross join unnest(array['busca','editorial_br','editorial_intl'])f;
