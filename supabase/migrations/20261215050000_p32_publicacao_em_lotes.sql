-- P32. O preparo é descartável. Os vínculos e o histórico continuam no formato atual.
-- Aplicar em uma única transação, com a fila e ambas as tabelas de preparo vazias.
do $$
begin
  if not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor', 0)) then
    raise exception 'publicação em andamento';
  end if;
  if exists (select 1 from public.motor_execucoes where status in ('queued', 'running'))
     or exists (select 1 from public.motor_termos_stage)
     or exists (select 1 from public.motor_produtos_stage) then
    raise exception 'motor ocupado durante a implantação';
  end if;
end $$;

-- A chave composta permite repetir uma requisição sem duplicar o lote.
-- Cada item contém [produto, segmento ou null, termos]. A soma de verificação
-- usa o texto canônico do JSONB em UTF-8, inclusive os espaços entre elementos.
create unlogged table public.motor_lotes (
  execucao uuid not null,
  numero integer not null check (numero >= 0),
  quantidade integer not null check (quantidade between 1 and 500),
  assinatura text not null,
  itens jsonb not null,
  criado_em timestamptz not null default now(),
  primary key (execucao, numero),
  check (jsonb_typeof(itens) = 'array' and jsonb_array_length(itens) = quantidade),
  check (assinatura = encode(sha256(convert_to(itens::text, 'UTF8')), 'hex'))
);
alter table public.motor_execucoes add column selo text;
alter table public.motor_lotes enable row level security;
revoke all on public.motor_lotes from public, anon, authenticated, service_role;
grant select, insert, update on public.motor_lotes to service_role;

-- Conferir o conjunto ordenado tanto na fila como no momento da aplicação.
-- O TRUNCATE final só é válido se não houver outro preparo na tabela.
create function public.validar_lotes(e uuid, n integer, s text) returns integer
language plpgsql set search_path = public, pg_temp as $$
declare
  total integer;
  blocos integer;
  esperado text;
  fim integer;
begin
  if e is null or n is null or n < 1 or exists (
    select 1 from public.motor_lotes where execucao <> e
  ) then
    raise exception 'execução inválida ou misturada';
  end if;

  select sum(quantidade), count(*), max(numero),
         encode(sha256(convert_to(string_agg(assinatura, '' order by numero), 'UTF8')), 'hex')
    into total, blocos, fim, esperado
  from public.motor_lotes where execucao = e;

  if total is distinct from n or blocos <> (n + 499) / 500 or fim <> blocos - 1
     or s is null or s <> esperado then
    raise exception 'manifesto incompleto ou divergente';
  end if;
  return total;
end $$;
revoke all on function public.validar_lotes(uuid, integer, text) from public, anon, authenticated, service_role;

create function public.aplicar_lotes(e uuid, n integer) returns jsonb
language plpgsql set search_path = public, pg_temp as $$
declare
  total integer;
  distintos integer;
  ligacoes integer;
  inconsistentes integer;
  atualizados integer;
  gravados integer;
  apagados integer;
  invalidos integer;
