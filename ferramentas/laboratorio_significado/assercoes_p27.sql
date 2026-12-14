-- O primeiro UPDATE simula o preenchimento do acervo. O segundo grupo
-- exercita gravações novas, conflitos, mudanças de regra e idempotência.
do $$
declare t text; coluna text; antes text; depois text; carga jsonb;
begin
  foreach t in array array['eventos','curva_tamanhos','indices_semanais','series_semanais'] loop
    coluna := case when t='eventos' then 'detalhe' else 'meta' end;
    execute format('select string_agg(row_to_json(x)::text, chr(10) order by id) from public.%I x',t) into antes;
    execute format('update public.%I set %I=%I where padrao_id is null',t||'_dados',coluna,coluna);
    execute format('select string_agg(row_to_json(x)::text, chr(10) order by id) from public.%I x',t) into depois;
    assert antes is not distinct from depois, 'conteúdo mudou em '||t;
  end loop;
  assert exists(select from public.eventos_dados where padrao_id=5 and detalhe='{"preco":124.90}'), 'regra repetida';
  assert exists(select from public.eventos_dados where padrao_id is null and detalhe->>'regra'='K4 revisada'), 'regra nova perdida';
  assert exists(select from public.eventos where detalhe is null), 'null virou objeto';
  assert exists(select from public.series_semanais_dados where padrao_id=9 and meta='{"exemplos":[1,3,2]}'), 'exemplos';
  assert not has_function_privilege('anon','public._gravar_series_semanais(jsonb)','execute')
     and not has_function_privilege('authenticated','public._gravar_series_semanais(jsonb)','execute'), 'RPC pública';

  -- @> também casa um array em outra ordem. Isso nunca autoriza a substituição.
  insert into public.indices_semanais_dados (termo_id,segmento,semana,meta)
    values ('outro','lab',current_date,public._padrao_mercado(6::smallint)
             || '{"pernas_que_confirmam":["editorial_br","busca"]}'::jsonb);
  assert exists(select from public.indices_semanais_dados where termo_id='outro' and padrao_id is null), 'ordem alterada';

  set local role service_role;
  perform public.computar_indice();
  assert exists(select from public.indices_semanais_dados where termo_id='p27' and padrao_id=7), 'índice não compactado';
  assert public.computar_indice()=0, 'reescrita sem mudança';
  carga := jsonb_build_array(jsonb_build_object('termo_id','p27','segmento','lab',
    'fonte','editorial_br','semana',current_date,'valor_bruto',4,'z',1,'n_amostra',10,'meta','{}'::jsonb));
  assert public._gravar_series_semanais(carga)=1 and public._gravar_series_semanais(carga)=0, 'lote repetido';
  perform public.computar_indice();
  assert exists(select from public.indices_semanais_dados where termo_id='p27' and padrao_id=6), 'troca de código';
  assert public.substituir_serie_editorial('editorial_br',carga)=1, 'substituição';
  reset role;
  insert into public.denominador_editorial values ('editorial_br',current_date,100);
  assert public.computar_serie_editorial()=1, 'normalização';
  assert public.computar_serie_editorial()=0, 'normalização repetida';
  assert exists(select from public.series_semanais_dados where termo_id='p27' and padrao_id=10), 'normalização sem código';
  perform public.computar_z();
  set local role anon;
  assert exists(select from public.eventos_da_semana where detalhe->>'regra' like 'K4:%'), 'projeção de eventos';
  assert exists(select from public.series_do_app where unidade like 'materias por mil%'), 'projeção editorial';
  assert exists(select from public.indices_do_app where pesos is not null), 'projeção de índices';
  reset role;
  assert public._gravar_series_semanais(carga)=1, 'mudança ignorada';
  assert exists(select from public.series_semanais where termo_id='p27' and fonte='editorial_br'
                and meta='{}'::jsonb), 'código antigo vazou';
end $$;
