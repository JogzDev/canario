"""Prepara avaliação cega de vestidos e saias com os arquivos da Fashionpedia.

O avaliador só usa arquivos locais. As imagens não entram no repositório.
Fonte e atribuição https://github.com/cvdfoundation/fashionpedia
"""
from collections import Counter, defaultdict
import json
from pathlib import Path
import sys
import zipfile


BARRA = {148: "curto", 149: "curto", 150: "curto", 151: "midi", 152: "midi",
         153: "midi", 154: "longo", 155: "longo"}
PADRAO = {317: "liso", 319: "conversacional", 322: "xadrez", 323: "geometrica",
          325: "floral", 326: "geometrica", 328: "listra", 331: "geometrica",
          332: "geometrica", 333: "animal_print", 334: "animal_print", 335: "animal_print",
          337: "animal_print", 338: "animal_print"}
CATEGORIAS = {8: "saia", 10: "vestido"}


def selecionar(dados):
    """Sem acesso a previsões, sem recorte pela máscara e sem dica de categoria."""
    # Na edição 2020, os ids 0 a 12 são peças. Óculos, bolsas, mangas
    # e demais acessórios e partes não disputam a escolha do alvo.
    roupas = defaultdict(list)
    for a in dados["annotations"]:
        if a["category_id"] <= 12:
            roupas[a["image_id"]].append(a)
    for im in sorted(dados["images"], key=lambda x: x["id"]):
        # Edição 2020, somente Attribution e Attribution-ShareAlike.
        if im["license"] not in (0, 1):
            continue
        opcoes = sorted(roupas[im["id"]], key=lambda a: -a["area"])
        if not opcoes or opcoes[0]["category_id"] not in CATEGORIAS:
            continue
        if len(opcoes) > 1 and opcoes[0]["area"] < 1.5 * opcoes[1]["area"]:
            continue
        peca = opcoes[0]
        if peca["iscrowd"]:
            continue
        atributos = set(peca["attribute_ids"])
        comprimentos = {BARRA[i] for i in atributos & BARRA.keys()}
        if len(comprimentos) != 1:
            continue
        padroes = atributos & set(range(317, 341))
        padrao = PADRAO.get(next(iter(padroes))) if len(padroes) == 1 else None
        categoria = CATEGORIAS[peca["category_id"]]
        yield "fp-" + str(int(im["id"])), im["file_name"], {
            "alvo": categoria, "cat": [categoria], "comprimento": list(comprimentos),
            "estampa": [padrao] if padrao else None,
        }


def balancear(dados, por_faixa=30):
    """Primeiras imagens elegíveis por ordem de anotação. Sem escolha por desempenho."""
    elegiveis = {ident: (nome, foto) for ident, nome, foto in selecionar(dados)}
    quantidades = Counter()
    for numero in dict.fromkeys(a["image_id"] for a in dados["annotations"]):
        chave = "fp-" + str(numero)
        if chave not in elegiveis:
            continue
        nome, foto = elegiveis[chave]
        tamanho = foto["comprimento"][0]
        if quantidades[tamanho] < por_faixa:
            quantidades[tamanho] += 1
            yield "fpt-" + str(numero), nome, foto
        if sum(quantidades.values()) == 3 * por_faixa:
            return
    raise ValueError("Amostra incompleta para a divisão por comprimento")


def por_estampa(dados, por_grupo=45):
    """Amostra disjunta da primeira prova por faixa de comprimento."""
    usados = {ident for ident, _, _ in balancear(dados)}
    elegiveis = {ident: (nome, foto) for ident, nome, foto in selecionar(dados) if foto["estampa"]}
    contagem = Counter()
    for numero in dict.fromkeys(a["image_id"] for a in dados["annotations"]):
        ident = "fpt-" + str(numero)
        chave = "fp-" + str(numero)
        if ident in usados or chave not in elegiveis:
            continue
        nome, foto = elegiveis[chave]
        grupo = "liso" if foto["estampa"] == ["liso"] else "estampado"
        if contagem[grupo] < por_grupo:
            contagem[grupo] += 1
            yield ident, nome, foto
        if sum(contagem.values()) == 2 * por_grupo:
            return
    raise ValueError("Faltam peças lisas ou estampadas")


def preparar(anotacoes, imagens, pasta, selecao=selecionar):
    pasta.mkdir(parents=True, exist_ok=False)
    fotos = []
    with zipfile.ZipFile(imagens) as arquivo:
        por_nome = {Path(n).name: n for n in arquivo.namelist()}
        for ident, nome, _ in selecao(anotacoes):
            destino = pasta.resolve() / (ident + ".jpg")
            destino.write_bytes(arquivo.read(por_nome[nome]))
            fotos.append({"id": ident, "arquivo": str(destino)})
    (pasta / "locais.json").write_text(json.dumps(fotos), encoding="utf-8")
    print(len(fotos), "fotos selecionadas")


def conferir(dados, controle, candidato, selecao=selecionar):
    from comparar_atributos import confrontar, mostrar, antes_do_desempate
    from comparar import ler_jsonl

    gabarito = {ident: g for ident, _, g in selecao(dados)}
    antes, depois = ler_jsonl(controle), ler_jsonl(candidato)
    versoes = {r["modelo"] for r in depois}
    permitidas = ({"apple-foco-v3"}, {"apple-foco-v4"}, {"apple-foco-v5"})
    if {r["modelo"] for r in antes} != {"apple-foco-v1"} or versoes not in permitidas:
        raise ValueError("Esperadas a versão simples e uma candidata local, nessa ordem")
    mostrar("Fashionpedia, somente modelos locais", confrontar(gabarito, antes, depois))
    if versoes != {"apple-foco-v3"}:
        efeito = confrontar(gabarito, antes_do_desempate(depois), depois)
        mostrar("Efeito da conferência", {k: efeito[k] for k in ("estampa", "comprimento") if k in efeito})
    for nome, condicao in [
        ("Vestidos", lambda f: f["alvo"] == "vestido"),
        ("Saias", lambda f: f["alvo"] == "saia"),
        ("Curto", lambda f: f["comprimento"] == ["curto"]),
        ("Midi", lambda f: f["comprimento"] == ["midi"]),
        ("Longo", lambda f: f["comprimento"] == ["longo"]),
    ]:
        parte = {i: f for i, f in gabarito.items() if condicao(f)}
        if parte:
            recorte = confrontar(parte, [r for r in antes if r["id"] in parte],
                                 [r for r in depois if r["id"] in parte])
            mostrar(nome, {"comprimento": recorte["comprimento"]})


if __name__ == "__main__":
    if len(sys.argv) not in (5, 6) or sys.argv[1] not in ("preparar", "conferir"):
        sys.exit("Use preparar anotacoes.json fotos.zip pasta ou conferir anotacoes.json v1.jsonl candidata.jsonl")
    seletores = {"--balancear": balancear, "--estampas": por_estampa}
    if len(sys.argv) == 6 and sys.argv[5] not in seletores:
        sys.exit("Use --balancear ou --estampas no conjunto de treino")
    selecao = seletores[sys.argv[5]] if len(sys.argv) == 6 else selecionar
    anotacoes = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
    if sys.argv[1] == "preparar":
        preparar(anotacoes, sys.argv[3], Path(sys.argv[4]), selecao)
    else:
        conferir(anotacoes, sys.argv[3], Path(sys.argv[4]), selecao)
