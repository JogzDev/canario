"""Provas sem rede nem inferência para a avaliação de estampas e barras."""
from comparar_atributos import confrontar, pontuar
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


if __name__ == "__main__":
    teste_pareamento()
    teste_selecao()
    print("Pareamento, recorte do formulário, conflitos e validação externa conferidos.")
