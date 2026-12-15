"""Planejamento, cobertura e comprovação da publicação das candidatas.

Somente leitura. A regra de cobertura continua na mesma função SQL do motor.
A fila de trabalho usa a saúde do dia para não consultar as lojas duas vezes.
"""
import csv
from datetime import date, datetime
import os
import sys
from zoneinfo import ZoneInfo

from materializar_anexos import PAINEL, registro_da_marca
import supabase_rest
from verificar_capacidade_banco import faixa, ler_uso

SEGMENTO = "catalogo_candidato_br"
PRINCIPAL = "feminino_casual_br"
PLATAFORMAS = ("vtex", "shopify")


def configuracao():
    with open(PAINEL, encoding="utf-8") as arquivo:
        marcas = [registro_da_marca(r) for r in csv.DictReader(arquivo)]
    esperadas = [r for r in marcas if r["segmento"] == SEGMENTO and r["ativa"]]
    mapa = {r["nome"]: r["plataforma"] for r in esperadas}
    if len(mapa) != 13 or len(mapa) != len(esperadas) or not set(mapa.values()) <= set(PLATAFORMAS):
        raise ValueError("São esperadas 13 candidatas distintas com plataformas conhecidas")
    return mapa


def cobertura(dia):
    date.fromisoformat(dia)
    linhas = supabase_rest.rpc("cobertura_de_publicacao", {"p_segmento": SEGMENTO, "p_data": dia})
    cobertura_por_nome = {r["marca"]: r for r in linhas}
    if (len(linhas) != len(cobertura_por_nome) or set(cobertura_por_nome) != set(configuracao())
            or len({r["marca_id"] for r in linhas}) != len(linhas)):
        raise ValueError("O banco e o anexo divergem sobre as marcas candidatas")
    # Um erro a meio da paginação ainda pode ter produzido visitas. Não
    # declarar essa marca íntegra só porque passou o mínimo de volume.
    ids = ",".join(str(int(r["marca_id"])) for r in linhas)
    saude = supabase_rest.selecionar(
        "saude", f"?select=marca_id,visitados,alertas&data=eq.{dia}&fonte=eq.varejo&marca_id=in.({ids})")
    por_id = {r["marca_id"]: r for r in saude}
    if len(por_id) != len(saude):
        raise ValueError("Saúde repetida para a mesma marca e data")
    for nome, r in cobertura_por_nome.items():
        h = por_id.get(r["marca_id"])
        if (h is None) != (r["motivo"] == "sem_observacao_no_dia"):
            raise ValueError("A saúde mudou durante a consulta. Conferir o dia de novo")
        if h is not None and r["motivo"] == "observada":
            alertas = h.get("alertas") or {}
            if not h.get("visitados") or any(alertas.get(k) for k in ("erro", "excecao", "disjuntor")):
                cobertura_por_nome[nome] = {**r, "coberta": False, "motivo": "leitura_parcial",
                                            "ultima_saudavel": None}
    return cobertura_por_nome


def pendentes(marcas, dia, individual=False):
    """Sob a trava canario-dados, só coleta nomes ainda sem tentativa no dia."""
    conferir_margem(print)
    estado = cobertura(dia)
    if individual and len(marcas) != 1:
        raise ValueError("Marca ausente ou ambígua na plataforma selecionada")
    if individual:
        return [m for m in marcas if estado[m["nome"]]["motivo"] != "observada"]
    return [m for m in marcas if estado[m["nome"]]["motivo"] == "sem_observacao_no_dia"]


def planejar(mapa, estado, plataforma="", marca=""):
    if plataforma == "todas" and not marca:
        plataforma = ""
    if plataforma and plataforma not in PLATAFORMAS:
        raise ValueError("Plataforma inválida")
    if marca:
        if mapa.get(marca) != plataforma:
            raise ValueError("Marca ausente ou de outra plataforma")
        # Só a operação manual nominal pode repetir uma tentativa sem sucesso.
        if estado[marca]["motivo"] == "observada":
            return set()
        return {plataforma}
    return {p for nome, p in mapa.items()
            if (not plataforma or p == plataforma)
            and estado[nome]["motivo"] == "sem_observacao_no_dia"}


