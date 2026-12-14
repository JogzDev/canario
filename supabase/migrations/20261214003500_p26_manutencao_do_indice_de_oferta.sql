-- P26. Em 13/12 o índice ocupava 27.058.176 bytes. Com as mesmas 124.233
-- linhas na tabela, REINDEX reduziu o índice a 2.342.912 bytes. A mudança
-- diária da chave de data volta a criar páginas pouco ocupadas.
-- 02:07 BRT fica entre a manutenção do cron e a coleta das 03:17.
-- O comando fica no agendador, sem função exposta pela API.
do $instalar$
declare
  nome constant text := 'canario-indice-de-oferta';
  agenda constant text := '7 5 * * *';
  comando constant text := $tarefa$
set local statement_timeout = '30s';
set local lock_timeout = '1s';
do $manutencao$
declare
  alvo constant regclass := 'public.estado_produtos_oferta_recente'::regclass;
  antes bigint := pg_relation_size(alvo);
  estimativa bigint;
  cota bigint;
  wal bigint;
begin
  if antes < 8000000 or exists (
    select 1 from public.motor_execucoes where status in ('queued', 'running')
  ) then return; end if;

  -- Estimativa conservadora por entrada (28 bytes a 90% + páginas internas).
  select 65536 + 32 * count(*) into estimativa
    from public.estado_dos_produtos where ofertavel is true;
  if antes < 2 * estimativa then return; end if;

  select sum(pg_database_size(oid)) into cota from pg_database;
  select coalesce(sum(size), 0) into wal from pg_ls_waldir();
  if cota + wal + 2 * antes > 900000000 then
    raise exception 'P26: sem margem para a cópia e o WAL';
  end if;
  if not exists (
    select 1 from pg_index where indexrelid = alvo
    and indrelid = 'public.estado_dos_produtos'::regclass
    and indisvalid and indisready
  ) then raise exception 'P26: índice inesperado'; end if;

  -- Se houver acesso concorrente, tentar de novo na próxima madrugada.
  begin
    lock table public.estado_dos_produtos in access exclusive mode nowait;
  exception when lock_not_available then return;
  end;
  reindex index public.estado_produtos_oferta_recente;
  if pg_relation_size(alvo) >= antes then
    raise exception 'P26: índice não encolheu, cancelando reconstrução';
  end if;
end
$manutencao$;
$tarefa$;
  id bigint;
begin
  if current_user <> 'postgres' or exists (
    select 1 from cron.job where jobname = nome and username <> current_user
  ) then raise exception 'P26: proprietário inesperado'; end if;
  id := cron.schedule(nome, agenda, comando);
  perform cron.alter_job(id, active := true);
  if not exists (select 1 from cron.job where jobid = id and active
    and database = current_database() and username = current_user
    and jobname = nome and schedule = agenda and command = comando)
  then raise exception 'P26: agendamento divergente'; end if;
end
$instalar$;
