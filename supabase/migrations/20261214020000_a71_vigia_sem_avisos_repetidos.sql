-- A71. Preserva os horários, a segunda tentativa e a separação dos painéis.
create or replace function public.registrar_respostas_do_pipeline()
returns integer
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  n integer;
  hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  incidentes jsonb;
  pedido bigint;
begin
  update public.gatilhos_do_pipeline g
     set respostas = coalesce((
       select array_agg(r.status_code order by u.ordem)
       from unnest(g.pedidos) with ordinality as u(id, ordem)
       left join net._http_response r on r.id = u.id), '{}')
   where g.data_operacional >= (now() at time zone 'America/Sao_Paulo')::date - 1
     and (cardinality(g.respostas) < cardinality(g.pedidos)
          or array_position(g.respostas, null) is not null);
  get diagnostics n = row_count;

  -- O segundo pedido da vigia consulta o mesmo rótulo usado pelo job alerta.
  -- pg_net é assíncrono. Só uma resposta HTTP 200 com lista vazia autoriza
  -- a criação de um incidente. Uma falha de rede não prova ausência.
  select r.content::jsonb into incidentes
    from public.gatilhos_do_pipeline g
    join net._http_response r on r.id=g.pedidos[2]
   where g.data_operacional=hoje and g.tipo='vigia'
     and cardinality(g.pedidos)=2 and r.status_code=200
   for update of g;
  if incidentes = '[]'::jsonb
     and not exists(select from public.observacoes_publicadas_do_painel
       where segmento='feminino_casual_br' and observado_em>=hoje)
     and not exists(select from public.saude s left join public.marcas m on m.id=s.marca_id
       where s.data=hoje and (s.marca_id is null or m.segmento='feminino_casual_br'))
  then
    pedido := public._chamar_github('POST','/issues',jsonb_build_object(
      'labels',jsonb_build_array('pipeline-vermelho'),
      'title','Coleta diária sem observações do painel',
      'body',format('Até o meio-dia de %s nenhuma fonte do painel principal tinha registrado a coleta. A rotina pediu uma nova tentativa. O primeiro ciclo saudável fechará este incidente.', to_char(hoje,'DD/MM/YYYY'))));
    if pedido is not null then
      update public.gatilhos_do_pipeline set pedidos=array_append(pedidos,pedido)
       where tipo='vigia' and data_operacional=hoje;
    end if;
  end if;
  return n;
end;
$function$;

create or replace function public.vigiar_pipeline_diario()
returns text
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  publicado date;
  redisparo bigint;
  consulta bigint;
begin
  select observado_em into publicado
  from public.observacoes_publicadas_do_painel
  where segmento = 'feminino_casual_br';
  if publicado >= hoje then
    return 'painel publicado em ' || publicado;
  end if;
  -- Saude de hoje gravada por uma fonte do PAINEL PRINCIPAL prova que o
  -- pipeline rodou; a falha dele tem a issue de incidente do job `alerta`.
  -- As coletas do catalogo candidato e da direcao internacional tem agenda
  -- propria e gravam saude das marcas delas: nao contam.
  if exists (select 1 from public.saude s
             left join public.marcas m on m.id = s.marca_id
             where s.data = hoje
               and (s.marca_id is null or m.segmento = 'feminino_casual_br')) then
    return 'o pipeline de ' || hoje || ' rodou; publicacao pendente fica com o alerta do pipeline';
  end if;
  if public._token_do_github() is null then
    return 'pipeline de ' || hoje || ' nao rodou e nao ha token para avisar';
  end if;
  insert into public.gatilhos_do_pipeline (tipo, data_operacional)
  values ('vigia', hoje)
  on conflict (tipo, data_operacional) do nothing;
  if not found then
    return 'a vigia ja agiu em ' || hoje;
  end if;

  perform public.registrar_respostas_do_pipeline();
  redisparo := public._chamar_github(
    'POST', '/actions/workflows/pipeline-diario.yml/dispatches',
    jsonb_build_object('ref', 'main'));

  consulta := public._chamar_github(
    'GET','/issues?state=open&labels=pipeline-vermelho&per_page=1');
  update public.gatilhos_do_pipeline
     set pedidos = array[redisparo, consulta]
   where tipo = 'vigia' and data_operacional = hoje;
  return 'pipeline de ' || hoje || ' pedido de novo e incidente em consulta';
end;
$function$;

revoke all on function public.vigiar_pipeline_diario() from public, anon, authenticated, service_role;
revoke all on function public.registrar_respostas_do_pipeline() from public, anon, authenticated, service_role;