def publicacao(segmento):
    linhas = supabase_rest.selecionar(
        "observacoes_publicadas_do_painel",
        "?select=observado_em,produtos_observados,marcas_observadas&segmento=eq." + segmento)
    if len(linhas) > 1:
        raise ValueError("Mais de uma publicação por segmento")
    return linhas[0] if linhas else {}


def resumir(estado, dia, marcador, escrever):
    observadas = [r for r in estado.values() if r["motivo"] == "observada"
                  and r["coberta"] is True and r["ultima_saudavel"] == dia]
    cobertas = sum(r["coberta"] is True for r in estado.values())
    escrever(f"Em {dia}, {len(observadas)}/{len(estado)} marcas observadas e "
             f"{cobertas}/{len(estado)} com cobertura confirmada.")
    for nome, r in sorted(estado.items()):
        if r not in observadas:
            escrever(f"{nome} — {r['motivo']}. Última base válida na janela de sete dias "
                     f"— {r.get('ultima_saudavel') or 'ausente'}.")
    data = marcador.get("observado_em")
    produtos = marcador.get("produtos_observados", 0)
    marcas = marcador.get("marcas_observadas", 0)
    escrever(f"Última data do catálogo — {data or 'ausente'}, com {produtos} produtos de {marcas} marcas.")
    publicada = data == dia and produtos > 0 and marcas > 0
    completa = bool(estado) and len(observadas) == len(estado) and marcas == len(estado)
    return publicada, completa


def conferir_margem(escrever):
    usados, _, _, estimado = ler_uso(supabase_rest.rpc("uso_do_banco"))
    escrever(f"Cota de {usados/1e6:.2f} MB de 500 MB — {faixa(usados)}.")
    if estimado or usados > 425_000_000:
        raise ValueError("Sem confirmação de margem até o limite operacional de 425 MB")


def executar(etapa, dia, escrever, saida):
    estado = cobertura(dia)
    marcador = publicacao(SEGMENTO)
    publicada, completa = resumir(estado, dia, marcador, escrever)
    if marcador.get("observado_em") and marcador["observado_em"] > dia:
        raise ValueError("O marcador já avançou além da data da execução")
    conferir_margem(escrever)
    if publicacao(PRINCIPAL).get("observado_em") != dia:
        raise ValueError("O painel principal ainda não publicou o dia solicitado")
    if etapa == "planejar":
        fontes = planejar(configuracao(), estado, os.getenv("PLATAFORMA", ""),
                          os.getenv("MARCA", "").strip())
        saida("dia", dia)
        for p in PLATAFORMAS:
            saida(p, "true" if p in fontes else "false")
    elif etapa == "antes":
        if not all(v["coberta"] is True for v in estado.values()):
            raise ValueError("Cobertura insuficiente. Manter a última publicação confirmada")
        saida("publicar", "false" if publicada else "true")
    elif etapa == "depois":
        if not publicada or not completa:
            raise ValueError("Dia sem confirmação de todas as candidatas. Não contar na série de 14 dias")
        escrever("Publicação e observação integral das candidatas confirmadas.")
    else:
        raise ValueError("Etapa desconhecida")


def main():
    etapa = sys.argv[1]
    hoje = datetime.now(ZoneInfo("America/Sao_Paulo")).date().isoformat()
    dia = hoje if etapa == "planejar" else os.environ["DIA"]
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as resumo, \
            open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as arquivo:
        def registrar(texto):
            print(texto)
            print("- " + texto, file=resumo)

        def saida(chave, valor):
            print(f"{chave}={valor}", file=arquivo)

        try:
            executar(etapa, dia, registrar, saida)
        except supabase_rest.SupabaseErro:
            registrar("Não foi possível confirmar o estado do catálogo no servidor.")
            return 1
        except ValueError as erro:
            registrar(str(erro))
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
