"""Contagens pareadas para a foto inteira e para o comprimento exibido no Seam."""
import json
from pathlib import Path
import sys

from avaliar_sem_creditos import BASE, HISTORICO, REFERENCIA, ler_jsonl, notas


def pontuar(foto, linha):
    pontos = notas(foto, linha)
    if "comprimento" in pontos and foto.get("alvo") in ("vestido", "saia"):
        pontos["barra no app"] = pontos["comprimento"]
    if "estampa" in pontos:
        if foto["estampa"] == ["liso"]:
            pontos["liso"] = pontos["estampa"]
        elif "liso" not in foto["estampa"]:
            pontos["com estampa"] = pontos["estampa"]
    return pontos


def por_foto(gabarito, linhas):
    placar = {}
    for linha in linhas:
        ident = linha["id"]
        if ident in placar or ident not in gabarito:
            raise ValueError("Identificador desconhecido ou duplicado")
        placar[ident] = pontuar(gabarito[ident], linha)
    if set(placar) != set(gabarito) or not gabarito:
        raise ValueError("A comparação exige as mesmas fotos nos dois lados")
    return placar


def confrontar(gabarito, controle, candidato):
    antes, depois = (por_foto(gabarito, grupo) for grupo in (controle, candidato))
    saldo = {}
    for campo in ("categoria", "cor", "estampa", "liso", "com estampa",
                  "comprimento", "barra no app"):
        ids = [i for i in antes if campo in antes[i]]
        if not ids:
            continue
        ganhos = sum(depois[i][campo] and not antes[i][campo] for i in ids)
        perdas = sum(antes[i][campo] and not depois[i][campo] for i in ids)
        saldo[campo] = (len(ids), sum(antes[i][campo] for i in ids),
                        sum(depois[i][campo] for i in ids), ganhos, perdas)
    return saldo


def mostrar(titulo, saldo):
    print(f"### {titulo}\n")
    print("| Medida | Fotos | Referência | Protótipo | Ganhos | Perdas |")
    print("|---|---:|---:|---:|---:|---:|")
    for campo, valores in saldo.items():
        print(f"| {campo.capitalize()} | " + " | ".join(map(str, valores)) + " |")
    print()


def antes_do_desempate(candidato):
    linhas = []
    for linha in candidato:
        if linha.get("erro"):
            linhas.append(linha)
            continue
        previa = linha["barraAnterior"]
        if previa != linha["resposta"]["length"] and (
            not linha["conferiuBarra"] or previa == "not_visible"
            or linha["resposta"]["garment_structure"] not in (
                "one_piece_no_separate_legs", "lower_continuous_panel")
        ):
            raise ValueError("Alteração fora da regra de desempate")
        resposta = {**linha["resposta"], "length": previa}
        if linha.get("modelo") == "apple-foco-v5":
            original = linha["estampaAnterior"]
            if original != resposta["pattern"] and (not linha["conferiuEstampa"] or original != "liso"):
                raise ValueError("Estampa alterada sem confirmação")
            resposta["pattern"] = original
        linhas.append({**linha, "resposta": resposta})
    return linhas


def projeto(arquivo):
    v1 = ler_jsonl(BASE / "resultados/2026-12-13/simples.jsonl")
    ids = {r["id"] for r in v1}
    historico = json.loads((BASE / "gabarito.json").read_text(encoding="utf-8"))
    gabarito = {i: historico[i] for i in ids}
    luna = [r for r in ler_jsonl(HISTORICO / "lunas.jsonl")
            if r["modelo"] == REFERENCIA and r["id"] in ids]
    candidato = ler_jsonl(arquivo)
    versoes = {r["modelo"] for r in candidato}
    if versoes not in ({"apple-foco-v3"}, {"apple-foco-v4"}, {"apple-foco-v5"}):
        raise ValueError("Esperada uma única versão candidata local")
    for nome, referencia in (("Primeira versão local", v1), ("5.6 Luna", luna)):
        mostrar(nome, confrontar(gabarito, referencia, candidato))
    if versoes != {"apple-foco-v3"}:
        saldo = confrontar(gabarito, antes_do_desempate(candidato), candidato)
        mostrar("Efeito da conferência", {k: saldo[k] for k in ("estampa", "comprimento")})


if __name__ == "__main__":
    projeto(Path(sys.argv[1]))
