"""Reprodução sem rede de atrasos, falhas e retomadas das candidatas."""
import os
import unittest
from unittest.mock import patch

import catalogo_candidato as c


class TesteCandidatas(unittest.TestCase):
    dia = "2026-12-14"

    def setUp(self):
        self.mapa = c.configuracao()
        self.linhas = [
            dict(marca_id=i, marca=n, coberta=True, motivo="observada", ultima_saudavel=self.dia)
            for i, n in enumerate(self.mapa)]
        self.marcador = dict(observado_em=self.dia, produtos_observados=1234,
                             marcas_observadas=len(self.mapa))
        self.painel = dict(observado_em=self.dia)
        self.bytes = 363_051_829
        self.alertas = {}
        self.registros = []
        self.saidas = {}

    def rpc(self, nome, parametros=None):
        if nome == "uso_do_banco":
            return dict(bytes_da_cota=self.bytes, banco_principal_bytes=self.bytes-10,
                        overhead_interno_bytes=10)
        self.assertEqual(nome, "cobertura_de_publicacao")
        self.assertEqual(parametros, dict(p_segmento="catalogo_candidato_br", p_data=self.dia))
        return self.linhas

    def alterar(self, nome, motivo, coberta=False):
        linha = next(r for r in self.linhas if r["marca"] == nome)
        linha.update(coberta=coberta, motivo=motivo, ultima_saudavel=None)

    def saude(self):
        return [dict(marca_id=r["marca_id"], visitados=10, alertas=self.alertas.get(r["marca"]))
                for r in self.linhas if r["motivo"] != "sem_observacao_no_dia"]

    def executar(self, etapa, plataforma="", marca=""):
        self.saidas = {}
        def selecionar(tabela, params):
            if tabela == "saude":
                self.assertIn("data=eq." + self.dia, params)
                self.assertIn("fonte=eq.varejo", params)
                return self.saude()
            self.assertEqual(tabela, "observacoes_publicadas_do_painel")
            if params.endswith("=eq.feminino_casual_br"):
                return [self.painel]
            self.assertTrue(params.endswith("=eq.catalogo_candidato_br"))
            return [self.marcador] if self.marcador else []
        with patch.object(c.supabase_rest, "rpc", self.rpc), \
                patch.object(c.supabase_rest, "selecionar", selecionar), \
                patch.dict(os.environ, PLATAFORMA=plataforma, MARCA=marca):
            c.executar(etapa, self.dia, self.registros.append, self.saidas.__setitem__)
        return self.saidas

    def test_dia_novo_e_repeticao(self):
        self.assertEqual(len(self.mapa), 13)
        for linha in self.linhas:
            linha.update(coberta=False, motivo="sem_observacao_no_dia", ultima_saudavel=None)
        self.assertEqual(self.executar("planejar"), dict(dia=self.dia, vtex="true", shopify="true"))
        with self.assertRaises(ValueError):
            self.executar("antes")

    def test_reserva_apos_sucesso(self):
        self.assertEqual(self.executar("planejar"), dict(dia=self.dia, vtex="false", shopify="false"))
        self.assertEqual(self.executar("antes"), {"publicar": "false"})
        self.executar("depois")

    def test_falta_so_shopify(self):
        self.alterar("Charry", "sem_observacao_no_dia")
        self.assertEqual(self.executar("planejar"), dict(dia=self.dia, vtex="false", shopify="true"))
        with patch.object(c.supabase_rest, "rpc", self.rpc), \
                patch.object(c.supabase_rest, "selecionar", return_value=self.saude()):
            marcas = [{"nome": "Charry"}, {"nome": "Scalon"}]
            self.assertEqual(c.pendentes(marcas, self.dia), marcas[:1])

    def test_retentativa_nominal_sob_trava(self):
        self.alterar("Osklen", "zero_sem_recusa_conhecida")
        with patch.object(c.supabase_rest, "rpc", self.rpc), \
                patch.object(c.supabase_rest, "selecionar", return_value=self.saude()):
            marca = [{"nome": "Osklen"}]
            self.assertEqual(c.pendentes(marca, self.dia), [])
            self.assertEqual(c.pendentes(marca, self.dia, individual=True), marca)
            self.assertEqual(c.pendentes([{"nome": "Sacada"}], self.dia, individual=True), [])
            with self.assertRaises(ValueError):
                c.pendentes([], self.dia, individual=True)

    def test_erro_com_visitas_e_dados_incoerentes(self):
        self.alertas["Sacada"] = {"erro": "pagina interrompida"}
        self.assertEqual(self.executar("planejar")["vtex"], "false")
        self.assertEqual(self.executar("planejar", "vtex", "Sacada")["vtex"], "true")
        for etapa in ("antes", "depois"):
            with self.assertRaises(ValueError):
                self.executar(etapa)
        with patch.object(self, "saude", return_value=[]):
            with self.assertRaises(ValueError):
                self.executar("planejar")

    def test_protege_em_recusa(self):
        self.alterar("Osklen", "zero_sem_recusa_conhecida")
        self.assertEqual(self.executar("planejar")["vtex"], "false")
        with self.assertRaises(ValueError):
            self.executar("antes")
        self.assertTrue(any("Osklen" in s for s in self.registros))
        with self.assertRaises(ValueError):
            self.executar("planejar", "shopify", "Osklen")
        self.assertEqual(self.executar("planejar", "vtex", "Osklen")["vtex"], "true")
        self.assertEqual(self.executar("planejar", "vtex", "Malwee")["vtex"], "false")

    def test_publicacao_tolerada_nao_conta_como_13_observadas(self):
        self.alterar("Lez a Lez", "recusa_externa_tolerada", True)
        self.assertEqual(self.executar("antes"), {"publicar": "false"})
        with self.assertRaises(ValueError):
            self.executar("depois")

    def test_motor_sem_marcador_atual(self):
        for marcador in [{}, dict(observado_em="2026-08-25")]:
            self.marcador = marcador
            self.assertEqual(self.executar("antes"), {"publicar": "true"})
            with self.assertRaises(ValueError):
                self.executar("depois")

    def test_registro_sem_produtos_ou_sem_todas_as_marcas(self):
        for campo, valor in [("produtos_observados", 0), ("marcas_observadas", 12)]:
            with patch.dict(self.marcador, {campo: valor}), self.assertRaises(ValueError):
                self.executar("depois")

    def test_cobertura_incompleta_ou_duplicada(self):
        self.linhas.pop()
        with self.assertRaises(ValueError):
            self.executar("planejar")
        self.linhas.append(self.linhas[0])
        with self.assertRaises(ValueError):
            self.executar("depois")

    def test_cota_e_painel(self):
        self.bytes = 425_000_000
        self.executar("depois")
        self.bytes += 1
        for etapa in ("planejar", "antes", "depois"):
            with self.assertRaises(ValueError):
                self.executar(etapa)
        self.bytes = 363_000_000
        self.painel["observado_em"] = "2026-12-13"
        with self.assertRaises(ValueError):
            self.executar("planejar")


if __name__ == "__main__":
    unittest.main()
