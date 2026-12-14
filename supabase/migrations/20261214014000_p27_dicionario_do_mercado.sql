-- P27. Cada número representa um documento imutável. Atribuir novos códigos
-- quando a metodologia evoluir. Dados desconhecidos permanecem integrais.
create function public._padrao_mercado(codigo smallint)
returns jsonb language sql immutable strict parallel safe
set search_path = pg_catalog
as $padrao$
  select case codigo
    when 1 then '{"contexto":"share_indisponivel e a foto de hoje; a §23 proibe le-la como sinal","posicao":"faixa pela posicao relativa DENTRO da grade do proprio produto; nada e convertido entre marcas","principal":"taxa_quebra: dos tamanhos disponiveis no inicio da janela, quantos ficaram indisponiveis","ressalva_profundidade":"nao observamos quantidade em estoque; marca costuma comprar menos nas pontas da grade, e isso sozinho ja acelera a quebra em PP e GG"}'::jsonb
    when 2 then '{"base":"A62: visto nos 7 dias ate o ultimo dia observado do segmento, fora do catalogo aposentado, a venda hoje ou em algum dia da janela","contexto":"share_indisponivel e a foto de hoje; a §23 proibe le-la como sinal","janela":"A68: estado no primeiro e no ultimo dia de coleta saudavel de cada marca, pela ultima foto ate cada dia; marca com um dia so nao entra em risco","posicao":"faixa pela posicao relativa DENTRO da grade do proprio produto; nada e convertido entre marcas","principal":"taxa_quebra: dos tamanhos disponiveis no primeiro dia observado da marca na janela, quantos estavam indisponiveis no ultimo","ressalva_profundidade":"nao observamos quantidade em estoque; marca costuma comprar menos nas pontas da grade, e isso sozinho ja acelera a quebra em PP e GG"}'::jsonb
    when 3 then '{"regra":"§23: indisponivel -> disponivel persistente por 2+ snapshots (debounce)"}'::jsonb
    when 4 then '{"regra":"K1: 14 dias ausente COM a marca coletando; sem essa condicao uma queda de site viraria saida de linha em massa"}'::jsonb
    when 5 then '{"regra":"K4: queda >= 5%; abaixo disso e arredondamento, nao decisao"}'::jsonb
    when 6 then '{"estado_indisponivel_por":null,"obs_varejo":"varejo nao entra no indice (B1); entra como camada descritiva","pernas_que_confirmam":["busca","editorial_br"],"pesos":"iguais entre as pernas que confirmam (§22), fixados antes de olhar resultado","por_que":"o app posiciona peca no mercado brasileiro; quem confirma direcao daqui e sinal daqui"}'::jsonb
    when 7 then '{"estado_indisponivel_por":"apenas 1 perna que confirma; §22 exige 2","obs_varejo":"varejo nao entra no indice (B1); entra como camada descritiva","pernas_que_confirmam":["busca","editorial_br"],"pesos":"iguais entre as pernas que confirmam (§22), fixados antes de olhar resultado","por_que":"o app posiciona peca no mercado brasileiro; quem confirma direcao daqui e sinal daqui"}'::jsonb
    when 9 then '{"alinhamento":"domingo do Trends -> segunda ISO seguinte (6 de 7 dias em comum)"}'::jsonb
    when 10 then '{"obs_normalizacao":"share of voice: numerador e denominador na MESMA janela de 4 semanas. Antes o divisor era 4 (semanas), o que fazia o numero crescer quando o painel de veiculos crescia.","unidade":"materias por mil da perna, em janela de 4 semanas"}'::jsonb
    when 11 then '{"classificacao":"titulo persistido; regra uniforme no historico e futuro","recorte_genero":"masculino acima de 50% excluido","unidade":"materias por mil da perna, em janela de 4 semanas"}'::jsonb
    when 12 then '{"classificacao":"titulo persistido; regra uniforme no historico e futuro","obs_normalizacao":"share of voice: numerador e denominador na MESMA janela de 4 semanas. Antes o divisor era 4 (semanas), o que fazia o numero crescer quando o painel de veiculos crescia.","recorte_genero":"masculino acima de 50% excluido","unidade":"materias por mil da perna, em janela de 4 semanas"}'::jsonb
  end
$padrao$;
revoke all on function public._padrao_mercado(smallint) from public, anon, authenticated;
-- acesso-publico: constantes metodológicas dos relatórios, sem dados de pessoas nem leitura de tabelas.
grant execute on function public._padrao_mercado(smallint) to anon, authenticated;
grant execute on function public._padrao_mercado(smallint) to service_role;

create function public._separar_padrao()
returns trigger language plpgsql
set search_path = pg_catalog
as $separar$
declare
  original jsonb;
  parte jsonb;
  fixo jsonb;
  codigo smallint;
begin
  -- O EXCLUDED de ON CONFLICT já passou por BEFORE INSERT.
  if new.padrao_id is not null then return new; end if;
  if tg_argv[0]='detalhe' then original := new.detalhe;
  else original := new.meta; end if;
  if jsonb_typeof(original) is distinct from 'object' then return new; end if;
  foreach codigo in array tg_argv[1]::smallint[] loop
    fixo := public._padrao_mercado(codigo);
    if original @> fixo then
      parte := original - array(select jsonb_object_keys(fixo));
      -- @> aceita subconjuntos de arrays e ignora a ordem.
      if (fixo || parte) = original then
        new.padrao_id := codigo;
        if tg_argv[0]='detalhe' then new.detalhe := parte;
        else new.meta := parte; end if;
        return new;
      end if;
    end if;
  end loop;
  return new;
end;
$separar$;
revoke all on function public._separar_padrao() from public, anon, authenticated;
grant execute on function public._separar_padrao() to service_role;
