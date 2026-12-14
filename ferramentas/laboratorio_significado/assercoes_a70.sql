-- Duas peças observadas antes da interrupção. Uma reaparece mais barata,
-- outra não reaparece. A terceira tem queda real entre duas coletas novas.
do $$
declare r jsonb;
begin
 begin
  delete from public.snapshots;
  delete from public.eventos;
  delete from public.saude;
  update public.termos set papel='atributo' where id in ('vestido','preto');
  update public.marcas set ativa = (id in (1,2));
  update public.observacoes_publicadas_do_painel set observado_em=current_date-60
    where segmento='feminino_casual_br';
  update public.estado_dos_produtos set ultimo_avistamento_em=current_date-60,
    ultimo_snapshot_em=current_date-60;
  update public.estado_dos_produtos set ultimo_avistamento_em=current_date,
    ultimo_snapshot_em=current_date, ofertavel=true where produto_id in (1,3,1001);
  insert into public.snapshots(produto_id,data,ofertavel,preco_atual) values
   (1,current_date-60,true,200),(2,current_date-60,true,100),
   (1,current_date,true,100),(3,current_date-1,true,200),
   (3,current_date,true,150),(1001,current_date,true,50);
  insert into public.saude(data,fonte,marca_id,visitados) values
   (current_date,'varejo',1,500);
  begin
    perform pg_temp.motor();
    assert false, 'retomada parcial consumiu a semana anterior';
  exception when raise_exception then
    if sqlerrm not like 'A70: retomada sem cobertura%' then raise; end if;
  end;
  assert (select count(*) from public.snapshots)=6, 'a falha perdeu observacoes';
  insert into public.saude(data,fonte,marca_id,visitados) values
    (current_date,'varejo',2,10);
  r := pg_temp.motor();
  assert (r->>'snapshots_removidos')::int=2, 'contagem da retomada';
  assert not exists(select 1 from public.eventos where produto_id in (1,2)),
    'pausa virou queda de preco ou saida de linha';
  assert exists(select 1 from public.eventos where produto_id=3 and tipo='remarcacao'),
    'perdeu a queda observada depois da volta';
  assert exists(select 1 from public.sortimento_diario where data=current_date-60),
    'perdeu denominador anterior';
  assert exists(select 1 from public.observacoes_publicadas_do_painel
    where segmento='feminino_casual_br' and observado_em=current_date),
    'painel completo nao avancou';
  raise exception using errcode='LAB01';
 exception when sqlstate 'LAB01' then null;
 end;
 raise notice 'ok A70 retomada completa sem movimentos ficticios, parcial preserva publicacao';
end $$;
