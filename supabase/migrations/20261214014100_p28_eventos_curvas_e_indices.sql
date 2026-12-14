-- Troca estrutural, sem reescrever as linhas existentes. O preenchimento
-- posterior de padrao_id é separado para limitar WAL e bloqueios.
set local lock_timeout = '2s';
do $guarda$
begin
  if not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
     or exists (select from public.motor_execucoes where status in ('queued','running'))
  then raise exception 'Motor ocupado'; end if;
end $guarda$;
lock table public.eventos, public.curva_tamanhos, public.indices_semanais in access exclusive mode nowait;
-- As vistas de projeção seguem o OID da tabela ao renomear. Reassociá-las
-- à leitura completa preserva também os campos unidade e regra.
create temp table _projecoes on commit drop as
 select viewname,definition from pg_views where schemaname='public'
 and viewname in ('eventos_da_semana','indices_do_app');

alter table public.eventos rename to eventos_dados;
alter table public.eventos_dados add column padrao_id smallint
  check (padrao_id is null or (padrao_id in (5,4,3) and jsonb_typeof(detalhe) is not distinct from 'object'));
create trigger separar_padrao before insert or update of detalhe on public.eventos_dados
for each row execute function public._separar_padrao('detalhe', '{5,4,3}');

create view public.eventos with (security_invoker=true) as
  select id, produto_id, tipo, data,
    case when padrao_id is null then detalhe
      else public._padrao_mercado(padrao_id) || detalhe end as detalhe
  from public.eventos_dados;
revoke all on public.eventos from public, anon, authenticated, service_role;
grant select on public.eventos to service_role;
-- acesso-publico: as mesmas cinco colunas necessárias à vitrine de eventos, sob RLS.
grant select (id, produto_id, tipo, data, detalhe) on public.eventos to anon, authenticated;
-- acesso-publico: o código também precisa ser lido pela vista security_invoker.
grant select (padrao_id) on public.eventos_dados to anon, authenticated;

alter table public.curva_tamanhos rename to curva_tamanhos_dados;
revoke insert, update, delete, truncate, references, trigger on public.curva_tamanhos_dados from public, anon, authenticated;
alter table public.curva_tamanhos_dados add column padrao_id smallint
  check (padrao_id is null or (padrao_id in (2,1) and jsonb_typeof(meta) is not distinct from 'object'));
create trigger separar_padrao before insert or update of meta on public.curva_tamanhos_dados
for each row execute function public._separar_padrao('meta', '{2,1}');

create view public.curva_tamanhos with (security_invoker=true) as
  select id, termo_id, segmento, semana, sistema, faixa, rotulo, n_grades, n_pares, n_indisponivel, n_quebrou, share_indisponivel,
    case when padrao_id is null then meta
      else public._padrao_mercado(padrao_id) || meta end as meta, computado_em, n_em_risco, taxa_quebra
  from public.curva_tamanhos_dados;
revoke all on public.curva_tamanhos from public, anon, authenticated, service_role;
grant select on public.curva_tamanhos to service_role;
-- acesso-publico: conserva somente a leitura que já existia sob as políticas da tabela de origem.
grant select on public.curva_tamanhos to anon, authenticated;

alter table public.indices_semanais rename to indices_semanais_dados;
revoke insert, update, delete, truncate, references, trigger on public.indices_semanais_dados from public, anon, authenticated;
alter table public.indices_semanais_dados add column padrao_id smallint
  check (padrao_id is null or (padrao_id in (7,6) and jsonb_typeof(meta) is not distinct from 'object'));
create trigger separar_padrao before insert or update of meta on public.indices_semanais_dados
for each row execute function public._separar_padrao('meta', '{7,6}');

create view public.indices_semanais with (security_invoker=true) as
  select id, termo_id, segmento, semana, indice, estado, pernas_ativas, n_pernas,
    case when padrao_id is null then meta
      else public._padrao_mercado(padrao_id) || meta end as meta, computado_em
  from public.indices_semanais_dados;
revoke all on public.indices_semanais from public, anon, authenticated, service_role;
grant select on public.indices_semanais to service_role;
-- acesso-publico: conserva somente a leitura que já existia sob as políticas da tabela de origem.
grant select on public.indices_semanais to anon, authenticated;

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
  alvo := 'public.computar_eventos()'::regprocedure;
  if (select md5(prosrc) from pg_proc where oid=alvo) <> '4d321b8152b98a937f70819dcd50bb69' then
    raise exception 'Definição inesperada de %', alvo;
  end if;
  codigo := pg_get_functiondef(alvo);
  anterior := codigo;
  codigo := replace(codigo, $de$insert into eventos ($de$,
    $para$insert into public.eventos_dados ($para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  execute codigo;
  alvo := 'public.computar_curva_tamanhos(integer)'::regprocedure;
  if (select md5(prosrc) from pg_proc where oid=alvo) <> 'f489a717db66235488f9dc6d978dd72d' then
    raise exception 'Definição inesperada de %', alvo;
  end if;
  codigo := pg_get_functiondef(alvo);
  anterior := codigo;
  codigo := replace(codigo, $de$delete from public.curva_tamanhos c$de$,
    $para$delete from public.curva_tamanhos_dados c$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  anterior := codigo;
  codigo := replace(codigo, $de$insert into curva_tamanhos$de$,
    $para$insert into public.curva_tamanhos_dados$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  anterior := codigo;
  codigo := replace(codigo, $de$meta = excluded.meta,$de$,
    $para$padrao_id = excluded.padrao_id, meta = excluded.meta,$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  execute codigo;
  alvo := 'public.computar_indice()'::regprocedure;
  if (select md5(prosrc) from pg_proc where oid=alvo) <> 'a39953b92620aad3f5fed802fee4a268' then
    raise exception 'Definição inesperada de %', alvo;
  end if;
  codigo := pg_get_functiondef(alvo);
  anterior := codigo;
  codigo := replace(codigo, $de$delete from indices_semanais i$de$,
    $para$delete from public.indices_semanais_dados i$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  anterior := codigo;
  codigo := replace(codigo, $de$insert into indices_semanais as atual$de$,
    $para$insert into public.indices_semanais_dados as atual$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  anterior := codigo;
  codigo := replace(codigo, $de$meta = excluded.meta,$de$,
    $para$padrao_id = excluded.padrao_id, meta = excluded.meta,$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  anterior := codigo;
  codigo := replace(codigo, $de$or (atual.meta - 'computado_em')$de$,
    $para$or atual.padrao_id is distinct from excluded.padrao_id
     or (atual.meta - 'computado_em')$para$);
  if codigo = anterior then raise exception 'Trecho não encontrado em %', alvo; end if;
  execute codigo;
end $adaptar$;
notify pgrst, 'reload schema';
