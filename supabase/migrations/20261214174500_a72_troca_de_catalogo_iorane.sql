-- A72. Em 14/12 confirmamos a nova vitrine da Iorane. A data representa
-- a primeira observação da Shopify pelo Canário, não a data da migração da loja.
-- A61 aposenta os IDs VTEX sem saídas fictícias. A65 desconta da novidade
-- a primeira leitura efetiva, mesmo se a coleta ocorrer em outro dia.
do $$
declare
  alvo bigint;
  corte constant date := date '2026-12-14';
begin
  if not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor', 0))
     or exists (select 1 from public.motor_execucoes where status in ('queued', 'running')) then
    raise exception 'A72: aguarde a publicação do motor';
  end if;

  select m.id into strict alvo from public.marcas m
  where m.nome = 'Iorane' and m.dominio = 'www.iorane.com.br'
    and m.segmento = 'catalogo_candidato_br' and m.ativa is true
    and m.plataforma in ('vtex', 'shopify') and m.status_teste = m.plataforma
  for update nowait;

  if exists (select 1 from public.trocas_de_catalogo t
             where t.marca_id = alvo and t.em = corte
               and t.de = 'vtex' and t.para = 'shopify') then
    return;
  end if;

  if exists (select 1 from public.trocas_de_catalogo t where t.marca_id = alvo)
     or exists (select 1 from public.produtos p
                left join public.estado_dos_produtos e on e.produto_id = p.id
                where p.marca_id = alvo and (p.primeiro_avistamento >= corte
                      or e.ultimo_avistamento_em >= corte)) then
    raise exception 'A72: revisar histórico da Iorane antes de registrar a troca';
  end if;

  insert into public.trocas_de_catalogo (marca_id, em, de, para, motivo)
  values (alvo, corte, 'vtex', 'shopify',
          'VTEX 404 em 14/12. Shopify e sitemap com os mesmos 505 produtos, sem colisões com os 1159 identificadores VTEX.');
end $$;
