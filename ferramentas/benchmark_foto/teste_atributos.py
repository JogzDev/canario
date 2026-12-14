"""Provas sem rede nem inferência para a avaliação de estampas e barras."""
import json
from comparar_atributos import confrontar, pontuar
from avaliar_sem_creditos import BASE, HISTORICO, REFERENCIA, ler_jsonl
from validar_fashionpedia import selecionar


def teste_pareamento():
    vestido = {"alvo": "vestido", "cat": ["vestido"], "comprimento": ["midi", "longo"],
               "estampa": ["liso"]}
    calca = {"alvo": "calca", "cat": ["calca"], "comprimento": ["longo"], "estampa": ["listra"]}
    foto = {"garment_structure": "one_piece_no_separate_legs", "pattern": "liso", "length": "longo"}
    perna = {"garment_structure": "lower_two_legs_long", "pattern": "listra", "length": "longo"}
    gabarito = {"a": vestido, "b": calca}
    antes = [{"id": "a", "resposta": foto}, {"id": "b", "erro": "falhou"}]
    depois = [{"id": "b", "resposta": perna}, {"id": "a", "resposta": {**foto, "length": "curto"}}]
    totais = confrontar(gabarito, antes, depois)
    assert totais["barra no app"] == (1, 1, 0, 0, 1)
    assert totais["comprimento"] == (2, 1, 1, 1, 1)
    assert totais["com estampa"] == (1, 0, 1, 1, 0)
    assert totais["liso"] == (1, 1, 1, 0, 0)
    assert not pontuar(vestido, {"resposta": perna})["comprimento"]
    dupla = pontuar({**vestido, "estampa": ["liso", "listra"]}, antes[0])
    assert dupla["estampa"] and not {"liso", "com estampa"}.intersection(dupla)
    for invalido in (antes[:1], antes * 2, antes + [{"id": "z"}]):
        try:
            confrontar(gabarito, antes, invalido)
        except ValueError:
            pass
        else:
            raise AssertionError("Comparação com lote divergente")


def teste_selecao():
    fotos = [{"id": n, "license": 0, "file_name": f"{n}.jpg"} for n in range(1, 9)]
    fotos[-1]["license"] = 4

    def roupa(n, atributos, categoria=10, area=150):
        return {"category_id": categoria, "attribute_ids": atributos, "iscrowd": False,
                "image_id": n, "area": area}

    anotacoes = [roupa(1, [148, 317]), roupa(2, [151, 328], 8), roupa(2, [149], 1, 100),
                 roupa(3, [155, 322, 328]), roupa(4, [160, 317]), roupa(5, [150], 6),
                 roupa(6, [152]), roupa(6, [149], 1, 101), roupa(7, [149, 154]), roupa(8, [149])]
    g = {i: foto for i, _, foto in selecionar({"images": fotos, "annotations": anotacoes})}
    assert set(g) == {"fp-1", "fp-2", "fp-3"}
    assert g["fp-1"]["comprimento"] == ["curto"] and g["fp-1"]["estampa"] == ["liso"]
    assert g["fp-2"]["comprimento"] == ["midi"] and g["fp-2"]["alvo"] == "saia"
    assert g["fp-3"]["comprimento"] == ["longo"] and g["fp-3"]["estampa"] is None


def teste_lote_salvo():
    caminho = BASE / "resultados"
    novo = ler_jsonl(caminho / "2026-12-14/conferencia.jsonl")
    antes = ler_jsonl(caminho / "2026-12-13/simples.jsonl")
    ids = {r["id"] for r in antes}
    assert len(ids) == 99
    gabarito = json.loads((BASE / "gabarito.json").read_text(encoding="utf-8"))
    amostra = {i: gabarito[i] for i in ids}
    luna = [r for r in ler_jsonl(HISTORICO / "lunas.jsonl")
            if r["modelo"] == REFERENCIA and r["id"] in ids]
    for linha in novo:
        assert linha["modelo"] == "apple-foco-v3" and not linha.get("erro")
        assert set(linha) == {"id", "modelo", "segundos", "resposta"}
        assert set(linha["resposta"]) == {"garment_structure", "pattern", "length", "colors"}
    local = confrontar(amostra, antes, novo)
    assert local["estampa"] == (98, 54, 71, 20, 3)
    assert local["comprimento"] == (48, 25, 33, 12, 4)
    assert local["barra no app"] == (27, 17, 20, 5, 2)
    assert local["liso"] == (72, 34, 49, 17, 2)
    assert local["com estampa"] == (24, 18, 20, 3, 1)
    par = confrontar(amostra, luna, novo)
    assert par["categoria"] == (99, 90, 91, 7, 6)
    assert par["cor"] == (97, 70, 71, 10, 9)
    assert par["estampa"] == (98, 71, 71, 10, 10)
    assert par["comprimento"] == (48, 30, 33, 7, 4)
    assert par["barra no app"] == (27, 17, 20, 6, 3)


if __name__ == "__main__":
    teste_pareamento()
    teste_selecao()
    teste_lote_salvo()
    print("Pareamento, recorte do formulário, conflitos e validação externa conferidos.")
