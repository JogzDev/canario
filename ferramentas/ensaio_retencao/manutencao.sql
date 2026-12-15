-- Um disparo por transação. Em caso de conflito deixar a operação para a próxima tentativa.
-- Nunca executar CLUSTER sobre a visão snapshots. Repetir só depois de confirmar o primeiro fechamento.
begin;
set local lock_timeout='1s';
set local statement_timeout='40s';
do $$declare v text;
begin
 if current_database() not like 'labretapi%' or current_user<>'lab' or inet_server_addr() is not null then raise exception 'apenas laboratório';end if;
 if not pg_try_advisory_xact_lock(hashtextextended('canario:versao-coleta',0))
 or not pg_try_advisory_xact_lock(hashtextextended('canario:publicacao-do-motor',0))
 or exists(select from public.motor_execucoes where status in ('queued','running'))
 then raise notice 'aguardando coletor ou motor';return;end if;
 if exists(select from public.motor_lotes) then return;end if;
 perform public._conferir_historico();
 perform public._validar_aberta();
 v:=public._manter_historico();
 if v in ('ocupado','aguardando motor') then return; end if;
 perform public._fechar_eventos();
 perform public._limpar_textos();
 perform public._validar_aberta();
 perform public._conferir_historico();
end$$;
commit;
