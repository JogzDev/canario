-- Reproduz em laboratório as políticas de leitura da camada P28.
begin;
do $$begin if current_database() not like 'labretapi%' or current_user<>'lab' or inet_server_addr() is not null then raise exception 'apenas no laboratório'; end if;end$$;
alter table public.eventos_dados enable row level security;
create policy leitura_projetada on public.eventos_dados for select to anon,authenticated using(true);
alter view public.eventos set(security_invoker=true);
grant select on public.eventos,public.eventos_dados to service_role;
grant select(id,produto_id,tipo,data,detalhe) on public.eventos to anon,authenticated;
grant select(id,produto_id,tipo,data,detalhe,padrao_id) on public.eventos_dados to anon,authenticated;
grant execute on function public._padrao_mercado(smallint) to service_role,anon,authenticated;
commit;
