-- P31. Recuperar espaço físico após a poda normal, sem mudar a retenção.
-- O cron opera fora do horário de publicação. A ausência de espaço ocioso,
-- um leitor concorrente ou a fila do motor adiam a operação.
do $instalar$
declare
  nome constant text := 'canario-espaco-das-observacoes';
  agenda constant text := '23 5 * * *';
  comando constant text := $tarefa$
set local lock_timeout = '1s';
set local statement_timeout = '40s';
do $manutencao$
declare
  alvo constant regclass := 'public.snapshots'::regclass;
  antes bigint := pg_total_relation_size(alvo);
  cota bigint;
  wal bigint;
  novo bigint;
  total bigint;
  assinatura text;
  validos integer;
begin
  select sum(pg_database_size(oid)) into cota from pg_database;
  if cota <= 350000000 or antes < 12000000
     or exists (select from public.motor_execucoes where status in ('queued','running'))
     or not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
  then return; end if;

  -- Base do roteiro 92. Acrescentar espaço de páginas de controle e arredondar
  -- para cima. Só compensa se houver pelo menos 8 MB e 30% de folga.
  select count(*), 262144 + ceil(sum(((pg_column_size(s.*) + 7) / 8) * 8 + 4) * 1.03
      + count(*) * 48 / 0.90 * 1.01)::bigint
    into total, novo from public.snapshots s;
  if total=0 or novo is null or antes-novo < 8000000 or novo > 0.70*antes then return; end if;
  select coalesce(sum(size),0) into wal from pg_ls_waldir();
  if cota + wal + 3*novo > 900000000 or cota + 1.2*novo >= 450000000 then return; end if;

  begin
    lock table public.snapshots in access exclusive mode nowait;
  exception when lock_not_available then return;
  end;
  if pg_total_relation_size(alvo) <> antes then return; end if;
  select count(*) filter (where x.indisvalid and x.indisready and x.indisunique
     and ((i.relname='snapshots_pkey' and x.indisprimary)
       or (i.relname='snapshots_produto_id_data_key' and not x.indisprimary)))
    into validos from pg_index x join pg_class i on i.oid=x.indexrelid
    where x.indrelid=alvo;
  if validos<>2 or (select count(*) from pg_index where indrelid=alvo)<>2
    then raise exception 'P31: índices inesperados'; end if;

  select md5(string_agg(md5(row_to_json(s)::text), '' order by id))
    into assinatura from public.snapshots s;
  cluster public.snapshots using snapshots_produto_id_data_key;
  alter table public.snapshots set without cluster;
  if pg_total_relation_size(alvo) >= antes or (select count(*) from public.snapshots)<>total
     or exists (select from pg_index where indrelid=alvo and (not indisready or not indisvalid))
     or (select md5(string_agg(md5(row_to_json(s)::text), '' order by id))
         from public.snapshots s) is distinct from assinatura
  then raise exception 'P31: sem ganho ou conteúdo divergente'; end if;
end
$manutencao$;
$tarefa$;
  id bigint;
begin
  if current_user <> 'postgres' or exists (
    select 1 from cron.job where jobname=nome and username<>current_user
  ) then raise exception 'P31: proprietário inesperado'; end if;
  id := cron.schedule(nome,agenda,comando);
  perform cron.alter_job(id,active:=true);
  if not exists (select from cron.job where jobid=id and active
    and database=current_database() and username=current_user
    and jobname=nome and schedule=agenda and command=comando)
  then raise exception 'P31: agendamento divergente'; end if;
end
$instalar$;
