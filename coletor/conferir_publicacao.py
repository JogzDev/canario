"""Diagnóstico somente de leitura após a execução de uma coleta."""
from datetime import date
import os
import sys
from time import sleep

import sonda_significado_publico as sonda
import supabase_rest
from verificar_capacidade_banco import ler_uso


def faixa(usados):
    if usados >= 480_000_000:
        return "bloqueio"
    if usados >= 450_000_000:
        return "perigo"
    if usados >= 425_000_000:
        return "incidente"
    if usados >= 375_000_000:
        return "arquivamento prioritário"
    if usados > 350_000_000:
        return "preventiva"
    return "normal"


def conferir(dia, registrar):
    date.fromisoformat(dia)
    aprovado = True
    for tentativa in range(3):
        try:
            obs = sonda.sondar_painel(*sonda.configuracao())["observacao"]
            resultado = sonda.avaliar_publicacao(obs, dia)
            registrar(f"Painel em {obs['painel_observado_em']}, eventos até {obs['eventos_ate']}.")
            aprovado = resultado["estado"] == "atualizado"
            break
        except sonda.FalhaDaSonda:
            if tentativa == 2:
                registrar("A API pública não confirmou as datas após três tentativas.")
                aprovado = False
            else:
                sleep(5)
    try:
        linhas = supabase_rest.rpc("cobertura_de_publicacao",
                                   {"p_segmento": "feminino_casual_br", "p_data": dia})
        cobertas = sum(linha["coberta"] is True for linha in linhas)
        registrar(f"Marcas cobertas no dia operacional — {cobertas}/{len(linhas)}.")
        aprovado &= bool(linhas) and cobertas == len(linhas)
    except supabase_rest.SupabaseErro:
        registrar("Sem confirmação da cobertura.")
        aprovado = False
    try:
        dados = supabase_rest.rpc("uso_do_banco")
        usados, _, _, estimado = ler_uso(dados)
        registrar(f"Banco — {usados/1e6:.2f} MB de 500 MB ({usados/5e6:.2f}%), {faixa(usados)}.")
        aprovado &= not estimado and usados <= 425_000_000
    except supabase_rest.SupabaseErro:
        registrar("Sem confirmação da cota.")
        aprovado = False
    return aprovado


if __name__ == "__main__":
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as arquivo:
        sys.exit(0 if conferir(os.environ["DIA"], lambda s: print("- " + s, file=arquivo)) else 1)
