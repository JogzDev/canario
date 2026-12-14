-- Troca estrutural, sem reescrever as linhas existentes. O preenchimento
-- posterior de padrao_id é separado para limitar WAL e bloqueios.
set local lock_timeout = '2s';
do $guarda$
begin
  if not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
     or exists (select from public.motor_execucoes where status in ('queued','running'))
  then raise exception 'Motor ocupado'; end if;
end $guarda$;
lock table public.series_semanais in access exclusive mode nowait;
-- As vistas de projeção seguem o OID da tabela ao renomear. Reassociá-las
-- à leitura completa preserva também os campos unidade e regra.
create temp table _projecoes on commit drop as
 select viewname,definition from pg_views where schemaname='public'
 and viewname in ('series_do_app','cobertura_da_busca','cobertura_por_celula');

alter table public.series_semanais rename to series_semanais_dados;
revoke insert, update, delete, truncate, references, trigger on public.series_semanais_dados from public, anon, authenticated;
alter table public.series_semanais_dados add column padrao_id smallint
  check (padrao_id is null or (padrao_id in (12,11,10,9) and jsonb_typeof(meta) is not distinct from 'object'));
create trigger separar_padrao before insert or update of meta on public.series_semanais_dados
for each row execute function public._separar_padrao('meta', '{12,11,10,9}');

create view public.series_semanais with (security_invoker=true) as
  select id, termo_id, segmento, fonte, semana, valor_bruto, z, n_amostra,
    case when padrao_id is null then meta
      else public._padrao_mercado(padrao_id) || meta end as meta
  from public.series_semanais_dados;
revoke all on public.series_semanais from public, anon, authenticated, service_role;
grant select on public.series_semanais to service_role;
-- acesso-publico: conserva somente a leitura que já existia sob as políticas da tabela de origem.
grant select on public.series_semanais to anon, authenticated;

do $repor$
declare v record;
begin
  for v in select * from pg_temp._projecoes loop
    execute format('create or replace view public.%I %s as %s',v.viewname,
      case when v.viewname='cobertura_da_busca' then '' else 'with (security_invoker=true)' end,
      v.definition);
  end loop;
end $repor$;
drop table pg_temp._projecoes;
-- Redirecionar as escritas somente sobre o corpo conferido no laboratório.
-- Cada troca tem de existir. O hash impede sobrescrever uma mudança concorrente.
do $adaptar$
declare
  alvo regprocedure;
  codigo text;
  anterior text;
begin
  alvo := 'public.computar_serie_editorial()'::regprocedure;
  if (select md5(prosrc) from pg_proc where oid=alvo) <> 'fc362accc02973590e74362f68cb064c' then
    raise exception 'Definição inesperada de %', alvo;
  end if;
  codigo := pg_get_functiondef(alvo);
  anterior := codigo;
  codigo := replace(codigo, $de$insert into series_semanais ($de$,
    $para$insert into public.series_semanais_dados ($para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  anterior := codigo;
  codigo := replace(codigo, $de$update series_semanais s$de$,
    $para$update public.series_semanais_dados s$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  anterior := codigo;
  codigo := replace(codigo, $de$meta = n.meta$de$,
    $para$padrao_id = null, meta = n.meta$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  anterior := codigo;
  codigo := replace(codigo, $de$or s.meta is distinct from n.meta$de$,
    $para$or (case when s.padrao_id is null then s.meta else public._padrao_mercado(s.padrao_id) || s.meta end) is distinct from n.meta$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  execute codigo;
  alvo := 'public.computar_serie_varejo()'::regprocedure;
  if (select md5(prosrc) from pg_proc where oid=alvo) <> 'b53b4fda181081ad49a47499c81051c0' then
    raise exception 'Definição inesperada de %', alvo;
  end if;
  codigo := pg_get_functiondef(alvo);
  anterior := codigo;
  codigo := replace(codigo, $de$delete from public.series_semanais s$de$,
    $para$delete from public.series_semanais_dados s$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  anterior := codigo;
  codigo := replace(codigo, $de$insert into public.series_semanais
$de$,
    $para$insert into public.series_semanais_dados as series_semanais
$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  anterior := codigo;
  codigo := replace(codigo, $de$meta        = excluded.meta$de$,
    $para$padrao_id = excluded.padrao_id, meta = excluded.meta$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  anterior := codigo;
  codigo := replace(codigo, $de$or (series_semanais.meta - 'computado_em')$de$,
    $para$or series_semanais.padrao_id is distinct from excluded.padrao_id
       or (series_semanais.meta - 'computado_em')$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  execute codigo;
  alvo := 'public.substituir_serie_editorial(text,jsonb)'::regprocedure;
  if (select md5(prosrc) from pg_proc where oid=alvo) <> '9281c3398d47714ae52cdfb3b9704d7c' then
    raise exception 'Definição inesperada de %', alvo;
  end if;
  codigo := pg_get_functiondef(alvo);
  anterior := codigo;
  codigo := replace(codigo, $de$delete from public.series_semanais where$de$,
    $para$delete from public.series_semanais_dados where$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  anterior := codigo;
  codigo := replace(codigo, $de$insert into public.series_semanais
$de$,
    $para$insert into public.series_semanais_dados
$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  execute codigo;
  alvo := 'public.computar_z()'::regprocedure;
  if (select md5(prosrc) from pg_proc where oid=alvo) <> '49408525c2caeb6ae4701521add486fe' then
    raise exception 'Definição inesperada de %', alvo;
  end if;
  codigo := pg_get_functiondef(alvo);
  anterior := codigo;
  codigo := replace(codigo, $de$update series_semanais s$de$,
    $para$update public.series_semanais_dados s$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  execute codigo;
end $adaptar$;
-- POST com resolução de conflitos requer a chave da tabela física.
-- O coletor só envia os campos originais, nunca o código do dicionário.
create function public._gravar_series_semanais(linhas jsonb)
returns integer language plpgsql security invoker
set search_path = pg_catalog
as $gravar$
declare alteradas integer;
begin
  insert into public.series_semanais_dados as atual
    (termo_id, segmento, fonte, semana, valor_bruto, z, n_amostra, meta)
  select termo_id, segmento, fonte, semana, valor_bruto, z, n_amostra, meta
    from jsonb_to_recordset(linhas) as carga(
      termo_id text, segmento text, fonte text, semana date,
      valor_bruto numeric, z numeric, n_amostra integer, meta jsonb)
  on conflict (termo_id, segmento, fonte, semana) do update
    set valor_bruto = excluded.valor_bruto, z = excluded.z,
        n_amostra = excluded.n_amostra, meta = excluded.meta, padrao_id = excluded.padrao_id
  where (atual.valor_bruto, atual.z, atual.n_amostra, atual.meta, atual.padrao_id)
     is distinct from
        (excluded.valor_bruto, excluded.z, excluded.n_amostra, excluded.meta, excluded.padrao_id);
  get diagnostics alteradas = row_count;
  return alteradas;
end;
$gravar$;
revoke all on function public._gravar_series_semanais(jsonb) from public, anon, authenticated;
grant execute on function public._gravar_series_semanais(jsonb) to service_role;

notify pgrst, 'reload schema';
