do $$
declare hoje date := (now() at time zone 'America/Sao_Paulo')::date;
begin
  delete from public.saude;
  update public.observacoes_publicadas_do_painel set observado_em=hoje-1;
  assert not has_function_privilege('service_role','public.vigiar_pipeline_diario()','execute'),
    'vigia exposta';
  perform public.vigiar_pipeline_diario();
  perform public.vigiar_pipeline_diario();
  assert (select count(*) from public.chamadas where caminho like '%/dispatches')=1, 'redisparo duplicado';
  assert (select count(*) from public.chamadas where metodo='GET' and caminho like '%pipeline-vermelho%')=1,
    'não consultou o incidente';
  insert into net._http_response select id,200,'[{"number":12}]' from public.chamadas where metodo='GET';
  perform public.registrar_respostas_do_pipeline();
  assert not exists(select from public.chamadas where caminho='/issues'), 'aviso repetido';
  update net._http_response set content='[]',status_code=503;
  perform public.registrar_respostas_do_pipeline();
  assert not exists(select from public.chamadas where caminho='/issues'), 'erro interpretado como lista vazia';
  update net._http_response set status_code=200;
  insert into public.saude(data,fonte,visitados) values (hoje,'editorial',1);
  perform public.registrar_respostas_do_pipeline();
  assert not exists(select from public.chamadas where caminho='/issues'), 'alertou após início da coleta';
  delete from public.saude;
  perform public.registrar_respostas_do_pipeline();
  perform public.registrar_respostas_do_pipeline();
  assert (select count(*) from public.chamadas where caminho='/issues'
    and corpo->'labels' ? 'pipeline-vermelho')=1,'não abriu um único incidente';
end $$;
