-- A70. Na retomada depois de mais de 21 dias, os registros vencidos
-- poderiam simular queda de preço ou saída de linha na primeira coleta.
-- Calcular só com a nova janela e deixar a semana publicada intacta se
-- faltarem fontes. A poda e a publicação fazem parte da mesma transação.
-- Em dias normais continua valendo a ordem da A60.
create or replace function public.computar_motor()
returns jsonb
language plpgsql
set search_path to 'public', 'pg_temp'
as $function$
declare
  retomada boolean;
  vencidos integer := 0;
  r_eventos integer;
  r_varejo integer;
  r_editorial integer;
  r_z integer;
  r_indice integer;
  r_curva integer;
  r_raridade integer;
  r_observacoes integer;
  r_sortimento integer;
  r_snapshots_removidos integer;
begin
  perform pg_advisory_xact_lock(
    hashtextextended('canario:publicacao-do-motor', 0));

  select exists (
    select 1 from public.observacoes_publicadas_do_painel
    where segmento = 'feminino_casual_br' and observado_em < current_date - 21
  ) into retomada;
  if retomada then
    if not exists (
      select 1 from public.snapshots s join public.produtos p on p.id = s.produto_id
      where s.data between current_date - 21 and current_date
        and p.segmento = 'feminino_casual_br'
    ) then raise exception 'A70: faltam observacoes recentes do painel'; end if;
    -- Reconstruir primeiro os dias que ainda não tenham sido consolidados.
    perform public.computar_sortimento_diario();
    vencidos := public.podar_snapshots(21);
  end if;

  r_eventos := public.computar_eventos();
  r_varejo := public.computar_serie_varejo();
  r_editorial := public.computar_serie_editorial();
  r_z := public.computar_z();
  r_indice := public.computar_indice();
  r_curva := public.computar_curva_tamanhos();
  r_raridade := public.computar_raridade();

  -- O maximo do estado e apenas CANDIDATO. Ele so vira observacao publicada
  -- quando `cobertura_de_publicacao` cobre todas as marcas ativas/testadas do
  -- segmento naquela data. Isso vale tambem para motor manual e coleta
  -- dirigida a uma unica marca, que nao passam pelo portao Python.
  with candidatos as (
    select p.segmento, max(ep.ultimo_avistamento_em) as observado_em
    from public.estado_dos_produtos ep
    join public.produtos p on p.id = ep.produto_id
    where p.segmento in ('feminino_casual_br', 'catalogo_candidato_br')
      and ep.ofertavel is true
      and ep.ultimo_avistamento_em <= current_date
    group by p.segmento
  ), contagens as (
    select c.segmento, c.observado_em,
           count(*)::integer as produtos_observados,
           count(distinct p.marca_id)::integer as marcas_observadas
    from candidatos c
    join public.produtos p on p.segmento = c.segmento
    join public.estado_dos_produtos ep
      on ep.produto_id = p.id
     and ep.ultimo_avistamento_em = c.observado_em
     and ep.ofertavel is true
    group by c.segmento, c.observado_em
  ), cobertura as (
    select c.segmento, c.observado_em,
           count(cp.marca_id)::integer as marcas_esperadas,
           count(cp.marca_id) filter (where cp.coberta)::integer
             as marcas_cobertas
    from candidatos c
    cross join lateral public.cobertura_de_publicacao(
      c.segmento, c.observado_em) cp
    group by c.segmento, c.observado_em
  ), publicaveis as (
    select c.*
    from contagens c
    join cobertura co
      on co.segmento = c.segmento and co.observado_em = c.observado_em
    left join public.observacoes_publicadas_do_painel anterior
      on anterior.segmento = c.segmento
    where co.marcas_esperadas > 0
      and co.marcas_cobertas = co.marcas_esperadas
      and (anterior.segmento is null
           or c.observado_em > anterior.observado_em)
  )
  insert into public.observacoes_publicadas_do_painel
    (segmento, observado_em, produtos_observados, marcas_observadas,
     publicado_em)
  select segmento, observado_em, produtos_observados, marcas_observadas, now()
  from publicaveis
  on conflict (segmento) do update
    set observado_em = excluded.observado_em,
        produtos_observados = excluded.produtos_observados,
        marcas_observadas = excluded.marcas_observadas,
        publicado_em = excluded.publicado_em
    where excluded.observado_em
          > public.observacoes_publicadas_do_painel.observado_em;
  get diagnostics r_observacoes = row_count;

  if retomada and not exists (
    select 1 from public.observacoes_publicadas_do_painel
    where segmento = 'feminino_casual_br'
      and observado_em between current_date - 21 and current_date
  ) then
    raise exception 'A70: retomada sem cobertura, mantendo a publicacao anterior';
  end if;

  -- Ultima chance de ler o cru do dia. A chamada sem argumento inclui agora
  -- os dias dos marcadores publicados, alem dos dias com snapshot proprio.
  -- Depois da poda, um dia fora da janela nao existe mais em lugar nenhum.
  r_sortimento := public.computar_sortimento_diario();

  -- Todos os consumidores do cru ja terminaram; mantemos o piso seguro da A30.
  r_snapshots_removidos := public.podar_snapshots(21);

  return jsonb_build_object(
    'computar_eventos', r_eventos,
    'computar_serie_varejo', r_varejo,
    'computar_serie_editorial', r_editorial,
    'computar_z', r_z,
    'computar_indice', r_indice,
    'computar_curva_tamanhos', r_curva,
    'computar_raridade', r_raridade,
    'observacoes_publicadas', r_observacoes,
    'computar_sortimento_diario', r_sortimento,
    'snapshots_removidos', r_snapshots_removidos + vencidos
  );
end;
$function$;

comment on function public.computar_motor() is
  'A70: apos pausa longa, isola as janelas sem comparar precos ou inferir saidas durante a interrupcao. A retomada exige a cobertura da A60.';

revoke execute on function public.computar_motor()
  from public, anon, authenticated;
grant execute on function public.computar_motor() to service_role;