begin
  perform pg_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor', 0));
  lock table public.motor_lotes in share row exclusive mode;
  perform public.validar_lotes(e, n, (select selo from public.motor_execucoes where execucao = e));
  if n <> (select count(*) from public.produtos) then
    raise exception 'universo divergente';
  end if;

  -- A contagem, a unicidade e a existência garantem cobertura total.
  -- Um produto fora da população tem segmento nulo e nenhum termo.
  with entradas as materialized (
    select (x->>0)::bigint produto_id, x->>1 segmento,
           jsonb_typeof(x) = 'array' and jsonb_array_length(x) = 3
           and jsonb_typeof(x->0) = 'number' and jsonb_typeof(x->1) in ('null', 'string')
           and jsonb_typeof(x->2) = 'array' ok
    from public.motor_lotes l cross join lateral jsonb_array_elements(l.itens) a(x)
    where l.execucao = e
  )
  select count(*), count(distinct s.produto_id),
         count(*) filter (where s.ok is not true or p.id is null
           or (s.segmento is not null and s.segmento is distinct from m.segmento))
    into total, distintos, inconsistentes
  from entradas s
  left join public.produtos p on p.id = s.produto_id
  left join public.marcas m on p.marca_id = m.id;
  if total <> n or distintos <> n or inconsistentes <> 0 then
    raise exception 'produtos ou segmentos inconsistentes';
  end if;

  -- Só a diferença da origem título. Vínculos manuais e de visão são independentes.
  with pares as materialized (
    select (x->>0)::bigint produto_id, y #>> '{}' termo_id, jsonb_typeof(y) = 'string' ok
    from public.motor_lotes l
    cross join lateral jsonb_array_elements(l.itens) a(x)
    cross join lateral jsonb_array_elements(x->2) b(y)
    where l.execucao = e
  ), validacao as (
    select count(*) n, count(*) filter (where not s.ok or t.id is null) falhas
    from pares s left join public.termos t on t.id = s.termo_id
  ), removidos as (
    delete from public.produto_termos p
    where p.origem = 'titulo' and not exists (
      select 1 from pares s where s.produto_id = p.produto_id and s.termo_id = p.termo_id
    ) returning 1
  ), inseridos as (
    insert into public.produto_termos (produto_id, termo_id, origem)
    select s.produto_id, s.termo_id, 'titulo' from pares s
    where not exists (
      select 1 from public.produto_termos p where p.produto_id = s.produto_id
        and p.termo_id = s.termo_id and p.origem = 'titulo'
    ) returning 1
  )
  select v.n, v.falhas, (select count(*) from removidos), (select count(*) from inseridos)
    into ligacoes, invalidos, apagados, gravados from validacao v;
  if invalidos <> 0 or (select count(*) from public.produto_termos where origem = 'titulo') <> ligacoes then
    raise exception 'vínculos repetidos ou inválidos';
  end if;

  with propostas as materialized (
    select (x->>0)::bigint produto_id, x->>1 segmento
    from public.motor_lotes l cross join lateral jsonb_array_elements(l.itens) a(x)
    where l.execucao = e
  )
  update public.produtos p set segmento = s.segmento from propostas s
  where p.id = s.produto_id and p.segmento is distinct from s.segmento;
  get diagnostics atualizados = row_count;

  truncate public.motor_lotes;
  return jsonb_build_object(
    'produtos', total, 'produtos_alterados', atualizados, 'ligacoes', ligacoes,
    'ligacoes_inseridas', gravados, 'ligacoes_removidas', apagados
  );
end $$;
revoke all on function public.aplicar_lotes(uuid, integer) from public, anon, authenticated, service_role;

-- Quem ainda prepara linha por linha pode usar o contrato anterior.
create or replace function public.preparar_stage_motor()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_expiradas integer;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor', 0)) then
    raise exception 'publicação em andamento';
  end if;
  -- O comando do cron recebe teto de 15 min e inicia no maximo em um minuto.
  -- Vinte minutos deixam margem e ainda recuperam um dispatcher/runner morto
  -- antes da proxima coleta diaria.
  update public.motor_execucoes
  set status = 'failed',
      erro = coalesce(erro, 'publicacao expirada antes do proximo preparo'),
      concluido_em = coalesce(concluido_em, now())
  where status in ('queued', 'running')
    and coalesce(iniciado_em, solicitado_em) < now() - interval '20 minutes';
  get diagnostics v_expiradas = row_count;

  -- Nunca descarta a preparacao que o dispatcher ainda pode publicar. A
  -- concorrencia `canario-dados` do Actions cobre a preparacao inteira; esta
  -- guarda adicional protege tambem uma chamada manual do service_role.
  if exists (
    select 1 from public.motor_execucoes
    where status in ('queued', 'running')
  ) then
    raise exception 'ja existe uma publicacao do motor em andamento';
  end if;

  truncate table public.motor_termos_stage, public.motor_produtos_stage, public.motor_lotes;

  return jsonb_build_object(
    'stage', 'limpo',
    'formato', 'lotes-v1',
    'execucoes_expiradas', v_expiradas);
end;
$function$;
revoke execute on function public.preparar_stage_motor() from public, anon, authenticated;
grant execute on function public.preparar_stage_motor() to service_role;

