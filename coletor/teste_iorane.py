"""A72. Exercita a coleta sem acessar lojas nem escrever no banco."""
import csv
from datetime import date
import json
from pathlib import Path
import unittest
from unittest.mock import patch

import coletor_varejo as varejo
from materializar_anexos import PAINEL, registro_da_marca


class TesteIorane(unittest.TestCase):
    dia = date(2026, 12, 14)

    def setUp(self):
        with open(PAINEL, encoding="utf-8") as f:
            self.marca, = [registro_da_marca(r) for r in csv.DictReader(f) if r["marca"] == "Iorane"]
        self.marca["id"] = 31
        self.trocas = [{"em": self.dia.isoformat()}]
        self.gravados = []

    def test_anexos(self):
        self.assertEqual(self.marca["segmento"], "catalogo_candidato_br")
        self.assertEqual(self.marca["dominio"], "www.iorane.com.br")
        self.assertEqual(self.marca["plataforma"], "shopify")
        with open(Path(PAINEL).with_name("departamentos_vtex.json"), encoding="utf-8") as f:
            self.assertNotIn("Iorane", json.load(f))

    def coletar(self, dia, produtos, erro=None):
        def selecionar(tabela, parametros):
            self.assertEqual(tabela, "trocas_de_catalogo")
            self.assertEqual(parametros, "?select=em&marca_id=eq.31&de=eq.vtex&para=eq.shopify&em=eq.2026-12-14")
            return self.trocas

        def paginar(dominio, estado, *, confirmar_fim):
            self.assertTrue(confirmar_fim)
            self.assertEqual(dominio, self.marca["dominio"])
            yield from produtos
            estado["erro"] = erro

        def gravar(marca_id, lote, data):
            self.assertEqual((marca_id, data), (31, dia))
            self.gravados.extend(lote)
            return len(lote), len(lote)

        with patch.object(varejo.supabase_rest, "selecionar", selecionar), \
                patch.object(varejo, "shopify_todos", side_effect=paginar) as ler, \
                patch.object(varejo, "gravar_lote", gravar):
            resultado = varejo.coletar_marca(self.marca, dia, {})
            if not self.trocas or dia < self.dia:
                ler.assert_not_called()
            return resultado

    def test_antes_da_troca_ou_sem_migration(self):
        self.assertIn("A72", self.coletar(date(2026, 12, 13), [])["alertas"]["erro"])
        self.trocas = []
        self.assertIn("A72", self.coletar(self.dia, [])["alertas"]["erro"])
        self.assertFalse(self.gravados)

    def test_falha_depois_de_um_lote_ou_ids_invalidos(self):
        lote = [{"id": i+1} for i in range(varejo.BLOCO_ESCRITA)]
        for produtos, erro in [(lote, "http 503"), (lote + lote[:1], None), ([{}], None), ([], None)]:
            resultado = self.coletar(self.dia, produtos, erro)
            self.assertEqual(resultado["visitados"], 0)
            self.assertTrue(resultado["alertas"]["erro"])
            self.assertFalse(self.gravados)

    def test_vitrine_completa_tamanho_na_segunda_opcao(self):
        p = {"_dominio": self.marca["dominio"], "title": "Saia",
             "options": [{"name": "Cor", "position": 1}, {"name": "Tamanho", "position": 2}],
             "variants": [{"option1": "Azul", "option2": "36", "available": True, "price": "199.90"}]}
        itens = [dict(p, id=15000000000000+i, handle="saia-"+str(i)) for i in range(505)]
        resultado = self.coletar(self.dia, itens)
        self.assertEqual(resultado["gravados"], 505)
        self.assertEqual(len(self.gravados), 505)
        self.assertIsNone(resultado["alertas"])
        self.assertEqual(self.gravados[0]["grade_por_tamanho"], {"36": True})
        self.assertEqual(self.gravados[-1]["id_externo"], str(itens[-1]["id"]))

    def paginar(self, paginas, nome="Charry", segmento="catalogo_candidato_br"):
        marca = dict(self.marca, nome=nome, segmento=segmento)
        estado = {"erro": None}
        def buscar(url, dominio):
            pagina = int(url.rsplit("=", 1)[-1])
            resposta = paginas[pagina-1]
            if isinstance(resposta, tuple):
                return resposta + (None, None)
            return 200, json.dumps({"products": [{"id": i} for i in resposta]}), None, None
        with patch.object(varejo.supabase_rest, "selecionar", return_value=self.trocas), \
                patch.object(varejo, "robots_permite", return_value=(True, None)), \
                patch.object(varejo, "buscar_varejo", side_effect=buscar) as leitura:
            produtos = list(varejo._catalogo_shopify(marca, self.dia, estado))
        return [p["id"] for p in produtos], estado["erro"], leitura.call_count

    def test_fim_exige_pagina_vazia(self):
        for nome, tamanhos in [("Iorane", [249, 250, 6]), ("Charry", [250, 250, 247, 250, 250, 227]),
                               ("Scalon", [250, 250, 250, 52])]:
            inicio, paginas = 1, []
            for n in tamanhos:
                paginas.append(range(inicio, inicio+n))
                inicio += n
            ids, erro, chamadas = self.paginar(paginas + [[]], nome)
            self.assertEqual(chamadas, len(tamanhos)+1)
            self.assertIsNone(erro)
            self.assertEqual(ids, list(range(1, inicio)))

    def test_pagina_curta_nao_libera_gravacao_parcial(self):
        for pagina in [[2, 3], [None], (503, ""), (200, "{}"), (200, "null"),
                       (200, "html"), (206, '{"products":[]}')]:
            ids, erro, chamadas = self.paginar([[1, 2], pagina])
            self.assertTrue(erro)
            self.assertEqual(ids, [])
            self.assertEqual(chamadas, 2)

    def test_painel_preserva_o_protocolo_anterior(self):
        self.assertEqual(self.paginar([[1, 2]], "Loja", "feminino_casual_br"), ([1, 2], None, 1))

    def test_outra_marca_nao_depende_da_troca(self):
        self.marca["nome"] = "Scalon"
        self.assertEqual(self.coletar(self.dia, [{"id": "p1"}])["gravados"], 1)


if __name__ == "__main__":
    unittest.main()
