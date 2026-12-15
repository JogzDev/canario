begin;
 do $$begin
 if current_database() not like 'labretapi%' or current_user<>'lab' or inet_server_addr() is not null then raise exception 'apenas laboratório';end if;
 if not pg_try_advisory_xact_lock(hashtextextended('canario:versao-coleta',0)) or not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running'))
 or exists(select from public.motor_lotes) then raise exception 'aguardar coleta ou motor'; end if;
 if pg_database_size(current_database()) + 163742850 + 6438912 + 12000000>415000000 then raise exception 'reserva insuficiente';end if;
 end$$;
 set local lock_timeout='1s';

 do $$begin if current_database() not like 'labretapi%' or inet_server_addr() is not null or current_user<>'lab'
 then raise exception 'somente ensaio';end if;end$$;
 set local lock_timeout='1s';
 do $$begin
 if not pg_try_advisory_xact_lock(hashtextextended('canario:versao-coleta',0))
 or not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running'))
 then raise exception 'aguardar coleta ou motor'; end if;end$$;
 lock table public.produtos,public.motor_lotes,public.motor_produtos_stage,public.motor_termos_stage in share row exclusive mode nowait;
 do $$begin
 if exists(select from public.motor_lotes) or exists(select from public.motor_produtos_stage) or exists(select from public.motor_termos_stage)
 then raise exception 'lotes pendentes';end if;end$$;
 lock table public.produto_termos in access exclusive mode nowait;
 create table public.grupos_titulo(termo_id text references public.termos(id) not null,bloco bigint not null,ids bigint[] not null,
 primary key(termo_id,bloco),check(cardinality(ids) between 1 and 8192 and array_position(ids,null) is null));
 alter table public.grupos_titulo enable row level security;
 revoke all on public.grupos_titulo from public,anon,authenticated,service_role;
 insert into public.grupos_titulo
 select termo_id,produto_id/8192,array_agg(produto_id order by produto_id) from public.produto_termos where origem='titulo' group by 1,2;
 do $$begin
 if exists((select produto_id,termo_id from produto_termos where origem='titulo' except all select unnest(ids),termo_id from grupos_titulo)
 union all (select unnest(ids),termo_id from grupos_titulo except all select produto_id,termo_id from produto_termos where origem='titulo'))
 then raise exception 'título divergente';end if;end$$;
 create temp table autorais on commit drop as select * from public.produto_termos where origem<>'titulo';
 alter table public.produto_termos rename to vinculos_autorais;
 truncate public.vinculos_autorais;
 alter table public.vinculos_autorais add constraint somente_autorais check(origem<>'titulo');
 insert into public.vinculos_autorais select * from autorais;
 create view public.produto_termos with(security_invoker=true) as
 select produto_id,termo_id,origem from public.vinculos_autorais
 union all select unnest(ids) produto_id,termo_id,'titulo'::text origem from public.grupos_titulo;
 revoke all on public.produto_termos from public,anon,authenticated,service_role;
 create function public.referencia_de_titulo() returns trigger language plpgsql security definer set search_path=pg_catalog as $$
 begin
 if (tg_op='DELETE' or old.id<>new.id) and exists(select from public.grupos_titulo where bloco=old.id/8192 and old.id=any(ids))
 then raise exception 'produto tem título classificado';end if;
 if tg_op='DELETE' then return old;end if;return new;end$$;
 revoke all on function public.referencia_de_titulo() from public,anon,authenticated,service_role;
 create trigger conferir_titulos before delete or update of id on public.produtos for each row execute function public.referencia_de_titulo();
 analyze public.grupos_titulo;
 create or replace function public.aplicar_lotes(e uuid,n integer) returns jsonb language plpgsql
set search_path=public,pg_temp as $$
declare
 total integer; distintos integer; ligacoes integer; inconsistentes integer;
 atualizados integer; gravados integer; apagados integer; invalidos integer;
begin
 perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
 lock table public.motor_lotes, public.produtos in share row exclusive mode nowait;
 perform public.validar_lotes(e,n,(select selo from public.motor_execucoes where execucao=e));
 -- Não aceitar a saída de outro lote, ID desconhecido ou duplicado, marca em outro painel,
 -- termo repetido ou ausente do vocabulário. Todo erro reverte a mesma transação.
 if n<>(select count(*) from public.produtos) then raise exception 'universo divergente'; end if;
 with entradas as materialized (
   select (x->>0)::bigint produto_id,x->>1 segmento,x->2 chaves,
     jsonb_typeof(x)='array' and jsonb_array_length(x)=3
     and jsonb_typeof(x->0)='number' and jsonb_typeof(x->1) in ('null','string')
     and jsonb_typeof(x->2)='array' ok
   from public.motor_lotes l cross join lateral jsonb_array_elements(l.itens) a(x)
   where l.execucao=e)
 select count(*),count(distinct s.produto_id),
   count(*) filter(where s.ok is not true or p.id is null or (s.segmento is not null and s.segmento is distinct from m.segmento))
 into total,distintos,inconsistentes
 from entradas s left join public.produtos p on p.id=s.produto_id left join public.marcas m on p.marca_id=m.id;
 if total<>n or distintos<>n or inconsistentes<>0 then raise exception 'produtos ou segmentos inconsistentes'; end if;


 -- Origem manual e de visão nunca passa pela substituição dos títulos.
 lock table public.grupos_titulo in share row exclusive mode;
 drop table if exists pg_temp.grupos_do_dia;
 create temporary table grupos_do_dia on commit drop as
 with itens as (
  select (x->>0)::bigint produto_id, y #>> '{}' termo_id, jsonb_typeof(y)='string' ok
  from public.motor_lotes l cross join lateral jsonb_array_elements(l.itens) a(x)
  cross join lateral jsonb_array_elements(x->2) b(y) where l.execucao=e)
 select termo_id,produto_id/8192 bloco,array_agg(produto_id order by produto_id) ids,
 bool_and(ok) and count(*)=count(distinct produto_id) valido from itens group by 1,2;
 select coalesce(sum(cardinality(s.ids)),0),count(*) filter(where s.valido is not true or t.id is null)
 into ligacoes,invalidos from pg_temp.grupos_do_dia s left join public.termos t on t.id=s.termo_id;
 if invalidos<>0 then raise exception 'vínculos repetidos ou inválidos';end if;
 analyze pg_temp.grupos_do_dia;
  with anterior as materialized (select termo_id,unnest(ids) produto_id from public.grupos_titulo)
 select count(*) filter(where anterior.produto_id is null),count(*) filter(where novo.produto_id is null)
 into gravados,apagados from anterior full join (select termo_id,unnest(ids) produto_id from pg_temp.grupos_do_dia) novo using(produto_id,termo_id);
 with lotes as materialized (select termo_id,bloco,ids from pg_temp.grupos_do_dia ), antigas as (
  delete from public.grupos_titulo a where not exists(select from lotes l where l.termo_id=a.termo_id and l.bloco=a.bloco)
 ) insert into public.grupos_titulo as a select * from lotes
 on conflict(termo_id,bloco) do update set ids=excluded.ids where a.ids is distinct from excluded.ids;
 if exists((select unnest(ids),termo_id from pg_temp.grupos_do_dia except all select unnest(ids),termo_id from public.grupos_titulo)
 union all (select unnest(ids),termo_id from public.grupos_titulo except all select unnest(ids),termo_id from pg_temp.grupos_do_dia))
 then raise exception 'vínculos alterados';end if;
  with propostas as materialized (
   select (x->>0)::bigint produto_id,x->>1 segmento
   from public.motor_lotes l cross join lateral jsonb_array_elements(l.itens) a(x)
   where l.execucao=e)
 update public.produtos p set segmento=s.segmento from propostas s
 where p.id=s.produto_id and p.segmento is distinct from s.segmento;
 get diagnostics atualizados=row_count;
 truncate public.motor_lotes;
 return jsonb_build_object('produtos',total,'produtos_alterados',atualizados,'ligacoes',ligacoes,
   'ligacoes_inseridas',gravados,'ligacoes_removidas',apagados);
end $$;


 revoke all on public.vinculos_autorais,public.grupos_titulo,public.produto_termos from public,anon,authenticated,service_role;
 grant select on public.vinculos_autorais,public.grupos_titulo,public.produto_termos to service_role;
 revoke execute on function public.publicar_motor(uuid,integer),public.publicar_atributos(uuid,integer),public.solicitar_publicacao_motor(uuid,integer) from public,anon,authenticated,service_role;

create function public.termos_da_peca(p bigint) returns table(produto_id bigint,termo_id text,origem text)
      language sql stable security invoker set search_path=pg_catalog as $$
       select * from public.vinculos_autorais v where v.produto_id=p
       union all select p,t.termo_id,'titulo'::text from public.grupos_titulo t
       where t.bloco=p/8192 and p=any(t.ids)
      $$; revoke all on function public.termos_da_peca(bigint) from public,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.candidatas_da_leitura(p_categorias text[], p_atributos text[], p_sinais text[], p_vetos text[] DEFAULT '{}'::text[], p_limite integer DEFAULT 60)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  painel date;
  sinais text[] := public._texto_da_leitura(p_sinais);
  vetos text[] := public._texto_da_leitura(p_vetos);
  atributos text[] := coalesce(p_atributos, '{}');
  limite integer := least(greatest(coalesce(p_limite, 60), 1), 100);
  resultado jsonb;
