"""Regressões de custo e qualidade sem rede, credenciais ou inferência."""
from decimal import Decimal
from avaliar_sem_creditos import (agrupar, BASE, custo, HISTORICO, ler_jsonl,
                                  notas, REFERENCIA, resumo)
import json


def main():
    gabarito = json.loads((BASE / "gabarito.json").read_text(encoding="utf-8"))
    locais = BASE / "resultados" / "2026-12-13"
    linhas = [r for p in (HISTORICO / "lunas.jsonl", HISTORICO / "apple_aparelho.jsonl",
                          locais / "simples.jsonl", locais / "revisao.jsonl") for r in ler_jsonl(p)]
    dados, comuns = agrupar(gabarito, linhas)
    assert len(dados) == 6 and set(gabarito) - comuns == {"v-146a7ffb"}
    for modelo, valor in [(REFERENCIA, "0.06736861"), ("gpt-6-luna", "0.043177205"),
                          ("gpt-6-sol", "0.6201941")]:
        assert len(dados[modelo]) == 100
        assert sum(map(custo, dados[modelo].values())) == Decimal(valor)
    for modelo, pontos in [(REFERENCIA, 90), ("apple-foco-v1", 85), ("apple-foco-v2", 85)]:
        assert sum(notas(gabarito[i], dados[modelo][i])["categoria"] for i in comuns) == pontos
    foto = {"cat": ["saia"], "alvo": "saia", "estampa": ["liso"], "cor": ["preto"]}
    errado = {"resposta": {"garment_structure": "upper_other", "pattern": "liso", "colors": ["preto"]}}
    assert not any(notas(foto, errado).values())
    assert not any(notas(foto, {"erro": "rede"}).values())
    assert "comprimento" not in notas(foto, errado)
    base = {"a": {"categoria": True}, "b": {"categoria": False}}
    troca = {"a": {"categoria": False}, "b": {"categoria": True}}
    assert resumo(troca, base, ["a", "b"])[1] == 1
    try:
        agrupar(gabarito, linhas + [linhas[0]])
    except ValueError:
        pass
    else:
        raise AssertionError("Foto repetida entrou duas vezes")
    print("Custos, fotos pareadas, atributos e regressões conferidos sem rede.")


if __name__ == "__main__":
    main()
