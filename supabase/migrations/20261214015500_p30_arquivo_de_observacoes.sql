-- P30. Cópia privada das observações de mercado, sem dados das pessoas.
-- A partir do dia 18 há várias oportunidades antes da retenção de 21 dias.
-- Nenhuma parte deste fluxo escreve nas tabelas do app ou altera a poda.
create function public._arquivo_observacoes(p_dia date default null, p_restaurar text default null)
returns jsonb language plpgsql stable security invoker
set search_path = pg_catalog
set timezone = 'UTC'
set datestyle = 'ISO, YMD'
as $arquivo$
declare
  recipiente constant text := 'canario-observacoes';
  texto text;
  dias jsonb;
  quantidade bigint;
begin
  if (select array_agg(attname::text order by attname) from pg_attribute
      where attrelid='public.snapshots'::regclass and attnum>0 and not attisdropped)
      is distinct from array['capturado_em','composicao','data','grade_por_tamanho',
                             'id','ofertavel','preco_atual','preco_original','produto_id']
  then raise exception 'P30: rever o formato antes de exportar'; end if;
  if p_restaurar is not null then
    -- A cópia baixada volta aos tipos reais do Postgres, sem INSERT.
    select string_agg(row_to_json(r)::text || chr(10), '' order by r.id), count(*)
      into texto, quantidade
      from json_populate_recordset(null::public.snapshots, p_restaurar::json) r
      where r.data=p_dia;
    return jsonb_build_object('n', quantidade, 'sha256', encode(sha256(convert_to(texto,'UTF8')), 'hex'));
  end if;
  if p_dia is not null then
    if p_dia > current_date-18 then raise exception 'P30: dia ainda recente'; end if;
    select string_agg(row_to_json(s)::text || chr(10), '' order by s.id) into texto
      from public.snapshots s where s.data=p_dia;
    return jsonb_build_object('jsonl',texto);
  end if;
  with lotes as (
    select data as dia, count(*) as n, encode(sha256(convert_to(
      string_agg(row_to_json(s)::text || chr(10), '' order by id),'UTF8')),'hex') as sha256
    from public.snapshots s where data <= current_date-18 group by data
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'dia', l.dia, 'n', l.n, 'sha256', l.sha256, 'existe', exists(
      select from storage.objects o where o.bucket_id=recipiente
       and o.name='v1/'||l.dia::text||'-'||l.sha256||'.jsonl.gz'
    )) order by l.dia),'[]'::jsonb) into dias from lotes l;
  return jsonb_build_object('dias', dias,
    'publico', (select b.public from storage.buckets b where b.id=recipiente),
    'ocupado', (select coalesce(sum((metadata->>'size')::bigint),0) from storage.objects));
end;
$arquivo$;
revoke all on function public._arquivo_observacoes(date,text) from public, anon, authenticated;
grant execute on function public._arquivo_observacoes(date,text) to service_role;
notify pgrst, 'reload schema';