begin
  if coalesce(cardinality(p_sinais), 0) > 12 or coalesce(cardinality(p_vetos), 0) > 12
     or coalesce(cardinality(p_categorias), 0) > 8 or cardinality(atributos) > 6 then
    raise exception 'leitura: no maximo 12 sinais, 12 vetos, 8 categorias e 6 atributos'
      using errcode = '22023';
  end if;
  -- Sem sinal de texto a busca precisa de outro recorte: categoria ou atributo.
  if cardinality(sinais) = 0
     and (coalesce(cardinality(p_categorias), 0) = 0 or cardinality(atributos) = 0) then
    raise exception 'leitura: sem sinal de texto, informe categoria e atributo'
      using errcode = '22023';
  end if;

  select o.observado_em into painel
  from public.observacoes_publicadas_do_painel o
  where o.segmento = 'feminino_casual_br';
  if painel is null then
    return jsonb_build_object('painel_observado_em', null, 'total', 0, 'pecas', '[]'::jsonb);
  end if;

  with filtrados as materialized (
    select pt.produto_id from public.produto_termos pt
     where pt.termo_id=any(p_categorias) or pt.termo_id=any(atributos)
     group by pt.produto_id
     having (coalesce(cardinality(p_categorias),0)=0 or bool_or(pt.termo_id=any(p_categorias)))
        and count(distinct pt.termo_id) filter(where pt.termo_id=any(atributos))
             =(select count(*) from (select distinct unnest(atributos)) a)
  ), ativos as (
    select p.id, p.titulo, p.url, p.imagem_url, p.marca_id,
           p.ultimo_preco_atual, p.ultimo_preco_original,
           ep.ultimo_avistamento_em,
           lower(public.unaccent(p.titulo)) as t
    from public.produtos p
    join public.estado_dos_produtos ep on ep.produto_id = p.id
    where p.segmento = 'feminino_casual_br'
      and ep.ofertavel is true
      and ep.ultimo_avistamento_em between painel - 7 and painel
      and not exists (select 1 from public.produtos_de_catalogo_aposentado ca
                       where ca.produto_id = p.id)
      and ((coalesce(cardinality(p_categorias),0)=0 and cardinality(atributos)=0)
        or p.id in (select produto_id from filtrados))
  ), casados as (
    select a.*,
           (select count(*) from unnest(sinais) s where a.t like s) as forca
    from ativos a
    where (cardinality(sinais) = 0 or a.t like any (sinais))
      and not (a.t like any (vetos))
  )
  select jsonb_build_object(
    'painel_observado_em', painel,
    'total', (select count(*) from casados),
    'pecas', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', c.id, 'titulo', c.titulo, 'marca', m.nome,
               'preco', c.ultimo_preco_atual, 'preco_original', c.ultimo_preco_original,
               'imagem_url', c.imagem_url,
               'url', public.url_publica_produto(c.url, m.nome),
               'visto_em', c.ultimo_avistamento_em, 'sinais_casados', c.forca)
             order by c.forca desc, c.ultimo_avistamento_em desc, c.id)
      from (select * from casados
            order by forca desc, ultimo_avistamento_em desc, id
            limit limite) c
      join public.marcas m on m.id = c.marca_id), '[]'::jsonb))
  into resultado;
  return resultado;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.produto_do_painel_por_url(p_url text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  limpa text;
  candidatas text[];
  v_produto_id bigint;
  resultado jsonb;
begin
  if p_url is null or length(p_url) > 2048 or p_url !~ '^https://[^/]+/' then
    return null;
  end if;
  limpa := rtrim(split_part(p_url, '?', 1), '/');
  candidatas := array[limpa, limpa || '/'];
  if limpa ~ '^https://secure\.farmrio\.com\.br/' then
    candidatas := candidatas || array[
      regexp_replace(limpa, '^https://secure\.farmrio\.com\.br', 'https://www.farmrio.com.br'),
      regexp_replace(limpa, '^https://secure\.farmrio\.com\.br', 'https://www.farmrio.com.br') || '/'
    ];
  end if;
  select p.id into v_produto_id
  from public.produtos p
  where p.url = any(candidatas)
    and p.segmento in ('feminino_casual_br', 'catalogo_candidato_br')
  order by p.id desc
  limit 1;
  if v_produto_id is null then return null; end if;
  select jsonb_build_object(
    'id', p.id, 'title', p.titulo, 'brand', m.nome,
    'image_url', p.imagem_url, 'price', p.ultimo_preco_atual,
    'term_ids', coalesce((
      select jsonb_agg(pt.termo_id order by pt.termo_id)
      from public.termos_da_peca(p.id) pt
      join public.termos t on t.id = pt.termo_id
      where pt.produto_id = p.id and t.status = 'aprovado'
    ), '[]'::jsonb)
  ) into resultado
  from public.produtos p
  join public.marcas m on m.id = p.marca_id
  join public.estado_dos_produtos ep on ep.produto_id = p.id
  where p.id = v_produto_id
    and ep.ofertavel is true
    and ep.ultimo_avistamento_em >= current_date - 7;
  return resultado;
end;
$function$
;
 do $$begin if pg_database_size(current_database())+163742850+6438912>415000000 then raise exception 'orçamento ultrapassado';end if;end$$;
 commit;
begin;
 do $$begin
 if current_database() not like 'labretapi%' or current_user<>'lab' or inet_server_addr() is not null then raise exception 'apenas laboratório';end if;
 if not pg_try_advisory_xact_lock(hashtextextended('canario:versao-coleta',0)) or not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running'))
 or exists(select from public.motor_lotes) then raise exception 'aguardar coleta ou motor'; end if;
 if pg_database_size(current_database()) + 163742850 + 6438912 + 4000000>415000000 then raise exception 'reserva insuficiente';end if;
 end$$;
 set local lock_timeout='1s';

do $$begin
 if current_database() not like 'labretapi%' or current_user<>'lab' or inet_server_addr() is not null then raise exception 'apenas laboratório';end if;
 if not pg_try_advisory_xact_lock(hashtextextended('canario:versao-coleta',0))
 or not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running'))
 then raise exception 'aguardar coleta ou motor';end if;
end$$;
do $$begin
 if not pg_try_advisory_xact_lock(hashtextextended('canario:versao-coleta',0))
 or not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running'))
 then raise exception 'aguardar coleta ou motor'; end if;end$$;
 lock table public.produtos,public.motor_lotes,public.motor_produtos_stage,public.motor_termos_stage in share row exclusive mode nowait;
 do $$begin
 if exists(select from public.motor_lotes) or exists(select from public.motor_produtos_stage) or exists(select from public.motor_termos_stage)
 then raise exception 'lotes pendentes';end if;end$$;
 set local lock_timeout='1s';
set local statement_timeout='12s';
set local enable_nestloop=off;
lock table public.produtos,public.estado_dos_produtos,public.snapshots in access exclusive mode nowait;
revoke insert,update,delete,truncate on public.produtos,public.estado_dos_produtos,public.snapshots from public,anon,authenticated,service_role;
do $$declare desde date;
begin
 select min(data) into desde from public.snapshots;
 if exists(with obs as materialized (select * from public.snapshots) select from public.estado_dos_produtos e join public.produtos p on p.id=e.produto_id
 left join obs s on s.produto_id=e.produto_id and s.data=e.ultimo_snapshot_em
 where e.ultimo_snapshot_em>=desde and (s.id is null or (s.preco_original,s.preco_atual,s.grade_por_tamanho,s.ofertavel)
 is distinct from (p.ultimo_preco_original,p.ultimo_preco_atual,p.ultima_grade,e.ofertavel)))
 or exists(select from public.produtos p where p.primeiro_avistamento>=desde and not exists(select from public.estado_dos_produtos e where e.produto_id=p.id))
 then raise exception 'estado parcial da coleta anterior';end if;
end$$;

do $$begin
 if current_database() not like 'labretapi%' or current_user<>'lab' or inet_server_addr() is not null
 then raise exception 'apenas laboratorio';end if;
end$$;
create table public.recibos_varejo(
 requisicao uuid primary key, marca_id bigint not null, dia date not null, selo bytea not null,
 resposta jsonb not null, criado_em timestamptz not null default now()
);
alter table public.recibos_varejo enable row level security;
revoke all on public.recibos_varejo from public,service_role,authenticated,anon;
create function public._data_laboratorio() returns date language sql stable as $$select date '2026-12-14'$$;
revoke all on function public._data_laboratorio() from public;
create or replace function public._gravar_lote_varejo(p_marca bigint,p_dia date,p_requisicao uuid,p_itens jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,pg_temp as $fn$
declare
 assinatura bytea;
 recibo public.recibos_varejo%rowtype;
 resposta jsonb;
 quantidade int;
 total_estado int;
 total_obs int;
 invalidas int;
 esperadas int;
begin
 if not pg_try_advisory_xact_lock_shared(hashtextextended('canario:versao-coleta',0))
 or not pg_try_advisory_xact_lock_shared(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running'))
 then raise exception 'troca de formato ativa';end if;
 if jsonb_typeof(p_itens) is distinct from 'array' or p_requisicao is null or p_marca is null or p_dia is null
 then raise exception 'lote incompleto';end if;
 quantidade:=jsonb_array_length(p_itens);
 if quantidade not between 1 and 500 then raise exception 'lote fora do limite';end if;
 assinatura:=sha256(convert_to(p_itens::text,'UTF8'));
 -- Serializa somente a marca. Uma tentativa com o mesmo UUID devolve seu recibo, mesmo após o fechamento.
 perform 1 from public.marcas where id=p_marca for no key update;
 if not found then raise exception 'marca ausente';end if;
 select * into recibo from public.recibos_varejo where requisicao=p_requisicao;
 if found then
  if (recibo.marca_id,recibo.dia,recibo.selo) is distinct from (p_marca,p_dia,assinatura)
  then raise exception 'requisicao divergente';end if;
  return recibo.resposta;
 end if;
 lock table public.snapshots in row exclusive mode;
 if p_dia<>public._data_laboratorio()
 then raise exception 'dia fora da coleta';end if;
 if exists(select from jsonb_array_elements(p_itens) d where jsonb_typeof(d)<>'object'
   or not d ?& array['id_externo','url','titulo','categoria_site','imagem_url','preco_original','preco_atual','composicao','grade_por_tamanho','ofertavel']
   or d-array['id_externo','url','titulo','categoria_site','imagem_url','preco_original','preco_atual','composicao','grade_por_tamanho','ofertavel']<>'{}'::jsonb
   or jsonb_typeof(d->'id_externo')<>'string' or nullif(btrim(d->>'id_externo'),'') is null
   or jsonb_typeof(d->'ofertavel')<>'boolean'
   or jsonb_typeof(d->'preco_original') not in ('null','number') or jsonb_typeof(d->'preco_atual') not in ('null','number')
   or jsonb_typeof(d->'grade_por_tamanho') not in ('null','object')
   or exists(select from unnest(array['url','titulo','categoria_site','imagem_url','composicao']) k where jsonb_typeof(d->k) not in ('string','null')))
 then raise exception 'campos invalidos'; end if;
 if quantidade<>(select count(distinct d->>'id_externo') from jsonb_array_elements(p_itens) d)
 then raise exception 'produto repetido';end if;
 with dados as materialized (
  select x.*,p.id,e.ultimo_snapshot_em,e.ultimo_avistamento_em,
   p.id is null or e.ultimo_snapshot_em is null or p_dia-e.ultimo_snapshot_em>=7
    or coalesce(p.ultimo_preco_atual,0)<>coalesce(x.preco_atual,0)
    or coalesce(p.ultimo_preco_original,0)<>coalesce(x.preco_original,0)
    or coalesce(p.ultima_grade,'{}')<>coalesce(x.grade_por_tamanho,'{}')
    or e.ofertavel is distinct from x.ofertavel as observa,
   p.id is null or
   (nullif(p.url,''),nullif(p.titulo,''),nullif(p.categoria_site,''),nullif(p.imagem_url,''),nullif(p.ultimo_preco_atual,0),
    nullif(p.ultimo_preco_original,0),nullif(p.ultima_grade,'{}'::jsonb)) is distinct from
   (nullif(x.url,''),nullif(x.titulo,''),nullif(x.categoria_site,''),nullif(x.imagem_url,''),nullif(x.preco_atual,0),
    nullif(x.preco_original,0),nullif(x.grade_por_tamanho,'{}'::jsonb)) as mudou
  from jsonb_to_recordset(p_itens) x(id_externo text,url text,titulo text,categoria_site text,imagem_url text,
     preco_atual numeric,preco_original numeric,grade_por_tamanho jsonb,composicao text,ofertavel boolean)
  left join public.produtos p on p.marca_id=p_marca and p.id_externo=x.id_externo
  left join public.estado_dos_produtos e on e.produto_id=p.id
 ), gravados as (
  insert into public.produtos as p(marca_id,id_externo,url,titulo,categoria_site,imagem_url,
    primeiro_avistamento,ultimo_preco_atual,ultimo_preco_original,ultima_grade)
  select p_marca,d.id_externo,d.url,d.titulo,d.categoria_site,d.imagem_url,p_dia,d.preco_atual,d.preco_original,d.grade_por_tamanho
   from dados d where d.mudou
  on conflict(marca_id,id_externo) do update set url=excluded.url,titulo=excluded.titulo,categoria_site=excluded.categoria_site,
    imagem_url=excluded.imagem_url,primeiro_avistamento=coalesce(p.primeiro_avistamento,excluded.primeiro_avistamento),
    ultimo_preco_atual=excluded.ultimo_preco_atual,ultimo_preco_original=excluded.ultimo_preco_original,ultima_grade=excluded.ultima_grade
  returning p.id,p.id_externo
 ), pares as materialized (
  select d.*,coalesce(g.id,d.id) produto_id from dados d left join gravados g using(id_externo)
 ), estados as (
  insert into public.estado_dos_produtos(produto_id,ultimo_avistamento_em,ofertavel,ultimo_snapshot_em)
  select produto_id,p_dia,ofertavel,case when observa then p_dia else ultimo_snapshot_em end from pares
  on conflict(produto_id) do update set ultimo_avistamento_em=excluded.ultimo_avistamento_em,
    ofertavel=excluded.ofertavel,ultimo_snapshot_em=excluded.ultimo_snapshot_em returning 1
 ), obs as (
  insert into public.snapshots(produto_id,data,preco_original,preco_atual,composicao,grade_por_tamanho,ofertavel)
  select produto_id,p_dia,preco_original,preco_atual,composicao,grade_por_tamanho,ofertavel from pares where observa
  on conflict(produto_id,data) do update set preco_original=excluded.preco_original,preco_atual=excluded.preco_atual,
    composicao=excluded.composicao,grade_por_tamanho=excluded.grade_por_tamanho,ofertavel=excluded.ofertavel returning 1
 )
 select (select count(*) from estados),(select count(*) from obs),
   count(*) filter(where ultimo_avistamento_em>p_dia or ultimo_snapshot_em>p_dia), count(*) filter(where observa)
 into total_estado,total_obs,invalidas,esperadas from pares;
 if total_estado<>quantidade or total_obs<>esperadas or invalidas<>0 then raise exception 'estado inconsistente';end if;
 resposta:=jsonb_build_object('visitados',quantidade,'gravados',total_obs);
 insert into public.recibos_varejo(requisicao,marca_id,dia,selo,resposta)
 values(p_requisicao,p_marca,p_dia,assinatura,resposta);
 return resposta;
end $fn$;
revoke all on function public._gravar_lote_varejo(bigint,date,uuid,jsonb) from public,anon,authenticated;
grant execute on function public._gravar_lote_varejo(bigint,date,uuid,jsonb) to service_role;

 revoke execute on function public._data_laboratorio() from public,anon,authenticated,service_role;
 do $$begin
 if pg_database_size(current_database())+163742850>415000000 then raise exception 'limite excedido';end if;
end$$;
notify pgrst,'reload schema';


 do $$begin if pg_database_size(current_database())+163742850+6438912>415000000 then raise exception 'orçamento ultrapassado';end if;end$$;
 commit;
begin;
 do $$begin
 if current_database() not like 'labretapi%' or current_user<>'lab' or inet_server_addr() is not null then raise exception 'apenas laboratório';end if;
 if not pg_try_advisory_xact_lock(hashtextextended('canario:versao-coleta',0)) or not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running'))
 or exists(select from public.motor_lotes) then raise exception 'aguardar coleta ou motor'; end if;
 if pg_database_size(current_database()) + 163742850 + 6438912 + 42000000>415000000 then raise exception 'reserva insuficiente';end if;
 end$$;
 set local lock_timeout='1s';

do $$begin
 if current_database() not like 'labretapi%' or current_user<>'lab' or inet_server_addr() is not null then raise exception 'apenas laboratório';end if;
 if not pg_try_advisory_xact_lock(hashtextextended('canario:versao-coleta',0))
 or not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running'))
 then raise exception 'aguardar coleta ou motor';end if;
end$$;
do $$begin
 if not pg_try_advisory_xact_lock(hashtextextended('canario:versao-coleta',0))
 or not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running'))
 then raise exception 'aguardar coleta ou motor'; end if;end$$;
 lock table public.produtos,public.motor_lotes,public.motor_produtos_stage,public.motor_termos_stage in share row exclusive mode nowait;
 do $$begin
 if exists(select from public.motor_lotes) or exists(select from public.motor_produtos_stage) or exists(select from public.motor_termos_stage)
 then raise exception 'lotes pendentes';end if;end$$;
 set local lock_timeout='1s';
set local statement_timeout='12s';
set local enable_nestloop=off;
lock table public.produtos,public.estado_dos_produtos,public.snapshots in access exclusive mode nowait;
-- Usar imediatamente depois do bloqueio de snapshots. A prova vem da leitura e restauração em outro banco.
set local timezone='UTC';
set local datestyle='ISO, YMD';
do $$begin
 if to_regclass('pg_temp.prova_recente') is null then raise exception 'prova ausente';end if;
 if exists(
  with atual as (
   select data,count(*) n,encode(sha256(convert_to(string_agg(row_to_json(s)::text||chr(10),'' order by id),'UTF8')),'hex') h
   from public.snapshots s group by data)
  select from atual a full join pg_temp.prova_recente p using(data)
  where (a.n,a.h) is distinct from (p.n,p.h) or p.conferida is null
  or p.conferida not between clock_timestamp()-interval '12 hours' and clock_timestamp()
 ) then raise exception 'prova vencida ou divergente';end if;
end$$;

revoke insert,update,delete,truncate on public.produtos,public.estado_dos_produtos,public.snapshots from public,anon,authenticated,service_role;
do $$declare desde date;
begin
 select min(data) into desde from public.snapshots;
 if exists(with obs as materialized (select * from public.snapshots) select from public.estado_dos_produtos e join public.produtos p on p.id=e.produto_id
 left join obs s on s.produto_id=e.produto_id and s.data=e.ultimo_snapshot_em
 where e.ultimo_snapshot_em>=desde and (s.id is null or (s.preco_original,s.preco_atual,s.grade_por_tamanho,s.ofertavel)
 is distinct from (p.ultimo_preco_original,p.ultimo_preco_atual,p.ultima_grade,e.ofertavel)))
 or exists(select from public.produtos p where p.primeiro_avistamento>=desde and not exists(select from public.estado_dos_produtos e where e.produto_id=p.id))
 then raise exception 'estado parcial da coleta anterior';end if;
end$$;
do $$declare reserva bigint;
begin
 select coalesce(ceil(sum(pg_column_size(s)+96)*1.2),0)::bigint + 3000000 into reserva from public.snapshots s;
 if pg_database_size(current_database()) + 163742850 + reserva >415000000
 then raise exception 'aguardar margem para troca';end if;
end$$;

do $$begin
 if current_database() not like 'labret%' or inet_server_addr() is not null or current_user<>'lab'
 then raise exception 'apenas no ensaio local'; end if;
end$$;
set local lock_timeout='5s';
select pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
lock table public.snapshots in access exclusive mode;
alter table public.snapshots rename to origem_ret;
create table public.entrada_snapshots(like public.origem_ret including all);
alter table public.entrada_snapshots alter id set generated always,
 add foreign key(produto_id) references public.produtos(id);
select setval(pg_get_serial_sequence('public.entrada_snapshots','id'),
 greatest((select max(id) from origem_ret), (select last_value from snapshots_id_seq), 1));
create table public.historico_dia (
 data date not null, bloco integer not null check(bloco>=0), n integer not null check(n between 1 and 1024),
 ids bigint[] not null, produtos bigint[] not null, originais numeric(10,2)[] not null,
 atuais numeric(10,2)[] not null, textos text[] not null, grades jsonb[] not null,
 horas timestamptz[] not null, ofertas boolean[] not null, selo bytea not null,
 primary key(data,bloco),
 check (n=cardinality(ids) and n=cardinality(produtos) and n=cardinality(originais) and n=cardinality(atuais)
   and n=cardinality(textos) and n=cardinality(grades) and n=cardinality(horas) and n=cardinality(ofertas)),
 check(array_position(ids,null) is null and array_position(produtos,null) is null and array_position(horas,null) is null),
 check(selo=sha256(record_send(row(data,bloco,ids,produtos,originais,atuais,textos,grades,horas,ofertas))))
);
alter table public.historico_dia enable row level security;
alter table public.entrada_snapshots enable row level security;
revoke all on public.historico_dia,public.entrada_snapshots from public;
create view public.snapshots with (security_invoker=true) as
 select * from public.entrada_snapshots
 union all
 select x.id,x.produto_id,b.data,x.preco_original,x.preco_atual,x.composicao,x.grade_por_tamanho,x.capturado_em,x.ofertavel
 from public.historico_dia b
 cross join lateral unnest(b.ids,b.produtos,b.originais,b.atuais,b.textos,b.grades,b.horas,b.ofertas)
 as x(id,produto_id,preco_original,preco_atual,composicao,grade_por_tamanho,capturado_em,ofertavel);
revoke all on public.snapshots from public;
create function public.gravar_blocos(fonte regclass, limite date) returns bigint language plpgsql
set search_path=public,pg_temp as $fn$
declare total bigint;
begin
 if fonte::text not in ('origem_ret','entrada_snapshots') then raise exception 'fonte inválida'; end if;
 execute format($sql$
  with numerada as (
   select *, ((row_number() over (partition by data order by id)-1)/1024)::int bloco
   from %s where data<$1
  ), pacotes as (
   select data,bloco,count(*)::integer n,
    array_agg(id order by id) ids,array_agg(produto_id order by id) produtos,
    array_agg(preco_original order by id) originais,array_agg(preco_atual order by id) atuais,
    array_agg(composicao order by id) textos,array_agg(grade_por_tamanho order by id) grades,
    array_agg(capturado_em order by id) horas,array_agg(ofertavel order by id) ofertas
   from numerada group by data,bloco
  ), inserida as (
   insert into historico_dia
   select p.*,sha256(record_send(row(data,bloco,ids,produtos,originais,atuais,textos,grades,horas,ofertas)))
   from pacotes p order by data,bloco returning n
  ) select coalesce(sum(n),0) from inserida
 $sql$,fonte) into total using limite;
 return total;
end $fn$;
revoke all on function public.gravar_blocos(regclass,date) from public;
insert into entrada_snapshots overriding system value select * from origem_ret where data=(select max(data) from origem_ret) order by id;
select public.gravar_blocos('origem_ret',(select max(data) from origem_ret));
-- PONTO_FALHA_MIGRACAO
do $$begin
 if exists((select * from origem_ret except all select * from snapshots)
    union all (select * from snapshots except all select * from origem_ret))
 then raise exception 'migração divergente'; end if;
end$$;
select pg_database_size(current_database());
drop table public.origem_ret;
-- Datas já fechadas são imutáveis. As correções do dia usam a chave normal de upsert.
create function public.proteger_entrada() returns trigger language plpgsql set search_path=public,pg_temp as $fn$
begin
 if exists(select 1 from novas where data <= (select max(data) from historico_dia))
 then raise exception 'data fechada'; end if;
 return null;
end $fn$;
create trigger lote_novo after insert on entrada_snapshots referencing new table as novas
 for each statement execute function public.proteger_entrada();
create trigger lote_corrigido after update on entrada_snapshots referencing new table as novas
 for each statement execute function public.proteger_entrada();
-- A chave estrangeira da entrada cobre o dia aberto. Conservar também os produtos do arquivo.
create function public.proteger_referencia() returns trigger language plpgsql set search_path=public,pg_temp as $fn$
begin
 if exists(select 1 from historico_dia h where old.id=any(h.produtos))
 then raise exception 'produto vinculado ao histórico' using errcode='23503'; end if;
 if tg_op='DELETE' then return old; end if;
 return new;
end $fn$;
create trigger referencia_historica before update of id or delete on produtos
 for each row execute function public.proteger_referencia();
create function public.fechar_anteriores(limite date) returns bigint language plpgsql
set search_path=public,pg_temp as $fn$
declare gravadas bigint; removidas bigint; inic date;
begin
 if limite is null then raise exception 'falta data'; end if;
 perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
 lock table public.entrada_snapshots in share row exclusive mode;
 select min(data) into inic from entrada_snapshots where data<limite;
 if inic is null then return 0; end if;
 gravadas:=gravar_blocos('entrada_snapshots',limite);
 -- Confere o conteúdo na mesma transação, antes de liberar as linhas do dia anterior.
 if exists(
    (select * from entrada_snapshots where data<limite except all
       select x.id,x.produto_id,b.data,x.po,x.pa,x.comp,x.grade,x.hora,x.oferta
       from historico_dia b cross join lateral unnest(b.ids,b.produtos,b.originais,b.atuais,b.textos,b.grades,b.horas,b.ofertas)
       x(id,produto_id,po,pa,comp,grade,hora,oferta) where b.data>=inic and b.data<limite)
   ) then raise exception 'fechamento divergente'; end if;
 delete from entrada_snapshots where data<limite;
 get diagnostics removidas = row_count;
 if removidas<>gravadas then raise exception 'total divergente'; end if;
 return gravadas;
end $fn$;
revoke all on function public.fechar_anteriores(date) from public;
analyze public.entrada_snapshots;
analyze public.historico_dia;
CREATE OR REPLACE FUNCTION public.podar_snapshots(p_retencao_dias integer DEFAULT 21)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  removidas integer := 0;
begin
  if p_retencao_dias < 21 then
    raise exception 'retencao de snapshots abaixo do piso seguro de 21 dias';
  end if;

  -- P24: sem o denominador materializado, o cru e a unica fonte dele.
  if to_regclass('public.sortimento_diario') is null then
    return 0;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
  delete from public.entrada_snapshots
  where data < (date '2026-12-14' - p_retencao_dias);
  get diagnostics removidas = row_count;
  with antigas as (
     delete from public.historico_dia where data < (date '2026-12-14' - p_retencao_dias) returning n
  ) select removidas+coalesce(sum(n),0) into removidas from antigas;
  return removidas;
end;
$function$
;

create or replace function public._gravar_lote_varejo(p_marca bigint,p_dia date,p_requisicao uuid,p_itens jsonb)
returns jsonb language plpgsql security definer set search_path=pg_catalog,pg_temp as $fn$
declare
 assinatura bytea;
 recibo public.recibos_varejo%rowtype;
 resposta jsonb;
 quantidade int;
 total_estado int;
 total_obs int;
 invalidas int;
 esperadas int;
begin
 if not pg_try_advisory_xact_lock_shared(hashtextextended('canario:versao-coleta',0))
 or not pg_try_advisory_xact_lock_shared(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running'))
 then raise exception 'troca de formato ativa';end if;
 if jsonb_typeof(p_itens) is distinct from 'array' or p_requisicao is null or p_marca is null or p_dia is null
 then raise exception 'lote incompleto';end if;
 quantidade:=jsonb_array_length(p_itens);
 if quantidade not between 1 and 500 then raise exception 'lote fora do limite';end if;
 assinatura:=sha256(convert_to(p_itens::text,'UTF8'));
 -- Serializa somente a marca. Uma tentativa com o mesmo UUID devolve seu recibo, mesmo após o fechamento.
 perform 1 from public.marcas where id=p_marca for no key update;
 if not found then raise exception 'marca ausente';end if;
 select * into recibo from public.recibos_varejo where requisicao=p_requisicao;
 if found then
  if (recibo.marca_id,recibo.dia,recibo.selo) is distinct from (p_marca,p_dia,assinatura)
  then raise exception 'requisicao divergente';end if;
  return recibo.resposta;
 end if;
 lock table public.entrada_snapshots in row exclusive mode;
 if p_dia<>public._data_laboratorio() or p_dia<=(select max(data) from public.historico_dia)
 then raise exception 'dia fora da coleta';end if;
 if exists(select from jsonb_array_elements(p_itens) d where jsonb_typeof(d)<>'object'
   or not d ?& array['id_externo','url','titulo','categoria_site','imagem_url','preco_original','preco_atual','composicao','grade_por_tamanho','ofertavel']
   or d-array['id_externo','url','titulo','categoria_site','imagem_url','preco_original','preco_atual','composicao','grade_por_tamanho','ofertavel']<>'{}'::jsonb
   or jsonb_typeof(d->'id_externo')<>'string' or nullif(btrim(d->>'id_externo'),'') is null
   or jsonb_typeof(d->'ofertavel')<>'boolean'
   or jsonb_typeof(d->'preco_original') not in ('null','number') or jsonb_typeof(d->'preco_atual') not in ('null','number')
   or jsonb_typeof(d->'grade_por_tamanho') not in ('null','object')
   or exists(select from unnest(array['url','titulo','categoria_site','imagem_url','composicao']) k where jsonb_typeof(d->k) not in ('string','null')))
 then raise exception 'campos invalidos'; end if;
 if quantidade<>(select count(distinct d->>'id_externo') from jsonb_array_elements(p_itens) d)
 then raise exception 'produto repetido';end if;
 with dados as materialized (
  select x.*,p.id,e.ultimo_snapshot_em,e.ultimo_avistamento_em,
   p.id is null or e.ultimo_snapshot_em is null or p_dia-e.ultimo_snapshot_em>=7
    or coalesce(p.ultimo_preco_atual,0)<>coalesce(x.preco_atual,0)
    or coalesce(p.ultimo_preco_original,0)<>coalesce(x.preco_original,0)
    or coalesce(p.ultima_grade,'{}')<>coalesce(x.grade_por_tamanho,'{}')
    or e.ofertavel is distinct from x.ofertavel as observa,
   p.id is null or
   (nullif(p.url,''),nullif(p.titulo,''),nullif(p.categoria_site,''),nullif(p.imagem_url,''),nullif(p.ultimo_preco_atual,0),
    nullif(p.ultimo_preco_original,0),nullif(p.ultima_grade,'{}'::jsonb)) is distinct from
   (nullif(x.url,''),nullif(x.titulo,''),nullif(x.categoria_site,''),nullif(x.imagem_url,''),nullif(x.preco_atual,0),
    nullif(x.preco_original,0),nullif(x.grade_por_tamanho,'{}'::jsonb)) as mudou
  from jsonb_to_recordset(p_itens) x(id_externo text,url text,titulo text,categoria_site text,imagem_url text,
     preco_atual numeric,preco_original numeric,grade_por_tamanho jsonb,composicao text,ofertavel boolean)
  left join public.produtos p on p.marca_id=p_marca and p.id_externo=x.id_externo
  left join public.estado_dos_produtos e on e.produto_id=p.id
 ), gravados as (
  insert into public.produtos as p(marca_id,id_externo,url,titulo,categoria_site,imagem_url,
    primeiro_avistamento,ultimo_preco_atual,ultimo_preco_original,ultima_grade)
  select p_marca,d.id_externo,d.url,d.titulo,d.categoria_site,d.imagem_url,p_dia,d.preco_atual,d.preco_original,d.grade_por_tamanho
   from dados d where d.mudou
  on conflict(marca_id,id_externo) do update set url=excluded.url,titulo=excluded.titulo,categoria_site=excluded.categoria_site,
    imagem_url=excluded.imagem_url,primeiro_avistamento=coalesce(p.primeiro_avistamento,excluded.primeiro_avistamento),
    ultimo_preco_atual=excluded.ultimo_preco_atual,ultimo_preco_original=excluded.ultimo_preco_original,ultima_grade=excluded.ultima_grade
  returning p.id,p.id_externo
 ), pares as materialized (
  select d.*,coalesce(g.id,d.id) produto_id from dados d left join gravados g using(id_externo)
 ), estados as (
  insert into public.estado_dos_produtos(produto_id,ultimo_avistamento_em,ofertavel,ultimo_snapshot_em)
  select produto_id,p_dia,ofertavel,case when observa then p_dia else ultimo_snapshot_em end from pares
  on conflict(produto_id) do update set ultimo_avistamento_em=excluded.ultimo_avistamento_em,
    ofertavel=excluded.ofertavel,ultimo_snapshot_em=excluded.ultimo_snapshot_em returning 1
 ), obs as (
  insert into public.entrada_snapshots(produto_id,data,preco_original,preco_atual,composicao,grade_por_tamanho,ofertavel)
  select produto_id,p_dia,preco_original,preco_atual,composicao,grade_por_tamanho,ofertavel from pares where observa
  on conflict(produto_id,data) do update set preco_original=excluded.preco_original,preco_atual=excluded.preco_atual,
    composicao=excluded.composicao,grade_por_tamanho=excluded.grade_por_tamanho,ofertavel=excluded.ofertavel returning 1
 )
 select (select count(*) from estados),(select count(*) from obs),
   count(*) filter(where ultimo_avistamento_em>p_dia or ultimo_snapshot_em>p_dia), count(*) filter(where observa)
 into total_estado,total_obs,invalidas,esperadas from pares;
 if total_estado<>quantidade or total_obs<>esperadas or invalidas<>0 then raise exception 'estado inconsistente';end if;
 resposta:=jsonb_build_object('visitados',quantidade,'gravados',total_obs);
 insert into public.recibos_varejo(requisicao,marca_id,dia,selo,resposta)
 values(p_requisicao,p_marca,p_dia,assinatura,resposta);
 return resposta;
end $fn$;
revoke all on function public._gravar_lote_varejo(bigint,date,uuid,jsonb) from public,anon,authenticated;
grant execute on function public._gravar_lote_varejo(bigint,date,uuid,jsonb) to service_role;

do $$begin
 if current_database() not like 'labretapi%' or current_user<>'lab' or inet_server_addr() is not null
 then raise exception 'apenas laboratorio';end if;
end$$;
create table public.diario_local(id bigint generated always as identity primary key,instante timestamptz default now(),resultado text,linhas integer);
revoke all on public.diario_local from public,anon,authenticated,service_role;
create function public._manter_historico() returns text language plpgsql
set search_path=pg_catalog,public,pg_temp as $f$
declare
 hoje date:=public._data_laboratorio();
 n int:=0;
 msg text;
begin
 if not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
  or exists(select from public.motor_execucoes where status in ('running','queued')) then
   msg:='aguardando motor';
 else
  begin
   lock table public.entrada_snapshots in access exclusive mode nowait;
   if exists(select from public.entrada_snapshots where data<hoje) then
     n:=public.fechar_anteriores(hoje);
     msg:='fechado';
   elsif exists(select from public.entrada_snapshots) then
     msg:='dia aberto';
   elsif pg_total_relation_size('public.entrada_snapshots')>=2000000 then
     if not exists(select from public.historico_dia) or exists(
       select from public.historico_dia where selo<>sha256(record_send(row(data,bloco,ids,produtos,originais,atuais,textos,grades,horas,ofertas))))
     then raise exception 'histórico inválido';end if;
     -- Apenas na tentativa seguinte, com o fechamento confirmado e a entrada vazia.
     cluster public.entrada_snapshots using entrada_snapshots_pkey;
     alter table public.entrada_snapshots set without cluster;
     msg:='entrada liberada';
   else msg:='em dia';end if;
   delete from public.recibos_varejo where dia < public._data_laboratorio()-2;
  exception when lock_not_available then msg:='ocupado';n:=0;
  end;
 end if;
 insert into public.diario_local(resultado,linhas) values(msg,n);
 return msg;
end $f$;
revoke all on function public._manter_historico() from public,anon,authenticated,service_role;


do $$begin
 if current_database() not like 'labretapi%' or current_user<>'lab' or inet_server_addr() is not null then raise exception 'apenas laboratorio';end if;
end$$;
create view public.selos_atuais as
 select data,sum(n) n,sha256(string_agg(selo,''::bytea order by bloco)) selo
 from public.historico_dia group by data;
create table public.manifesto_dias(data date primary key,n bigint not null,selo bytea not null);
alter table public.manifesto_dias enable row level security;
insert into public.manifesto_dias select * from public.selos_atuais;
create function public._conferir_historico() returns void language plpgsql
 set search_path=pg_catalog,public,pg_temp as $f$
begin
 if exists(select 1 from manifesto_dias m full join selos_atuais s using(data)
     where (s.n,s.selo) is distinct from (m.n,m.selo))
   or exists(select from historico_dia where selo<>sha256(record_send(row(data,bloco,ids,produtos,originais,atuais,textos,grades,horas,ofertas))))
 then raise exception 'historico divergente'; end if;
end $f$;
create table public.recuperacoes(data date not null, n int not null, selo bytea not null, momento timestamptz default now());
create function public._repor_dia(d date, corpus json) returns bigint language plpgsql
set search_path=pg_catalog,public,pg_temp as $f$
declare total bigint; alvo manifesto_dias%rowtype;
begin
 perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
 lock table entrada_snapshots,historico_dia in share row exclusive mode;
 select * into strict alvo from manifesto_dias where data=d;
 if exists(select from public.entrada_snapshots where data=d) then raise exception 'dia aberto';end if;
 if exists(select from selos_atuais where data=d and selo=alvo.selo) then
  perform public._conferir_historico();return 0;
 end if;
 if exists(select from json_populate_recordset(null::public.snapshots,corpus) x
    left join produtos p on p.id=x.produto_id where p.id is null or x.data is distinct from d) then
    raise exception 'conteudo inesperado'; end if;
 delete from historico_dia where data=d;

  with numerada as (
   select *, ((row_number() over (partition by data order by id)-1)/1024)::int bloco
   from json_populate_recordset(null::public.snapshots,corpus)
  ), pacotes as (
   select data,bloco,count(*)::integer n,
    array_agg(id order by id) ids,array_agg(produto_id order by id) produtos,
    array_agg(preco_original order by id) originais,array_agg(preco_atual order by id) atuais,
    array_agg(composicao order by id) textos,array_agg(grade_por_tamanho order by id) grades,
    array_agg(capturado_em order by id) horas,array_agg(ofertavel order by id) ofertas
   from numerada group by data,bloco
  ), inserida as (
   insert into historico_dia
   select p.*,sha256(record_send(row(data,bloco,ids,produtos,originais,atuais,textos,grades,horas,ofertas)))
   from pacotes p order by data,bloco returning n
  ) select coalesce(sum(n),0) into total from inserida
 ;
 if total<>alvo.n or not exists(select from selos_atuais where data=d and n=alvo.n and selo=alvo.selo)
 then raise exception 'copia divergente';end if;
 insert into recuperacoes(data,n,selo) values(d,total,alvo.selo);
 return total;
end $f$;
revoke all on public.manifesto_dias,public.selos_atuais,public.recuperacoes from public,anon,authenticated,service_role;
revoke all on function public._repor_dia(date,json),public._conferir_historico() from public,anon,authenticated,service_role;
create or replace function public.fechar_anteriores(limite date) returns bigint language plpgsql
set search_path=public,pg_temp as $fn$
declare gravadas bigint; removidas bigint; inic date;
begin
 if limite is null then raise exception 'falta data'; end if;
 perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
 lock table public.entrada_snapshots in share row exclusive mode;
 select min(data) into inic from entrada_snapshots where data<limite;
 if inic is null then return 0; end if;
 perform public._conferir_historico();
 gravadas:=gravar_blocos('entrada_snapshots',limite);
 -- Confere o conteúdo na mesma transação, antes de liberar as linhas do dia anterior.
 if exists(
    (select * from entrada_snapshots where data<limite except all
       select x.id,x.produto_id,b.data,x.po,x.pa,x.comp,x.grade,x.hora,x.oferta
       from historico_dia b cross join lateral unnest(b.ids,b.produtos,b.originais,b.atuais,b.textos,b.grades,b.horas,b.ofertas)
       x(id,produto_id,po,pa,comp,grade,hora,oferta) where b.data>=inic and b.data<limite)
   ) then raise exception 'fechamento divergente'; end if;
 delete from entrada_snapshots where data<limite;
 get diagnostics removidas = row_count;
 if removidas<>gravadas then raise exception 'total divergente'; end if;
 insert into manifesto_dias select * from selos_atuais where data>=inic and data<limite;
 perform public._conferir_historico();
 return gravadas;
end $fn$;

CREATE OR REPLACE FUNCTION public.podar_snapshots(p_retencao_dias integer DEFAULT 21)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  removidas integer := 0;
begin
  if p_retencao_dias < 21 then
    raise exception 'retencao de snapshots abaixo do piso seguro de 21 dias';
  end if;

  -- P24: sem o denominador materializado, o cru e a unica fonte dele.
  if to_regclass('public.sortimento_diario') is null then
    return 0;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
  perform public._conferir_historico();
  delete from public.entrada_snapshots
  where data < (date '2026-12-14' - p_retencao_dias);
  get diagnostics removidas = row_count;
  with antigas as (
     delete from public.historico_dia where data < (date '2026-12-14' - p_retencao_dias) returning n
  ) select removidas+coalesce(sum(n),0) into removidas from antigas;
  delete from manifesto_dias where data < (date '2026-12-14'-p_retencao_dias);
  perform public._conferir_historico();
  return removidas;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.publicar_motor(p_execucao uuid, p_total integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  atributos jsonb;
  calculos jsonb;
begin
  -- Funções chamadas dentro desta RPC compartilham a mesma transação. Se o
  -- último cálculo falhar, a troca de atributos também é revertida e o stage
  -- continua disponível para diagnóstico.
  perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
  perform public._conferir_historico();
  atributos := public.aplicar_lotes(p_execucao, p_total);
  calculos := public.computar_motor();
  return jsonb_build_object('atributos', atributos, 'calculos', calculos);
end;
$function$
;


do $$begin
 if current_database() not like 'labretapi%' or inet_server_addr() is not null or current_user<>'lab'
 then raise exception 'apenas laboratório';end if;
end$$;
lock table public.entrada_snapshots in access exclusive mode;
create table public.copia_lote(like public.historico_dia including constraints,primary key(data,bloco));
create sequence public.seq_lote as integer;
create table public.comprovante_lote(data date,bloco integer,n int not null,selo bytea not null,primary key(data,bloco));
create table public.respaldo(data date primary key,n int not null,sha bytea not null,partes int not null check(partes between 1 and 64),
 bytes bigint not null, verificado timestamptz not null);
alter table public.copia_lote enable row level security;
alter table public.comprovante_lote enable row level security;
alter table public.respaldo enable row level security;
revoke all on public.copia_lote,public.comprovante_lote,public.respaldo from public,anon,authenticated,service_role;
create function public._espelhar() returns trigger language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $fn$
begin
 with origem as (
   select *,((row_number() over(partition by data order by id)-1)/1024)::int grupo from recebida
  ), b as (
   select data,nextval('public.seq_lote')::int bloco,count(*)::int n,
    array_agg(id order by id) ids,array_agg(produto_id order by id) produtos,
    array_agg(preco_original order by id) originais,array_agg(preco_atual order by id) atuais,
    array_agg(composicao order by id) textos,array_agg(grade_por_tamanho order by id) grades,
    array_agg(capturado_em order by id) horas,array_agg(ofertavel order by id) ofertas
   from origem group by data,grupo
  ), gravados as (
   insert into public.copia_lote
   select b.*,sha256(record_send(row(data,bloco,ids,produtos,originais,atuais,textos,grades,horas,ofertas)))
   from b returning data,bloco,n,selo
  ) insert into public.comprovante_lote select * from gravados;
 return null;
end $fn$;
revoke all on function public._espelhar() from public,anon,authenticated,service_role;
with origem as (
   select *,((row_number() over(partition by data order by id)-1)/1024)::int grupo from public.entrada_snapshots
  ), b as (
   select data,nextval('public.seq_lote')::int bloco,count(*)::int n,
    array_agg(id order by id) ids,array_agg(produto_id order by id) produtos,
    array_agg(preco_original order by id) originais,array_agg(preco_atual order by id) atuais,
    array_agg(composicao order by id) textos,array_agg(grade_por_tamanho order by id) grades,
    array_agg(capturado_em order by id) horas,array_agg(ofertavel order by id) ofertas
   from origem group by data,grupo
  ), gravados as (
   insert into public.copia_lote
   select b.*,sha256(record_send(row(data,bloco,ids,produtos,originais,atuais,textos,grades,horas,ofertas)))
   from b returning data,bloco,n,selo
  ) insert into public.comprovante_lote select * from gravados;
create trigger copia_inserida after insert on entrada_snapshots referencing new table as recebida for each statement execute function public._espelhar();
create trigger copia_alterada after update on entrada_snapshots referencing new table as recebida for each statement execute function public._espelhar();
create view public.versao_aberta with(security_invoker=true) as
 select distinct on (x.produto_id,b.data) x.id,x.produto_id,b.data,x.preco_original,x.preco_atual,x.composicao,x.grade_por_tamanho,x.capturado_em,x.ofertavel
 from public.copia_lote b cross join lateral unnest(b.ids,b.produtos,b.originais,b.atuais,b.textos,b.grades,b.horas,b.ofertas)
 as x(id,produto_id,preco_original,preco_atual,composicao,grade_por_tamanho,capturado_em,ofertavel)
 order by x.produto_id,b.data,b.bloco desc;
revoke all on public.versao_aberta from public,anon,authenticated,service_role;
create function public._validar_lotes_abertos() returns void language plpgsql set search_path=pg_catalog,public,pg_temp as $fn$
begin
 if exists(select from copia_lote b full join comprovante_lote c using(data,bloco)
    where (b.n,b.selo) is distinct from (c.n,c.selo)
    or b.selo<>sha256(record_send(row(b.data,b.bloco,b.ids,b.produtos,b.originais,b.atuais,b.textos,b.grades,b.horas,b.ofertas))))
 then raise exception 'lotes de protecao incompletos'; end if;
end $fn$;
create function public._validar_aberta() returns void language plpgsql set search_path=pg_catalog,public,pg_temp as $fn$
begin
 perform _validar_lotes_abertos();
 if exists(select from entrada_snapshots a full join versao_aberta b using(data,produto_id)
    where a.id is null or b.id is null or record_send(a)<>record_send(b))
 then raise exception 'observacoes abertas divergentes';end if;
end $fn$;
create function public._repor_aberta(d date) returns int language plpgsql set search_path=pg_catalog,public,pg_temp as $fn$
declare n int;
begin
 perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
 lock table public.entrada_snapshots in share row exclusive mode;
 perform _validar_lotes_abertos();
 if d is null or d<=(select max(data) from historico_dia)
  or not exists(select from comprovante_lote where data=d) then raise exception 'dia invalido'; end if;
 -- Só preencher lacunas. Divergências em linhas existentes exigem revisão separada.
 insert into entrada_snapshots overriding system value
 select v.* from versao_aberta v where v.data=d and not exists(
   select from entrada_snapshots e where e.data=d and e.produto_id=v.produto_id);
 get diagnostics n=row_count;
 perform _validar_aberta();
 return n;
end $fn$;
revoke all on function public._repor_aberta(date),public._validar_lotes_abertos(),public._validar_aberta() from public,anon,authenticated,service_role;
select public._validar_aberta();


do $$begin
 if current_database() not like 'labretapi%' or inet_server_addr() is not null or current_user<>'lab'
 then raise exception 'apenas laboratório';end if;
end$$;
-- Apenas as observações de mercado. O formato por dia é compatível com o arquivo privado P30.
create function public._conteudo_dia(d date) returns text language sql stable set search_path=pg_catalog
 set timezone='UTC' set datestyle='ISO, YMD' as $$
 select string_agg(row_to_json(s)::text||chr(10),'' order by s.id) from public.snapshots s where s.data=d
$$;
create function public._exportar_recente(d date,integral boolean default false) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
declare bruto text; selo bytea; n int;
begin
 perform _conferir_historico();
 perform _validar_aberta();
 bruto:=_conteudo_dia(d);
 if bruto is null then raise exception 'sem observacoes';end if;
 selo:=sha256(convert_to(bruto,'UTF8'));
 select count(*) into n from snapshots s where s.data=d;
 return jsonb_build_object('dia',d,'n',n,'sha256',encode(selo,'hex'),'jsonl',case when integral then bruto end);
end $$;
create function public._aceitar_copia(d date,restaurar text,partes int,volume bigint)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public,pg_temp
set timezone='UTC' set datestyle='ISO, YMD' as $$
declare esperado text; recebido text; total integer; valido boolean; h bytea;
begin
 if volume is null or partes is null or volume<=0 or volume>partes::bigint*5000000 or partes not between 1 and 64 then raise exception 'volume invalido';end if;
 perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
 lock table public.entrada_snapshots in share row exclusive mode;
 perform _conferir_historico();perform _validar_aberta();
 esperado:=_conteudo_dia(d);
 select string_agg(row_to_json(r)::text||chr(10),'' order by r.id),count(*),bool_and(r.data=d)
 into recebido,total,valido from json_populate_recordset(null::public.snapshots,restaurar::json) r;
 if esperado is null or valido is not true or recebido is distinct from esperado then raise exception 'copia diferente ou superada';end if;
 h:=sha256(convert_to(esperado,'UTF8'));
 insert into respaldo(data,n,sha,partes,bytes,verificado) values(d,total,h,partes,volume,clock_timestamp())
 on conflict(data) do update set n=excluded.n,sha=excluded.sha,partes=excluded.partes,bytes=excluded.bytes,verificado=excluded.verificado;
 return jsonb_build_object('n',total,'sha256',encode(h,'hex'));
end $$;
create function public._exigir_copia(d date,recente boolean) returns void language plpgsql set search_path=pg_catalog,public,pg_temp as $$
declare h bytea;
begin
 h:=sha256(convert_to(_conteudo_dia(d),'UTF8'));
 if h is null or not exists(select from respaldo r where data=d and sha=h and (not recente or verificado>=clock_timestamp()-interval '12 hours'))
 then raise exception 'copia privada pendente em %',d;end if;
end $$;
create function public._pendentes() returns table(dia date) language sql stable security definer set search_path=pg_catalog,public,pg_temp as $$
 select data from (
   select distinct data from entrada_snapshots
   union
   select m.data from manifesto_dias m left join respaldo r using(data) where r.data is null or m.data<=public._data_laboratorio()-18
 )v order by data
$$;
revoke all on function public._pendentes(),public._exigir_copia(date,boolean),public._conteudo_dia(date),
 public._exportar_recente(date,boolean),public._aceitar_copia(date,text,int,bigint) from public,anon,authenticated,service_role;
grant execute on function public._pendentes(),public._exportar_recente(date,boolean),
 public._aceitar_copia(date,text,int,bigint) to service_role;
-- Qualquer mudança nos blocos fechados invalida a prova anterior.
create function public._invalidar_copia() returns trigger language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
begin
 if new.selo is distinct from old.selo then delete from respaldo where data=old.data;end if;return new;
end $$;
revoke all on function public._invalidar_copia() from public;
create trigger invalidate_manifest after update on public.manifesto_dias for each row execute function public._invalidar_copia();
create function public._abrir_prova(d date) returns boolean language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $$
begin
 perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
 delete from public.respaldo where data=d;
 return true;
end $$;
revoke all on function public._abrir_prova(date) from public,anon,authenticated;
grant execute on function public._abrir_prova(date) to service_role;
create or replace function public.fechar_anteriores(limite date) returns bigint language plpgsql
set search_path=public,pg_temp as $fn$
declare gravadas bigint; removidas bigint; inic date;
begin
 if limite is null then raise exception 'falta data'; end if;
 perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
 lock table public.entrada_snapshots in share row exclusive mode;
 select min(data) into inic from entrada_snapshots where data<limite;
 if inic is null then return 0; end if;
 perform public._conferir_historico();
 perform public._validar_aberta();
 perform public._exigir_copia(data,false) from (select distinct data from entrada_snapshots where data<limite) dias;
 gravadas:=gravar_blocos('entrada_snapshots',limite);
 -- Confere o conteúdo na mesma transação, antes de liberar as linhas do dia anterior.
 if exists(
    (select * from entrada_snapshots where data<limite except all
       select x.id,x.produto_id,b.data,x.po,x.pa,x.comp,x.grade,x.hora,x.oferta
       from historico_dia b cross join lateral unnest(b.ids,b.produtos,b.originais,b.atuais,b.textos,b.grades,b.horas,b.ofertas)
       x(id,produto_id,po,pa,comp,grade,hora,oferta) where b.data>=inic and b.data<limite)
   ) then raise exception 'fechamento divergente'; end if;
 delete from entrada_snapshots where data<limite;
 get diagnostics removidas = row_count;
 if removidas<>gravadas then raise exception 'total divergente'; end if;
 insert into manifesto_dias select * from selos_atuais where data>=inic and data<limite;
 perform public._conferir_historico();
 delete from public.comprovante_lote where data<limite;
 delete from public.copia_lote where data<limite;
 perform public._validar_aberta();
 return gravadas;
end $fn$;

CREATE OR REPLACE FUNCTION public.podar_snapshots(p_retencao_dias integer DEFAULT 21)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  removidas integer := 0;
begin
  if p_retencao_dias < 21 then
    raise exception 'retencao de snapshots abaixo do piso seguro de 21 dias';
  end if;

  -- P24: sem o denominador materializado, o cru e a unica fonte dele.
  if to_regclass('public.sortimento_diario') is null then
    return 0;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
  perform public._conferir_historico();
  lock table public.entrada_snapshots in share row exclusive mode;
  perform public._validar_aberta();
  if exists(select from public.entrada_snapshots where data<public._data_laboratorio()-p_retencao_dias)
  then raise exception 'dia vencido ainda aberto';end if;
  perform public._exigir_copia(data,true) from public.manifesto_dias where data<public._data_laboratorio()-p_retencao_dias;
  delete from public.respaldo where data<public._data_laboratorio()-p_retencao_dias;
  delete from public.entrada_snapshots
  where data < (public._data_laboratorio() - p_retencao_dias);
  get diagnostics removidas = row_count;
  with antigas as (
     delete from public.historico_dia where data < (public._data_laboratorio() - p_retencao_dias) returning n
  ) select removidas+coalesce(sum(n),0) into removidas from antigas;
  delete from manifesto_dias where data < (public._data_laboratorio()-p_retencao_dias);
  perform public._conferir_historico();
  return removidas;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.publicar_motor(p_execucao uuid, p_total integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  atributos jsonb;
  calculos jsonb;
begin
  -- Funções chamadas dentro desta RPC compartilham a mesma transação. Se o
  -- último cálculo falhar, a troca de atributos também é revertida e o stage
  -- continua disponível para diagnóstico.
  perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
  perform public._conferir_historico();
  lock table public.entrada_snapshots in share row exclusive mode;
  perform public._validar_aberta();
  perform public._exigir_copia(data,false) from (select distinct data from public.entrada_snapshots) dias;
  atributos := public.aplicar_lotes(p_execucao, p_total);
  calculos := public.computar_motor();
  return jsonb_build_object('atributos', atributos, 'calculos', calculos);
end;
$function$
;



do $$begin
 if current_database() not like 'labretapi%' or inet_server_addr() is not null or current_user<>'lab' then raise exception 'apenas ensaio';end if;
end$$;
create table public.ponto_verificado(data date primary key, n int not null, sha bytea not null);
alter table public.ponto_verificado enable row level security;
revoke all on public.ponto_verificado from public,anon,authenticated,service_role;
create function public._carregar_diario() returns void language plpgsql set search_path=pg_catalog,public,pg_temp as $fn$
begin

with origem as (
   select *,((row_number() over(partition by data order by id)-1)/1024)::int grupo from public.entrada_snapshots
  ), b as (
   select data,nextval('public.seq_lote')::int bloco,count(*)::int n,
    array_agg(id order by id) ids,array_agg(produto_id order by id) produtos,
    array_agg(preco_original order by id) originais,array_agg(preco_atual order by id) atuais,
    array_agg(composicao order by id) textos,array_agg(grade_por_tamanho order by id) grades,
    array_agg(capturado_em order by id) horas,array_agg(ofertavel order by id) ofertas
   from origem group by data,grupo
  ), gravados as (
   insert into public.copia_lote
   select b.*,sha256(record_send(row(data,bloco,ids,produtos,originais,atuais,textos,grades,horas,ofertas)))
   from b returning data,bloco,n,selo
  ) insert into public.comprovante_lote select * from gravados;

end $fn$;
create function public._liberar_diario(d date) returns int language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $fn$
declare v int;
begin
 perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
 lock table entrada_snapshots in share row exclusive mode;
 perform _validar_aberta();
 perform _exigir_copia(d,true);
 if exists(select from ponto_verificado where data=d) then return 0;end if;
 if exists(select from entrada_snapshots where data<>d) or not exists(select from entrada_snapshots where data=d)
 then raise exception 'entrada de mais de uma data ou vazia';end if;
 insert into ponto_verificado select data,n,sha from respaldo where data=d returning n into strict v;
 truncate table public.copia_lote,public.comprovante_lote;
 perform _validar_aberta();
 return v;
end $fn$;
create function public._retomar_diario() returns trigger language plpgsql security definer set search_path=pg_catalog,public,pg_temp as $fn$
begin
 if exists(select from ponto_verificado for update) then
   perform _validar_aberta();
   delete from ponto_verificado;
   perform _carregar_diario();
   perform _validar_aberta();
 end if;
 return null;
end $fn$;
create trigger iniciar_lote before insert or update on entrada_snapshots for each statement execute function public._retomar_diario();
create function public._repor_ponto(d date, bruto text) returns int language plpgsql
set search_path=pg_catalog,public,pg_temp set timezone='UTC' set datestyle='ISO, YMD' as $fn$
declare ref ponto_verificado%rowtype; h bytea; n int;
begin
 perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
 lock table entrada_snapshots in share row exclusive mode;
 select * into strict ref from ponto_verificado where data=d for update;
 select sha256(convert_to(string_agg(row_to_json(x)::text||chr(10),'' order by id),'utf8')),count(*) into h,n
 from json_populate_recordset(null::public.snapshots,bruto::json) x;
 if h is distinct from ref.sha or n<>ref.n then raise exception 'arquivo nao corresponde ao ponto';end if;
 if exists(select * from entrada_snapshots except all select * from json_populate_recordset(null::public.snapshots,bruto::json))
 then raise exception 'existem alteracoes conflitantes'; end if;
 if (select count(*) from entrada_snapshots)=n then perform _validar_aberta();return 0;end if;
 delete from ponto_verificado where data=d;
 perform _carregar_diario();
 insert into entrada_snapshots overriding system value
 select x.* from json_populate_recordset(null::public.snapshots,bruto::json) x
 where not exists(select from entrada_snapshots e where e.produto_id=x.produto_id and e.data=x.data);
 get diagnostics n=row_count;
 if sha256(convert_to(_conteudo_dia(d),'utf8')) is distinct from ref.sha then raise exception 'restauracao incompleta';end if;
 perform _validar_aberta();
 return n;
end $fn$;
revoke all on function public._repor_ponto(date,text), public._liberar_diario(date),public._retomar_diario(),public._carregar_diario() from public,anon,authenticated,service_role;
grant execute on function public._liberar_diario(date) to service_role;
create or replace function public._validar_aberta() returns void language plpgsql set search_path=pg_catalog,public,pg_temp as $fn$
begin
 if exists(select from ponto_verificado) then
  if exists(select from comprovante_lote) or exists(select from copia_lote) or
    exists(select from ponto_verificado p where p.sha is distinct from sha256(convert_to(_conteudo_dia(p.data),'utf8')) or
    p.n<>(select count(*) from entrada_snapshots)) then raise exception 'ponto divergente';end if;
  return;
 end if;
 perform _validar_lotes_abertos();
 if exists(select from entrada_snapshots a full join versao_aberta b using(data,produto_id)
    where a.id is null or b.id is null or record_send(a)<>record_send(b))
 then raise exception 'observacoes abertas divergentes';end if;
end $fn$;
create or replace function public.fechar_anteriores(limite date) returns bigint language plpgsql
set search_path=public,pg_temp as $fn$
declare gravadas bigint; removidas bigint; inic date;
begin
 if limite is null then raise exception 'falta data'; end if;
 perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0));
 lock table public.entrada_snapshots in share row exclusive mode;
 select min(data) into inic from entrada_snapshots where data<limite;
 if inic is null then return 0; end if;
 perform public._conferir_historico();
 perform public._validar_aberta();
 perform public._exigir_copia(data,false) from (select distinct data from entrada_snapshots where data<limite) dias;
 gravadas:=gravar_blocos('entrada_snapshots',limite);
 -- Confere o conteúdo na mesma transação, antes de liberar as linhas do dia anterior.
 if exists(
    (select * from entrada_snapshots where data<limite except all
       select x.id,x.produto_id,b.data,x.po,x.pa,x.comp,x.grade,x.hora,x.oferta
       from historico_dia b cross join lateral unnest(b.ids,b.produtos,b.originais,b.atuais,b.textos,b.grades,b.horas,b.ofertas)
       x(id,produto_id,po,pa,comp,grade,hora,oferta) where b.data>=inic and b.data<limite)
   ) then raise exception 'fechamento divergente'; end if;
 delete from entrada_snapshots where data<limite;
 get diagnostics removidas = row_count;
 if removidas<>gravadas then raise exception 'total divergente'; end if;
 insert into manifesto_dias select * from selos_atuais where data>=inic and data<limite;
 perform public._conferir_historico();
 delete from public.ponto_verificado where data<limite;
 delete from public.comprovante_lote where data<limite;
 delete from public.copia_lote where data<limite;
 perform public._validar_aberta();
 return gravadas;
end $fn$;




 revoke all on public.entrada_snapshots,public.historico_dia,public.snapshots from public,anon,authenticated,service_role;
 revoke all on sequence public.entrada_snapshots_id_seq,public.diario_local_id_seq,public.seq_lote from public,anon,authenticated,service_role;
 revoke all on function public.gravar_blocos(regclass,date),public.fechar_anteriores(date),public.proteger_entrada(),
 public.proteger_referencia(),public._invalidar_copia() from public,anon,authenticated,service_role;
 grant select on public.entrada_snapshots,public.historico_dia,public.snapshots to service_role;
 select _validar_aberta();select _conferir_historico();
 -- ABORTAR_AQUI
 do $$declare desde date;
begin
 select min(data) into desde from public.snapshots;
 if exists(with obs as materialized (select * from public.snapshots) select from public.estado_dos_produtos e join public.produtos p on p.id=e.produto_id
 left join obs s on s.produto_id=e.produto_id and s.data=e.ultimo_snapshot_em
 where e.ultimo_snapshot_em>=desde and (s.id is null or (s.preco_original,s.preco_atual,s.grade_por_tamanho,s.ofertavel)
 is distinct from (p.ultimo_preco_original,p.ultimo_preco_atual,p.ultima_grade,e.ofertavel)))
 or exists(select from public.produtos p where p.primeiro_avistamento>=desde and not exists(select from public.estado_dos_produtos e where e.produto_id=p.id))
 then raise exception 'estado parcial da coleta anterior';end if;
end$$;
do $$begin
 if pg_database_size(current_database())+163742850>415000000 then raise exception 'limite excedido';end if;
end$$;
notify pgrst,'reload schema';


 do $$begin if pg_database_size(current_database())+163742850+6438912>415000000 then raise exception 'orçamento ultrapassado';end if;end$$;
 commit;
begin;
 do $$begin
 if current_database() not like 'labretapi%' or current_user<>'lab' or inet_server_addr() is not null then raise exception 'apenas laboratório';end if;
 if not pg_try_advisory_xact_lock(hashtextextended('canario:versao-coleta',0)) or not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running'))
 or exists(select from public.motor_lotes) then raise exception 'aguardar coleta ou motor'; end if;
 if pg_database_size(current_database()) + 163742850 + 6438912 + 30000000>415000000 then raise exception 'reserva insuficiente';end if;
 end$$;
 set local lock_timeout='1s';

do $$begin
 if current_database() not like 'labretapi%' or current_user<>'lab' or inet_server_addr() is not null then raise exception 'apenas em laboratório';end if;
 if not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running')) then raise exception 'aguardar motor'; end if;
end$$;
lock table public.eventos_dados, public.produtos in share row exclusive mode nowait;
create table public.eventos_fechados(
 primeiro bigint primary key, tipo text not null, data date not null,
 ids bigint[] not null, produtos bigint[] not null, detalhes jsonb[] not null,padroes smallint[] not null, selo bytea not null,
 check(cardinality(ids) between 1 and 1024 and cardinality(ids)=cardinality(produtos) and cardinality(ids)=cardinality(detalhes)
       and cardinality(ids)=cardinality(padroes) and primeiro=ids[1] and array_position(ids,null) is null and array_position(produtos,null) is null),
 check(selo=sha256(record_send(row(tipo,data,ids,produtos,detalhes,padroes))))
);
alter table public.eventos_fechados enable row level security;
create view public.eventos_recuperados with(security_invoker=true) as
 select e.id,e.produto_id,b.tipo,b.data,e.detalhe,e.padrao_id from public.eventos_fechados b
 cross join lateral unnest(b.ids,b.produtos,b.detalhes,b.padroes) e(id,produto_id,detalhe,padrao_id);
revoke all on public.eventos_fechados,public.eventos_recuperados from public,anon,authenticated,service_role;
create function public._fechar_eventos() returns bigint language plpgsql set search_path=pg_catalog,public,pg_temp as $$
declare maior bigint; total bigint;
begin
 if not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0)) or exists(select from public.motor_execucoes where status in ('queued','running'))
 then raise exception 'motor ocupado'; end if;
 lock table public.eventos_dados,public.eventos_fechados in share row exclusive mode nowait;
 select count(*) into total from eventos_dados;
 if total=0 then return 0; end if;
 if exists(select from eventos_fechados where selo<>sha256(record_send(row(tipo,data,ids,produtos,detalhes,padroes)))) then raise exception 'evento corrompido'; end if;
 select coalesce(max(ids[cardinality(ids)]),0) into maior from eventos_fechados;
 if exists(select from eventos_dados where id<=maior) then raise exception 'id fora de sequência';end if;
 with blocos as (
  select tipo,data,array_agg(id order by id) ids,array_agg(produto_id order by id) produtos,
   array_agg(detalhe order by id) detalhes,array_agg(padrao_id order by id) padroes
  from eventos_dados group by tipo,data,id/1024
 )
 insert into eventos_fechados
 select ids[1],b.*,sha256(record_send(row(tipo,data,ids,produtos,detalhes,padroes))) from blocos b;
 if exists(with volta as materialized (select * from eventos_recuperados where id>maior)
  (select * from eventos_dados except all select * from volta)
  union all (select * from volta except all select * from eventos_dados))
 then raise exception 'eventos divergentes';end if;
 truncate public.eventos_dados continue identity;
 return total;
end$$;
create function public._vinculo_evento() returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
 if (tg_op='DELETE' or new.id<>old.id) and exists(select from public.eventos_fechados b where old.id=any(b.produtos)) then raise exception 'produto com evento fechado'; end if;
 if tg_op='DELETE' then return old; end if;return new;
end$$;
create trigger preservar_evento before delete or update of id on public.produtos for each row execute function public._vinculo_evento();
create function public._id_evento() returns trigger language plpgsql security definer set search_path=pg_catalog as $$
begin
 if exists(select from novos where id<=(select max(ids[cardinality(ids)]) from public.eventos_fechados)) then raise exception 'id já reservado';end if;
 return null;
end$$;
create trigger validar_evento after insert on public.eventos_dados referencing new table as novos for each statement execute function public._id_evento();
create trigger validar_edicao_evento after update on public.eventos_dados referencing new table as novos for each statement execute function public._id_evento();
revoke all on function public._fechar_eventos(),public._vinculo_evento(),public._id_evento() from public,anon,authenticated,service_role;
create or replace view public.eventos as
 select id,produto_id,tipo,data,case when padrao_id is null then detalhe else public._padrao_mercado(padrao_id)||detalhe end detalhe
 from (select * from public.eventos_dados union all select * from public.eventos_recuperados) e;
select public._fechar_eventos();


do $$begin if current_database() not like 'labretapi%' or current_user<>'lab' or inet_server_addr() is not null then raise exception 'apenas no laboratório'; end if;
 if not exists(select from pg_policies where schemaname='public' and tablename='eventos_dados' and cmd='SELECT'
  and roles @> array['anon','authenticated']::name[] and qual='true') then raise exception 'política diferente'; end if;
end$$;
create schema arquivo_interno;
revoke all on schema arquivo_interno from public;
grant usage on schema arquivo_interno to service_role,anon,authenticated;
alter table public.eventos_fechados set schema arquivo_interno;
alter view public.eventos_recuperados set schema arquivo_interno;
create policy mesma_leitura on arquivo_interno.eventos_fechados for select to anon,authenticated using(true);
grant select(tipo,data,ids,produtos,detalhes,padroes) on arquivo_interno.eventos_fechados to anon,authenticated,service_role;
grant select on arquivo_interno.eventos_recuperados to anon,authenticated,service_role;
do $$declare definicao text;
begin
 for definicao in select pg_get_functiondef(oid) from pg_proc where pronamespace='public'::regnamespace and proname in ('_fechar_eventos','_vinculo_evento','_id_evento') loop
 execute regexp_replace(definicao,'(public\.)?(eventos_fechados|eventos_recuperados)','arquivo_interno.\2','g');
 end loop;
end$$;
alter view public.eventos set(security_invoker=true);

CREATE OR REPLACE FUNCTION public.computar_eventos()
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  total integer := 0;
  n integer;
begin
  with pares as (
    select produto_id, data, preco_atual,
           lag(preco_atual) over (partition by produto_id order by data) as anterior,
           lag(data)        over (partition by produto_id order by data) as data_anterior
    from snapshots
  )
  insert into public.eventos_dados (produto_id, tipo, data, detalhe)
  select p.produto_id, 'remarcacao', p.data,
         jsonb_build_object(
           'preco_de', p.anterior, 'preco_para', p.preco_atual,
           'queda_pct', round(100.0 * (p.anterior - p.preco_atual) / p.anterior, 2),
           'desde', p.data_anterior,
           'regra', 'K4: queda >= 5%; abaixo disso e arredondamento, nao decisao')
  from pares p
  where p.anterior is not null and p.preco_atual is not null
    and p.anterior > 0
    and p.preco_atual < p.anterior
    and (p.anterior - p.preco_atual) / p.anterior >= 0.05
    and not exists (select 1 from eventos e
                     where e.produto_id = p.produto_id and e.tipo = 'remarcacao'
                       and e.data = p.data)
  order by p.produto_id,p.data;
  get diagnostics n = row_count; total := total + n;

  with linhas as (
    select s.produto_id, s.data, s.grade_por_tamanho,
           lag(s.grade_por_tamanho) over (partition by s.produto_id order by s.data) as grade_anterior,
           lead(s.grade_por_tamanho) over (partition by s.produto_id order by s.data) as grade_seguinte
    from snapshots s
  ),
  voltas as (
    select l.produto_id, l.data, t.key as tamanho
    from linhas l
    cross join lateral jsonb_each(coalesce(l.grade_por_tamanho, '{}'::jsonb)) t
    where l.grade_anterior is not null
      and (l.grade_anterior -> t.key) = 'false'::jsonb
      and t.value = 'true'::jsonb
      and (l.grade_seguinte -> t.key) = 'true'::jsonb
  )
  insert into public.eventos_dados (produto_id, tipo, data, detalhe)
  select v.produto_id, 'reposicao', v.data,
         jsonb_build_object(
           'tamanhos', jsonb_agg(v.tamanho order by v.tamanho),
           'regra', '§23: indisponivel -> disponivel persistente por 2+ snapshots (debounce)')
  from voltas v
  where not exists (select 1 from eventos e
                     where e.produto_id = v.produto_id and e.tipo = 'reposicao'
                       and e.data = v.data)
  group by v.produto_id, v.data
  order by v.produto_id,v.data;
  get diagnostics n = row_count; total := total + n;

  with ultima_por_produto as (
    select p.id as produto_id, p.marca_id, max(s.data) as visto_em
    from produtos p join snapshots s on s.produto_id = p.id
    group by p.id, p.marca_id
  ),
  marca_saudavel as (
    select marca_id, max(data) as coletou_em
    from saude where fonte = 'varejo' and coalesce(visitados, 0) > 0
    group by marca_id
  )
  insert into public.eventos_dados (produto_id, tipo, data, detalhe)
  select u.produto_id, 'saida_de_linha', m.coletou_em,
         jsonb_build_object(
           'ultimo_avistamento', u.visto_em,
           'dias_ausente', (m.coletou_em - u.visto_em),
           'regra', 'K1: 14 dias ausente COM a marca coletando; sem essa condicao uma queda de site viraria saida de linha em massa')
  from ultima_por_produto u
  join marca_saudavel m on m.marca_id = u.marca_id
  where (m.coletou_em - u.visto_em) >= 14
    and not exists (select 1 from eventos e
                     where e.produto_id = u.produto_id and e.tipo = 'saida_de_linha')
    -- A61: o catalogo aposentado numa troca de plataforma nao saiu de linha;
    -- a mesma roupa segue a venda sob outro identificador.
    and not exists (select 1 from public.produtos_de_catalogo_aposentado ca
                     where ca.produto_id = u.produto_id)
  order by u.produto_id,m.coletou_em;
  get diagnostics n = row_count; total := total + n;

  return total;
end;
$function$;CREATE OR REPLACE FUNCTION public.eventos_recentes(tipo_evento text, limite integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  with painel as (
    select observado_em
    from public.observacoes_publicadas_do_painel
    where segmento = 'feminino_casual_br'
  ), selecionados as materialized (
    select e.id, e.produto_id, e.tipo, e.data, e.detalhe
    from public.eventos e
    join public.produtos p on p.id = e.produto_id
    where e.tipo = $1
      and $1 in ('reposicao', 'remarcacao', 'saida_de_linha')
      and p.segmento = 'feminino_casual_br'
    order by e.data desc, e.id desc
    limit least(greatest(coalesce($2, 200), 1), 400)
  ), por_peca as materialized (
  select e.id, count(*) filter (where (t.data,t.id)<=(e.data,e.id))::integer ordinal,
   nullif(e.data-min(t.data),0) dias_desde_a_primeira
  from selecionados e join public.eventos t on t.produto_id=e.produto_id and t.tipo=$1 group by e.id,e.data
 ), legiveis as (
    select e.id,
           e.tipo,
           e.data,
           (e.data - ((extract(isodow from e.data))::integer - 1)) as semana,
           m.nome as marca,
           p.titulo as peca,
           case when ep.ultimo_snapshot_em
                     >= (select observado_em from painel) - 14
             then public.url_publica_produto(p.url, m.nome)
             else null end as url_da_peca,
           p.imagem_url as imagem,
           e.detalhe,
           h.ordinal, h.dias_desde_a_primeira
    from selecionados e join por_peca h on h.id=e.id
    join public.produtos p on p.id = e.produto_id
    join public.marcas m on m.id = p.marca_id
    join public.estado_dos_produtos ep on ep.produto_id = p.id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', id,
    'tipo', tipo,
    'data', data,
    'semana', semana,
    'marca', marca,
    'peca', peca,
    'url_da_peca', url_da_peca,
    'imagem', imagem,
    'detalhe', detalhe,
    'ordinal', ordinal,
    'dias_desde_a_primeira', dias_desde_a_primeira
  ) order by data desc, id desc), '[]'::jsonb)
  from legiveis;
$function$
;
CREATE OR REPLACE FUNCTION public.resumo_de_eventos(tipo_evento text, dias integer DEFAULT 7, exemplos_por_marca integer DEFAULT 6, ate date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  with par as (
    select least(greatest(coalesce($2, 7), 1), 31) as janela,
           least(greatest(coalesce($3, 6), 1), 12) as teto
  ), janela as (






    select par.janela, par.teto, lim.ate, lim.ate - (par.janela - 1) as de
    from par
    cross join lateral (
      select coalesce($4, (
        select o.observado_em
        from public.observacoes_publicadas_do_painel o
        where o.segmento = 'feminino_casual_br')) as ate
    ) lim
    where lim.ate is not null
      and $1 in ('reposicao', 'remarcacao', 'saida_de_linha')
  ), anteriores as materialized (
   select distinct h.produto_id from public.eventos h cross join janela j where h.tipo=$1 and h.data<j.de
  ), no_periodo as (
    select e.id, e.produto_id, e.data, e.detalhe, m.nome as marca,
           p.titulo, p.imagem_url,
           case when ep.ultimo_snapshot_em >= j.ate - 14
                then public.url_publica_produto(p.url, m.nome) end as url_da_peca,
           anteriores.produto_id is not null as repetida,
           (e.detalhe->>'queda_pct')::numeric as queda_pct
    from janela j
    join public.eventos e
      on e.tipo = $1 and e.data between j.de and j.ate
    join public.produtos p
      on p.id = e.produto_id and p.segmento = 'feminino_casual_br'
    join public.marcas m on m.id = p.marca_id
    join public.estado_dos_produtos ep on ep.produto_id = p.id
    left join anteriores on anteriores.produto_id=e.produto_id
  ), sortimento as (



    select m.nome as marca, sd.pecas_ofertadas
    from janela j
    join public.sortimento_diario sd
      on sd.data = j.ate and sd.segmento = 'feminino_casual_br'
    join public.marcas m on m.id = sd.marca_id
  ), observadas as (




    select x.marca_id, count(*)::int as pecas_observadas
    from (
      select p.marca_id, s.produto_id
      from janela j
      join public.snapshots s on s.data between j.de and j.ate
      join public.produtos p on p.id = s.produto_id
        and p.segmento = 'feminino_casual_br'
      union
      select p.marca_id, e.produto_id
      from janela j
      join public.eventos e on e.data between j.de and j.ate
      join public.produtos p on p.id = e.produto_id
        and p.segmento = 'feminino_casual_br'
    ) x
    where exists (
      select 1 from janela j
      join public.snapshots s on s.data between j.de and j.ate
      join public.produtos p on p.id = s.produto_id
      where p.marca_id = x.marca_id
        and p.segmento = 'feminino_casual_br'
    )
    group by x.marca_id
  ), tamanhos as (
    select np.marca, tam.valor as tamanho, count(*) as n
    from no_periodo np
    cross join lateral jsonb_array_elements_text(
      coalesce(np.detalhe->'tamanhos', '[]'::jsonb)) tam(valor)
    group by np.marca, tam.valor
  ), tamanhos_top as (
    select marca, jsonb_agg(tamanho order by posicao) as tamanhos
    from (
      select marca, tamanho,
             row_number() over (partition by marca order by n desc, tamanho) as posicao
      from tamanhos
    ) t
    where posicao <= 3
    group by marca
  ), uma_por_peca as (



    select distinct on (np.produto_id) np.*
    from no_periodo np
    order by np.produto_id, np.data desc, np.id desc
  ), escolhidos as (
    select x.*
    from (
      select u.*, row_number() over (
               partition by u.marca order by u.data desc, u.id desc) as posicao
      from uma_por_peca u
    ) x
    cross join janela j
    where x.posicao <= j.teto
  ), por_peca as materialized (
  select e.id, count(*) filter (where (t.data,t.id)<=(e.data,e.id))::integer ordinal,
   nullif(e.data-min(t.data),0) dias_desde_a_primeira
  from escolhidos e join public.eventos t on t.produto_id=e.produto_id and t.tipo=$1 group by e.id,e.data
 ), exemplos as (





    select e.marca, jsonb_agg(jsonb_build_object(
             'peca', e.titulo,
             'imagem', e.imagem_url,
             'url_da_peca', e.url_da_peca,
             'data', e.data,
             'repetida', e.repetida,
             'ordinal', h.ordinal,
             'dias_desde_a_primeira', h.dias_desde_a_primeira,





             'detalhe', e.detalhe)
             order by e.posicao) as exemplos
    from escolhidos e
    join por_peca h on h.id=e.id
    group by e.marca
  ), por_marca as (
    select np.marca,
           count(distinct np.produto_id)::int as pecas,
           count(*)::int as eventos,
           count(distinct np.produto_id) filter (where np.repetida)::int
             as pecas_repetidas,
           max(np.queda_pct) as maior_queda_pct
    from no_periodo np
    group by np.marca
  )
  select jsonb_build_object(
    'tipo', $1,
    'de', (select de from janela),
    'ate', (select ate from janela),
    'dias', (select janela from janela),
    'dias_desde_o_fim', (select current_date - ate from janela),
    'unidade', 'produtos distintos com evento na janela',
    'denominador_em', (select j.ate from janela j
                        where exists (select 1 from public.sortimento_diario sd
                                       where sd.data = j.ate
                                         and sd.segmento = 'feminino_casual_br')),
    'total_pecas', (select count(distinct produto_id)::int from no_periodo),
    'total_eventos', (select count(*)::int from no_periodo),
    'marcas', coalesce((
      select jsonb_agg(jsonb_build_object(
        'marca', pm.marca,
        'pecas', pm.pecas,
        'eventos', pm.eventos,
        'pecas_repetidas', pm.pecas_repetidas,
        'maior_queda_pct', pm.maior_queda_pct,
        'pecas_ofertadas', s.pecas_ofertadas,
        'pecas_observadas', o.pecas_observadas,
        'por_mil_observadas', case when o.pecas_observadas > 0
          then round(1000.0 * pm.pecas / o.pecas_observadas, 1) end,
        'por_mil_ofertadas', case when coalesce(s.pecas_ofertadas, 0) > 0
          then round(1000.0 * pm.pecas / s.pecas_ofertadas, 1) end,
        'tamanhos', coalesce(tt.tamanhos, '[]'::jsonb),
        'exemplos', coalesce(ex.exemplos, '[]'::jsonb))
        order by pm.pecas desc, pm.marca)
      from por_marca pm
      left join sortimento s on s.marca = pm.marca
      left join public.marcas m on m.nome = pm.marca
      left join observadas o on o.marca_id = m.id
      left join tamanhos_top tt on tt.marca = pm.marca
      left join exemplos ex on ex.marca = pm.marca), '[]'::jsonb));
$function$
;
 do $$begin if pg_database_size(current_database())+163742850+6438912>415000000 then raise exception 'orçamento ultrapassado';end if;end$$;
 commit;
begin;
 do $$begin
 if current_database() not like 'labretapi%' or current_user<>'lab' or inet_server_addr() is not null then raise exception 'apenas laboratório';end if;
 if not pg_try_advisory_xact_lock(hashtextextended('canario:versao-coleta',0)) or not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running'))
 or exists(select from public.motor_lotes) then raise exception 'aguardar coleta ou motor'; end if;
 if pg_database_size(current_database()) + 163742850 + 6438912 + 40000000>415000000 then raise exception 'reserva insuficiente';end if;
 end$$;
 set local lock_timeout='1s';

do $$begin
 if current_database() not like 'labretapi%' or current_user<>'lab' or inet_server_addr() is not null then raise exception 'apenas em laboratório';end if;
 if not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running')) then raise exception 'aguardar motor'; end if;
end$$;
lock table public.historico_dia,public.entrada_snapshots in access exclusive mode nowait;
select public._conferir_historico();
alter table public.historico_dia rename to anterior;
create table public.dicionario(
 id bigint generated always as identity primary key, conteudo text not null,
 chave bytea not null unique check(chave=sha256(convert_to(conteudo,'UTF8')))
);
create table public.blocos(
 data date not null, bloco integer not null check(bloco>=0),n integer not null check(n between 1 and 1024),
 ids bigint[] not null,produtos bigint[] not null,originais numeric[] not null,atuais numeric[] not null,
 codigos bigint[] not null,grades jsonb[] not null,horas timestamptz[] not null,ofertas boolean[] not null,selo bytea not null,
 primary key(data,bloco),check(n=cardinality(ids) and n=cardinality(produtos) and n=cardinality(originais) and n=cardinality(atuais)
 and n=cardinality(codigos) and n=cardinality(grades) and n=cardinality(horas) and n=cardinality(ofertas)),
 check(array_position(ids,null) is null and array_position(produtos,null) is null and array_position(horas,null) is null)
);
alter table public.blocos enable row level security;
alter table public.dicionario enable row level security;
create function public._ler_textos(c bigint[]) returns text[] language sql stable strict
 set search_path=pg_catalog set enable_hashjoin=off set enable_mergejoin=off as $$
 select array_agg(d.conteudo order by t.ord)
 from unnest(c) with ordinality t(id,ord) left join public.dicionario d using(id)
$$;
create view public.historico_dia with(security_invoker=true) as
 select data,bloco,n,ids,produtos,originais,atuais,public._ler_textos(codigos) textos,grades,horas,ofertas,selo from public.blocos;
create function public._guardar_textos() returns trigger language plpgsql set search_path=pg_catalog as $$
declare c bigint[];
begin
 if new.selo is distinct from sha256(record_send(row(new.data,new.bloco,new.ids,new.produtos,new.originais,new.atuais,new.textos,new.grades,new.horas,new.ofertas)))
 then raise exception 'selo de origem divergente';end if;
 insert into public.dicionario(conteudo,chave)
 select distinct t collate "C",sha256(textsend(t)) from unnest(new.textos) t where t is not null
 on conflict(chave) do nothing;
 select array_agg((select d.id from public.dicionario d where d.chave=sha256(textsend(t))) order by pos)
 into c from unnest(new.textos) with ordinality a(t,pos);
 if record_send(row(public._ler_textos(c)))<>record_send(row(new.textos)) then raise exception 'conflito no dicionário'; end if;
 insert into public.blocos values(new.data,new.bloco,new.n,new.ids,new.produtos,new.originais,new.atuais,c,new.grades,new.horas,new.ofertas,new.selo);
 return new;
end$$;
create trigger montar_textos instead of insert on public.historico_dia for each row execute function public._guardar_textos();
revoke all on public.dicionario,public.blocos,public.historico_dia from public,anon,authenticated,service_role;
grant select on public.dicionario,public.blocos,public.historico_dia to service_role;
revoke all on function public._guardar_textos(),public._ler_textos(bigint[]) from public,anon,authenticated,service_role;
grant execute on function public._ler_textos(bigint[]) to service_role;
insert into public.historico_dia select * from public.anterior order by data,bloco;
create or replace view public.selos_atuais as select data,sum(n) n,sha256(string_agg(selo,''::bytea order by bloco)) selo from public.historico_dia group by data;
create or replace view public.snapshots with(security_invoker=true) as
 select * from public.entrada_snapshots
 union all
 select x.id,x.produto_id,b.data,x.po,x.pa,(select d.conteudo from public.dicionario d where d.id=x.codigo),x.grade,x.hora,x.oferta
 from public.blocos b cross join lateral unnest(b.ids,b.produtos,b.originais,b.atuais,b.codigos,b.grades,b.horas,b.ofertas)
 x(id,produto_id,po,pa,codigo,grade,hora,oferta);
select public._conferir_historico();
do $$begin
 if exists((select * from anterior except all select * from historico_dia) union all
 (select * from historico_dia except all select * from anterior)) then raise exception 'divergência de conteúdo'; end if;
end$$;
drop table public.anterior restrict;
create function public._limpar_textos() returns bigint language plpgsql set search_path=pg_catalog as $$
declare total bigint;
begin
 if not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running')) then raise exception 'motor ocupado';end if;
 lock table public.blocos,public.dicionario in share row exclusive mode nowait;
 with usados as materialized (select distinct unnest(codigos) id from public.blocos)
 delete from public.dicionario d where not exists(select from usados u where u.id=d.id);
 get diagnostics total=row_count;
 perform public._conferir_historico();
 return total;
end$$;
revoke all on function public._limpar_textos() from public,anon,authenticated,service_role;


 do $$begin if pg_database_size(current_database())+163742850+6438912>415000000 then raise exception 'orçamento ultrapassado';end if;end$$;
 commit;
