-- Completa as quatro tabelas do laboratório e as projeções que dependem
-- dos JSONs. A publicação real tem um id além da chave de negócio.
create table public.motor_execucoes (status text);
alter table public.series_semanais add column id bigint generated always as identity;
create table public.indices_semanais (
  id bigint generated always as identity primary key, termo_id text not null,
  segmento text not null, semana date not null, indice numeric, estado text,
  pernas_ativas text[], n_pernas integer, meta jsonb,
  computado_em timestamptz not null default now(), unique (termo_id, segmento, semana)
);
create table public.denominador_editorial (fonte text, semana date, total_janela_4sem int);
grant all on public.indices_semanais, public.series_semanais to service_role;
grant select on public.denominador_editorial to service_role;
grant select (id, produto_id, tipo, data, detalhe) on public.eventos to anon, authenticated;
grant select on public.indices_semanais, public.series_semanais to anon, authenticated;
create view public.eventos_da_semana with (security_invoker=true) as
  select id, detalhe from public.eventos;
create view public.series_do_app with (security_invoker=true) as
  select id, meta->>'unidade' as unidade from public.series_semanais;
create view public.indices_do_app with (security_invoker=true) as
  select id, meta->>'pesos' as pesos from public.indices_semanais;
grant select on public.eventos_da_semana, public.indices_do_app, public.series_do_app to anon, authenticated;
insert into public.eventos (produto_id,tipo,data,detalhe) values
  (1,'remarcacao',current_date,'{"regra":"K4: queda >= 5%; abaixo disso e arredondamento, nao decisao","preco":124.90}'),
  (1,'remarcacao',current_date-1,'{"regra":"K4 revisada","preco":124.91}'),
  (1,'remarcacao',current_date-2,null);
insert into public.series_semanais (termo_id,segmento,fonte,semana,valor_bruto,z,meta)
values ('p27','lab','busca',current_date,10,1,
        '{"alinhamento":"domingo do Trends -> segunda ISO seguinte (6 de 7 dias em comum)","exemplos":[1,3,2]}');