create or replace function public.solicitar_publicacao_lotes(p_execucao uuid, p_total integer, p_selo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_stage integer;
  v_vivos integer;
  v_job_id bigint;
begin
  if p_execucao is null or p_total is null or p_total < 1 then
    raise exception 'execucao e total positivo sao obrigatorios';
  end if;

  if not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor', 0)) then
    raise exception 'publicação em andamento';
  end if;
  lock table public.motor_lotes in share row exclusive mode;
  v_stage := public.validar_lotes(p_execucao, p_total, p_selo);
  select count(*) into v_vivos from public.produtos;
  if v_stage <> p_total or v_vivos <> p_total then
    raise exception 'stage incompleto para %: declarados %, preparados %, vivos %',
      p_execucao, p_total, v_stage, v_vivos;
  end if;

  update public.motor_execucoes
  set status = 'failed', erro = 'fila expirada antes da conclusao',
      concluido_em = now()
  where status in ('queued', 'running')
    and solicitado_em < now() - interval '30 minutes';

  if exists (select 1 from public.motor_execucoes
             where status in ('queued', 'running')) then
    raise exception 'ja existe uma publicacao do motor em andamento';
  end if;

  select jobid into v_job_id from cron.job
  where jobname = 'canario-motor-dispatcher';
  if v_job_id is null then
    raise exception 'dispatcher do motor nao esta instalado';
  end if;

  insert into public.motor_execucoes
    (execucao, total_produtos, status, cron_job_id, selo)
  values (p_execucao, p_total, 'queued', v_job_id, p_selo);

  delete from public.motor_execucoes
  where concluido_em < now() - interval '14 days';

  return jsonb_build_object(
    'execucao', p_execucao, 'status', 'queued', 'cron_job_id', v_job_id);
end;
$function$;
revoke execute on function public.solicitar_publicacao_lotes(uuid, integer, text) from public, anon, authenticated;
grant execute on function public.solicitar_publicacao_lotes(uuid, integer, text) to service_role;

create or replace function public.publicar_motor(p_execucao uuid, p_total integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  atributos jsonb;
  calculos jsonb;
begin
  -- Funções chamadas dentro desta RPC compartilham a mesma transação. Se o
  -- último cálculo falhar, a troca de atributos também é revertida e o
  -- despachante descarta o preparo que falhou.
  if exists (select 1 from public.motor_execucoes
             where execucao = p_execucao and selo is not null) then
    atributos := public.aplicar_lotes(p_execucao, p_total);
  else
    atributos := public.publicar_atributos(p_execucao, p_total);
  end if;
  calculos := public.computar_motor();
  return jsonb_build_object('atributos', atributos, 'calculos', calculos);
end;
$function$;
revoke execute on function public.publicar_motor(uuid, integer) from public, anon, authenticated;
grant execute on function public.publicar_motor(uuid, integer) to service_role;

create or replace function public.executar_publicacao_motor(p_execucao uuid, p_total integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 set statement_timeout to '900s'
AS $function$
declare
  v_status text;
  v_resultado jsonb;
begin
  select status into v_status
  from public.motor_execucoes
  where execucao = p_execucao
  for update;

  if not found or v_status <> 'queued' then return; end if;

  update public.motor_execucoes
  set status = 'running', iniciado_em = now(), erro = null
  where execucao = p_execucao;

  begin
    v_resultado := public.publicar_motor(p_execucao, p_total);
  exception when others then
    -- O stage reproduz o matcher, nao e diagnostico insubstituivel. Remover o
    -- lote falho impede que cada red consuma mais disco e derrube o seguinte.
    delete from public.motor_lotes where execucao = p_execucao;
    delete from public.motor_termos_stage where execucao = p_execucao;
    delete from public.motor_produtos_stage where execucao = p_execucao;
    update public.motor_execucoes
    set status = 'failed', erro = sqlstate || ': ' || sqlerrm,
        concluido_em = now()
    where execucao = p_execucao;
    return;
  end;

  update public.motor_execucoes
  set status = 'success', resultado = v_resultado, concluido_em = now()
  where execucao = p_execucao;
end;
$function$;
revoke execute on function public.executar_publicacao_motor(uuid, integer) from public, anon, authenticated, service_role;

-- A curva mantém a vitrine e os limites de cada marca. A base e as janelas
-- intermediárias duram uma consulta, sem abrir três tabelas temporárias.
create or replace function public.computar_curva_tamanhos(janela_dias integer DEFAULT 14)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  linhas integer;
  removidas integer;
  semana_alvo date;
begin
  select (max(data) - ((extract(isodow from max(data))::int) - 1)) into semana_alvo
  from snapshots;
  if semana_alvo is null then return 0; end if;

  -- O "agora" de cada segmento e o ultimo dia em que ele foi observado. Uma
  -- data unica deixaria o segmento de cadencia mais rapida reprovar o outro.
  -- Segmento sem observacao na janela da curva nao entra na semana: a foto
  -- dele e de outra semana, e fica na semana em que foi tirada.
  create temp table _curva_ancora on commit drop as
  select p.segmento, max(ep.ultimo_avistamento_em) as observado_em
  from produtos p
  join estado_dos_produtos ep on ep.produto_id = p.id
  where p.segmento is not null
  group by p.segmento
  having max(ep.ultimo_avistamento_em) > (semana_alvo + 6) - janela_dias;

  create temp table _curva_marca_janela on commit drop as
  with diarias as (
    select s.marca_id, s.data,
           coalesce(s.visitados, 0) as visitados,
           coalesce(s.alertas, '{}'::jsonb) as alertas
    from saude s
    where s.fonte = 'varejo'
      and s.marca_id is not null
      and s.data > (semana_alvo + 6) - janela_dias
      and s.data <= semana_alvo + 6
  ), observadas as (
    select l.marca_id, l.data
    from diarias l
    left join lateral (
      select avg(h.visitados::numeric) as media_positiva_7d
      from saude h
      where h.fonte = 'varejo'
        and h.marca_id = l.marca_id
        and h.data >= l.data - 7
        and h.data < l.data
        and coalesce(h.visitados, 0) > 0
    ) historico on true
    where l.visitados > 0
      and not (l.alertas ?| array['truncou', 'faixas_truncadas'])
      and (historico.media_positiva_7d is null
           or l.visitados::numeric >= historico.media_positiva_7d * 0.30)
  )
  select marca_id, min(data) as inicio, max(data) as fim
  from observadas
  group by marca_id
  having max(data) > min(data)
;
  create temp table _curva_nova on commit drop as
 with _curva_base as materialized (
  with ativos as (
    -- So o que esta na vitrine: visto na semana do proprio segmento, fora do
    -- catalogo aposentado, e a venda hoje ou em algum dia da janela. A peca
    -- que esgotou dentro da janela E a quebra; tira-la apagaria a manchete.
    select p.id as produto_id, p.segmento, p.ultima_grade
    from produtos p
    join estado_dos_produtos ep on ep.produto_id = p.id
    join _curva_ancora a on a.segmento = p.segmento
    where ep.ultimo_avistamento_em >= a.observado_em - 7
      and not exists (select 1 from public.produtos_de_catalogo_aposentado ca
                       where ca.produto_id = p.id)
      and (ep.ofertavel is true
           or exists (select 1 from snapshots s
                       where s.produto_id = p.id
                         and s.data > (semana_alvo + 6) - janela_dias
                         and s.ofertavel is true))
  ),
  bruto as (
    select a.produto_id, a.segmento,
           t.key as tam_bruto, (t.value = 'true'::jsonb) as disponivel
    from ativos a
    cross join lateral jsonb_each(coalesce(a.ultima_grade, '{}'::jsonb)) t
  ),
  normalizado as (
    select b.produto_id, b.segmento, b.disponivel, o.sistema, o.rotulo, o.ordem
    from bruto b
    cross join lateral public.ordem_do_tamanho(b.tam_bruto) o
    where o.sistema is not null and o.ordem is not null
  ),
  grade as (
    select produto_id, segmento, sistema, count(*) as degraus,
           bool_and(rotulo = any (array['PP','P','M','G','GG'])) as escada_padrao
    from normalizado group by produto_id, segmento, sistema
  ),
  posicionado as (
    select n.produto_id, n.segmento, n.disponivel, n.sistema, n.rotulo,
           g.escada_padrao,
           (rank() over (partition by n.produto_id, n.sistema order by n.ordem) - 1)::numeric
             / nullif(g.degraus - 1, 0) as posicao
    from normalizado n join grade g using (produto_id, segmento, sistema)
    where g.degraus >= 3
  )
  select produto_id, segmento, disponivel, sistema, rotulo, escada_padrao,
         case when posicao <= 1.0/3 then 'menores'
              when posicao >= 2.0/3 then 'maiores' else 'meio' end as faixa
  from posicionado
), _curva_janela as materialized (
  with medidas as (
    select distinct b.produto_id, mj.inicio, mj.fim
    from _curva_base b
    join produtos p on p.id = b.produto_id
    join estado_dos_produtos ep on ep.produto_id = b.produto_id
    join _curva_marca_janela mj on mj.marca_id = p.marca_id
    where ep.ultimo_avistamento_em >= mj.inicio
  ), no_inicio as (
    select distinct on (m.produto_id)
           m.produto_id, m.fim, s.grade_por_tamanho as grade
    from medidas m
    join snapshots s on s.produto_id = m.produto_id
    where s.data <= m.inicio
      and s.data > m.inicio - 7
    order by m.produto_id, s.data desc
  ), no_fim as (
    select distinct on (i.produto_id)
           i.produto_id, s.grade_por_tamanho as grade
    from no_inicio i
    join snapshots s on s.produto_id = i.produto_id
    where s.data <= i.fim
    order by i.produto_id, s.data desc
  )
  -- Tamanho que sumiu da grade no fim tem estado final desconhecido: fica
  -- fora da conta, em vez de virar quebra ou permanencia por palpite.
  select distinct i.produto_id, o.sistema, o.rotulo,
         (t.value = 'true'::jsonb) as no_inicio,
         (t.value = 'true'::jsonb and f.grade -> t.key <> 'true'::jsonb) as quebrou
  from no_inicio i
  join no_fim f using (produto_id)
  cross join lateral jsonb_each(coalesce(i.grade, '{}'::jsonb)) t
  cross join lateral public.ordem_do_tamanho(t.key) o
  where o.sistema is not null and o.ordem is not null
    and coalesce(f.grade, '{}'::jsonb) ? t.key
), _curva_janela_do_segmento as materialized (
  select b.segmento, min(mj.inicio) as inicio, max(mj.fim) as fim,
         count(distinct mj.marca_id) as marcas
  from (select distinct produto_id, segmento from _curva_base) b
  join produtos p on p.id = b.produto_id
  join _curva_marca_janela mj on mj.marca_id = p.marca_id
  group by b.segmento
),
  juntado as materialized (
    select b.*, coalesce(j.no_inicio, false) as em_risco,
           coalesce(j.quebrou, false) as quebrou
    from _curva_base b
    left join _curva_janela j using (produto_id, sistema, rotulo)
  ),
  por_termo as not materialized (
    select pt.termo_id, c.*
    from juntado c
    join produto_termos pt on pt.produto_id = c.produto_id
  ),
  agregado as (
    select termo_id, segmento, sistema, faixa, null::text as rotulo,
           count(distinct produto_id) as n_grades, count(*) as n_pares,
           count(*) filter (where not disponivel) as n_indisponivel,
           count(*) filter (where em_risco) as n_em_risco,
           count(*) filter (where quebrou) as n_quebrou, false as so_padrao
    from por_termo group by termo_id, segmento, sistema, faixa
    union all
    select termo_id, segmento, sistema, faixa, rotulo,
           count(distinct produto_id), count(*),
           count(*) filter (where not disponivel),
           count(*) filter (where em_risco), count(*) filter (where quebrou), true
    from por_termo where escada_padrao
    group by termo_id, segmento, sistema, faixa, rotulo
    union all
    select null::text, segmento, sistema, faixa, null::text,
           count(distinct produto_id), count(*),
           count(*) filter (where not disponivel),
           count(*) filter (where em_risco), count(*) filter (where quebrou), false
    from juntado group by segmento, sistema, faixa
    union all
    select null::text, segmento, sistema, faixa, rotulo,
           count(distinct produto_id), count(*),
           count(*) filter (where not disponivel),
           count(*) filter (where em_risco), count(*) filter (where quebrou), true
    from juntado where escada_padrao
    group by segmento, sistema, faixa, rotulo
  )
  select ag.*, resumo.inicio, resumo.fim, resumo.marcas from agregado ag
    left join _curva_janela_do_segmento resumo on resumo.segmento = ag.segmento
    where ag.n_pares >= 1;

  -- A semana alvo e refeita inteira: combinacao que so existia no estoque
  -- morto sai, em vez de ficar com o numero velho. Semana anterior nao e
  -- tocada -- foi publicada com a base de entao.
  delete from public.curva_tamanhos_dados c
  where c.semana = semana_alvo
    and not exists (
      select 1 from _curva_nova n
      where n.termo_id is not distinct from c.termo_id
        and n.segmento = c.segmento
        and n.sistema = c.sistema
        and n.faixa = c.faixa
        and n.rotulo is not distinct from c.rotulo);
  get diagnostics removidas = row_count;

  insert into public.curva_tamanhos_dados
    (termo_id, segmento, semana, sistema, faixa, rotulo,
     n_grades, n_pares, n_indisponivel, n_em_risco, n_quebrou,
     taxa_quebra, share_indisponivel, meta)
  select a.termo_id, a.segmento, semana_alvo, a.sistema, a.faixa, a.rotulo,
         a.n_grades, a.n_pares, a.n_indisponivel, a.n_em_risco, a.n_quebrou,
         round(100.0 * a.n_quebrou / nullif(a.n_em_risco, 0), 2),
         round(100.0 * a.n_indisponivel / nullif(a.n_pares, 0), 2),
         jsonb_build_object(
           'principal', 'taxa_quebra: dos tamanhos disponiveis no primeiro dia observado da marca na janela, quantos estavam indisponiveis no ultimo',
           'contexto', 'share_indisponivel e a foto de hoje; a §23 proibe le-la como sinal',
           'posicao', 'faixa pela posicao relativa DENTRO da grade do proprio produto; nada e convertido entre marcas',
           'escada_padrao', a.so_padrao, 'janela_dias', janela_dias,
           'ressalva_profundidade', 'nao observamos quantidade em estoque; marca costuma comprar menos nas pontas da grade, e isso sozinho ja acelera a quebra em PP e GG',
           'base', 'A62: visto nos 7 dias ate o ultimo dia observado do segmento, fora do catalogo aposentado, a venda hoje ou em algum dia da janela',
           'base_observada_em', an.observado_em,
           'janela', 'A68: estado no primeiro e no ultimo dia de coleta saudavel de cada marca, pela ultima foto ate cada dia; marca com um dia so nao entra em risco',
           'janela_observada', case when a.marcas is null then null
             else jsonb_build_object('inicio', a.inicio, 'fim', a.fim,
                                     'dias', a.fim - a.inicio,
                                     'marcas', a.marcas) end,
           'computado_em', now())
  from _curva_nova a
  join _curva_ancora an on an.segmento = a.segmento
  on conflict (termo_id, segmento, semana, sistema, faixa, rotulo) do update
    set n_grades = excluded.n_grades, n_pares = excluded.n_pares,
        n_indisponivel = excluded.n_indisponivel,
        n_em_risco = excluded.n_em_risco, n_quebrou = excluded.n_quebrou,
        taxa_quebra = excluded.taxa_quebra,
        share_indisponivel = excluded.share_indisponivel,
        padrao_id = excluded.padrao_id, meta = excluded.meta, computado_em = now();

  get diagnostics linhas = row_count;
  return linhas + removidas;
end;
$function$;
revoke all on function public.computar_curva_tamanhos(integer) from public, anon, authenticated;
grant execute on function public.computar_curva_tamanhos(integer) to service_role;

notify pgrst, 'reload schema';
