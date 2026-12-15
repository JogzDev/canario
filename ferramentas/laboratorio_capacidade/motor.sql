-- P32. Reaproveita o catálogo de teste. Só a fila e o preparo interessam
-- aqui. A função de cálculo abaixo permite induzir um erro após a aplicação.
create schema cron;
create table cron.job (jobid bigint, jobname text);
insert into cron.job values (1, 'canario-motor-dispatcher');

create table public.motor_execucoes (
  execucao uuid primary key, total_produtos integer, status text,
  cron_job_id bigint, solicitado_em timestamptz default now(),
  iniciado_em timestamptz, concluido_em timestamptz, erro text, resultado jsonb
);
create unlogged table public.motor_produtos_stage (execucao uuid);
create unlogged table public.motor_termos_stage (execucao uuid);
create table public.marcas (id integer primary key, segmento text);
insert into public.marcas values (1, 'feminino_casual_br');
alter table public.produtos add column marca_id integer default 1;
alter table public.produto_termos drop constraint produto_termos_pkey;
alter table public.produto_termos add column origem text default 'titulo';
alter table public.produto_termos add primary key (produto_id, termo_id, origem);
insert into public.produto_termos values (1, 'preto', 'manual'), (1, 'preto', 'visao');

create function public.computar_motor() returns jsonb language plpgsql as $$
begin
  if current_setting('lab.falhar', true) = 'sim' then
    raise exception 'falha induzida no cálculo';
  end if;
  return '{}'::jsonb;
end $$;

create function lab.assinar(itens jsonb) returns text language sql as $$
  select encode(sha256(convert_to(itens::text, 'UTF8')), 'hex')
$$;
