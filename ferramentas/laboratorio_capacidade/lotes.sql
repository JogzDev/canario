-- P32. Exercita a migração pela fila. Um erro diferente do esperado deve falhar.
do $$
declare
  e uuid;
  itens_ok jsonb;
  selo_ok text;
  n integer;
  antes jsonb;
  modo text;
begin
  if has_table_privilege('anon', 'motor_lotes', 'select, insert, update')
     or has_table_privilege('authenticated', 'motor_lotes', 'select, insert, update')
     or has_function_privilege('service_role', 'aplicar_lotes(uuid,integer)', 'execute')
     or has_function_privilege('authenticated', 'solicitar_publicacao_lotes(uuid,integer,text)', 'execute')
     or not has_function_privilege('service_role', 'solicitar_publicacao_lotes(uuid,integer,text)', 'execute') then
    raise exception 'permissões de preparo incorretas';
  end if;
  select count(*), jsonb_agg(jsonb_build_array(id, 'feminino_casual_br', array['vestido']) order by id)
    into n, itens_ok from produtos;
  select jsonb_agg(t order by produto_id, termo_id, origem) into antes from produto_termos t;
  selo_ok := encode(sha256(convert_to(lab.assinar(itens_ok), 'UTF8')), 'hex');

  foreach modo in array array['interromper', 'corromper', 'concluir'] loop
    e := gen_random_uuid();
    if (preparar_stage_motor()->>'formato') is distinct from 'lotes-v1' then
      raise exception 'formato desconhecido';
    end if;
    begin
      perform solicitar_publicacao_lotes(e, n, selo_ok);
      raise exception 'aceitou preparo vazio';
    exception when raise_exception then
      if sqlerrm not like 'manifesto incompleto%' then raise; end if;
    end;
    insert into motor_lotes (execucao, numero, quantidade, assinatura, itens)
      values (e, 0, n, lab.assinar(itens_ok), itens_ok);
    begin
      perform solicitar_publicacao_lotes(e, n, null);
      raise exception 'aceitou manifesto nulo';
    exception when raise_exception then
      if sqlerrm not like 'manifesto incompleto%' then raise; end if;
    end;
    perform solicitar_publicacao_lotes(e, n, selo_ok);
    begin
      perform preparar_stage_motor();
      raise exception 'apagou preparo em uso';
    exception when raise_exception then
      if sqlerrm not like 'ja existe uma publicacao%' then raise; end if;
    end;
    if modo = 'corromper' then
      update motor_lotes set itens = jsonb_set(itens, '{0,2}', '[]'),
        assinatura = lab.assinar(jsonb_set(itens, '{0,2}', '[]'));
    end if;
    perform set_config('lab.falhar', case when modo = 'interromper' then 'sim' else 'nao' end, true);
    perform executar_publicacao_motor(e, n);
    if exists (select 1 from motor_lotes) then
      raise exception 'sobrou preparo';
    end if;
    if modo <> 'concluir' then
      if not exists (select 1 from motor_execucoes where execucao = e and status = 'failed'
        and erro like case when modo = 'interromper' then '%falha induzida%' else '%manifesto incompleto%' end)
        or antes is distinct from (select jsonb_agg(t order by produto_id, termo_id, origem) from produto_termos t)
      then raise exception 'falha sem proteção em %', modo; end if;
    elsif not exists (select 1 from motor_execucoes where execucao = e and status = 'success')
       or (select count(*) from produto_termos where origem = 'titulo' and termo_id = 'vestido') <> n
       or (select count(*) from produto_termos where origem = 'titulo') <> n
       or (select count(*) from produto_termos where origem in ('manual','visao')) <> 2 then
      raise exception 'publicação divergente após nova tentativa';
    end if;
  end loop;
end $$;
