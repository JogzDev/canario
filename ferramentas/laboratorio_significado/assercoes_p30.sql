do $$
declare lote jsonb; dia date := current_date-19; texto text; prova jsonb;
begin
  assert not has_function_privilege('anon','public._arquivo_observacoes(date,text)','execute')
     and not has_function_privilege('authenticated','public._arquivo_observacoes(date,text)','execute'),
         'arquivo acessível pelo app';
  set local role service_role;
  select d into lote from jsonb_array_elements(public._arquivo_observacoes()->'dias') d
   where d->>'dia'=dia::text;
  assert lote is not null and not (lote->>'existe')::boolean, 'dia ausente no inventário';
  assert not exists(select from jsonb_array_elements(public._arquivo_observacoes()->'dias') d
     where (d->>'dia')::date>current_date-18), 'arquivou antes da janela';
  texto := public._arquivo_observacoes(dia)->>'jsonl';
  assert texto like '%124.90%', 'precisão do preço perdida';
  prova := public._arquivo_observacoes(dia,
    '['||replace(rtrim(texto,chr(10)),chr(10),',')||']');
  assert prova = (lote - 'dia' - 'existe'), 'restauração não confere';
  reset role;
  insert into storage.objects values ('canario-observacoes',
    'v1/'||dia::text||'-'||(lote->>'sha256')||'.jsonl.gz','{"size":128}');
  assert exists(select from jsonb_array_elements(public._arquivo_observacoes()->'dias') d
     where d->>'dia'=dia::text and (d->>'existe')::boolean), 'não reconheceu cópia';
  assert public._arquivo_observacoes()->>'ocupado'='128', 'tamanho ignorado';
end $$;
