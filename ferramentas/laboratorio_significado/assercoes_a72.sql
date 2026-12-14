do $$
begin
  assert (select count(*) = 1 from public.trocas_de_catalogo
          where marca_id = 72001 and de = 'vtex' and para = 'shopify' and em = date '2026-12-14'),
         'A72 deve registrar uma única troca da VTEX para a Shopify no corte conferido';
  assert exists (select 1 from public.produtos_de_catalogo_aposentado
                 where marca_id = 72001 and produto_id = 720010 and aposentado_em = date '2026-12-14'),
         'A72 deve separar o catálogo antigo sem apagar as observações';
  assert exists (select 1 from public.marcas where id = 72001 and segmento = 'catalogo_candidato_br'),
         'A72 não promove a marca';
end $$;
