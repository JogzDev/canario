-- Fila em memória do laboratório. Nenhuma requisição real ao GitHub.
create schema net;
create table net._http_response (id bigint primary key,status_code integer,content text);
create table public.gatilhos_do_pipeline (
  tipo text, data_operacional date, pedidos bigint[] default '{}',
  respostas int[] default '{}', unique(tipo,data_operacional)
);
create table public.chamadas (
  id bigint generated always as identity primary key, metodo text, caminho text, corpo jsonb
);
create function public._token_do_github() returns boolean language sql as $$ select true $$;
create function public._chamar_github(text,text,jsonb default null) returns bigint language sql as $$
  insert into public.chamadas(metodo,caminho,corpo) values($1,$2,$3) returning id
$$;
