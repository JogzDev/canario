"""Compara respostas salvas nas mesmas fotos, sem credenciais ou rede.

python3 ferramentas/benchmark_foto/avaliar_sem_creditos.py [outras_respostas.jsonl ...]
"""
import json
from collections import defaultdict
from decimal import Decimal
from pathlib import Path
from statistics import median
import sys

from comparar import CATEGORIA, ler_jsonl

BASE = Path(__file__).resolve().parent
HISTORICO = BASE / "resultados" / "2026-09-23"
REFERENCIA = "gpt-5.6-luna"
# US$ por milhão. Entrada comum, leitura, gravação de 30 min e saída.
# https://developers.openai.com/api/docs/pricing (Standard, 13/12/2026)
PRECOS = {
    REFERENCIA: ("0.20", "0.02", "0.25", "1.20"),
    "gpt-6-luna": ("0.10", "0.01", "0.125", "0.50"),
    "gpt-6-sol": ("2", "0.20", "2.50", "10"),
}
CAMPOS = ("categoria", "estampa", "cor", "comprimento")


def custo(linha):
    uso = linha["uso"]
    detalhes = uso["input_tokens_details"]
    lidos, escritos = detalhes["cached_tokens"], detalhes["cache_write_tokens"]
    comuns = uso["input_tokens"] - lidos - escritos
    quantidades = (comuns, lidos, escritos, uso["output_tokens"])
    if not all(isinstance(n, int) and n >= 0 for n in quantidades):
        raise ValueError("Contagem de tokens inconsistente")
    return sum(n * Decimal(p) for n, p in zip(quantidades, PRECOS[linha["modelo"]])) / 1_000_000


def notas(foto, linha):
    """Alvo errado ou erro de leitura não pode melhorar a taxa de atributos."""
    resposta = linha.get("resposta")
    if linha.get("erro") or not isinstance(resposta, dict):
        resposta = {}
    categoria = CATEGORIA.get(resposta.get("garment_structure"))
    alvo = foto.get("alvo")
    alvos = [alvo] if isinstance(alvo, str) else (alvo or [])
    escores = {"categoria": categoria in foto["cat"]}
    valores = {"estampa": resposta.get("pattern"),
               "comprimento": resposta.get("length"),
               "cor": (resposta.get("colors") or [None])[0]}
    for campo, valor in valores.items():
        if foto.get(campo) and alvos:
            escores[campo] = categoria in alvos and valor in foto[campo]
    return escores


def agrupar(gabarito, linhas):
    dados = defaultdict(dict)
    for linha in linhas:
        ident, modelo = linha["id"], linha["modelo"]
        if ident not in gabarito or ident in dados[modelo]:
            raise ValueError("Foto desconhecida ou duplicada para " + modelo)
        dados[modelo][ident] = linha
    comuns = set(gabarito).intersection(*(set(grupo) for grupo in dados.values()))
    if not comuns or REFERENCIA not in dados:
        raise ValueError("Sem fotos em comum ou referência")
    return dados, comuns


def resumo(notas_modelo, notas_base, ids):
    acertos = []
    perdas = set()
    for campo in CAMPOS:
        avaliadas = [i for i in ids if campo in notas_base[i]]
        total = sum(notas_modelo[i][campo] for i in avaliadas)
        acertos.append(f"{total}/{len(avaliadas)}" if avaliadas else "—")
        perdas.update(i for i in avaliadas if notas_base[i][campo] and not notas_modelo[i][campo])
    return acertos, len(perdas)


def relatorio(caminhos):
    gabarito = json.loads((BASE / "gabarito.json").read_text(encoding="utf-8"))
    linhas = [linha for caminho in caminhos for linha in ler_jsonl(caminho)]
    dados, comuns = agrupar(gabarito, linhas)
    print("## Uso histórico e preço estimado da análise visual\n")
    print("| Modelo | Imagens | Categoria solta | Categoria vestida | Categoria geral | US$ no lote |")
    print("|---|---:|---:|---:|---:|---:|")
    for nome, grupo in dados.items():
        if nome not in PRECOS and nome != "apple-aparelho":
            continue
        if set(grupo) != set(gabarito):
            raise ValueError("Série histórica incompleta")
        valor = sum(custo(linha) for linha in grupo.values()) if nome in PRECOS else 0
        pontos = {i: notas(gabarito[i], r)["categoria"] for i, r in grupo.items()}
        taxas = []
        for inicio in ("s-", "v-", ""):
            faixa = [v for i, v in pontos.items() if i.startswith(inicio)]
            taxas.append(f"{sum(faixa)}/{len(faixa)}")
        print(f"| {nome} | {len(grupo)} | " + " | ".join(taxas) + f" | {valor:.5f} |")
    print("\nValores de referência em 13/12/2026, com os tokens registrados no ensaio de "
          "23/09/2026. Considerei preços padrão e gravação em cache de 30 minutos. "
          "Excluí a interpretação de mercado, a redação, novas tentativas e impostos. "
          "A execução local não consome créditos de API.\n")
    print(f"## Comparação nas {len(comuns)} fotos em comum\n")
    ausentes = sorted(set(gabarito) - comuns)
    if ausentes:
        print("Sem comparação pareada para " + ", ".join(ausentes) + ".\n")
    print("Cada coluna usa as mesmas fotos para todos os modelos. Um erro de alvo ou de "
          "leitura também perde o ponto dos atributos avaliáveis. A última coluna conta "
          "fotos com pelo menos um acerto perdido em relação ao 5.6 Luna, mesmo quando "
          "o candidato ganhou pontos em outras fotos.\n")
    placar = {m: {i: notas(gabarito[i], g[i]) for i in comuns} for m, g in dados.items()}
    for titulo, prefixo in (("Conjunto completo disponível", ""), ("Peças soltas", "s-"),
                            ("Peças vestidas", "v-")):
        ids = sorted(i for i in comuns if i.startswith(prefixo))
        if not ids:
            continue
        print(f"### {titulo}\n")
        print("| Modelo | Categoria | Estampa | Cor principal | Comprimento | Mediana (s) | Fotos com perda |")
        print("|---|---:|---:|---:|---:|---:|---:|")
        for nome, notas_modelo in placar.items():
            taxas, perdas = resumo(notas_modelo, placar[REFERENCIA], ids)
            tempos = [dados[nome][i]["segundos"] for i in ids
                      if dados[nome][i].get("segundos") is not None and not dados[nome][i].get("erro")]
            tempo = f"{median(tempos):.1f}" if tempos else "—"
            print(f"| {nome} | " + " | ".join(taxas) + f" | {tempo} | {perdas} |")
        print()


if __name__ == "__main__":
    relatorio([HISTORICO / "lunas.jsonl", HISTORICO / "apple_aparelho.jsonl", *sys.argv[1:]])
