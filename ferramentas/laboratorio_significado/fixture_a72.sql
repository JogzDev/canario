alter table public.marcas add column dominio text;
insert into public.marcas (id,nome,dominio,segmento,plataforma,status_teste,ativa)
values (72001,'Iorane','www.iorane.com.br','catalogo_candidato_br','vtex','vtex',true);
insert into public.produtos (id,marca_id,segmento,titulo,primeiro_avistamento)
values (720010,72001,'catalogo_candidato_br','Vestido antigo',date '2026-09-01');
insert into public.estado_dos_produtos (produto_id,ultimo_avistamento_em,ofertavel,ultimo_snapshot_em)
values (720010,date '2026-10-13',true,date '2026-10-13');
