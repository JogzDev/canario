-- Vinte dias anteriores aos dois dias utilizados na conversão.
create temp table origem_ret (like public.snapshots);
insert into origem_ret
 select 1000000+dia*150000+p.id,p.id,date '2026-12-14'-dia,200::numeric(10,2),160::numeric(10,2),
 public._fibra(p.id),p.ultima_grade,
 (date '2026-12-14'-dia)::timestamptz+p.id*interval '1 millisecond',true
 from generate_series(2,21) dia join produtos p on p.id<=62321 and (p.id+dia)%5=0;
