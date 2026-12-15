"""Roda o shell da reserva com data e GitHub simulados, sem rede."""
from datetime import date
from pathlib import Path
import subprocess
import tempfile
import unittest

import yaml

from catalogo_candidato import planejar
from planejar_painel import precisa_coletar

PASTA = Path(__file__).resolve().parents[1] / ".github/workflows"


def jobs(nome):
    return yaml.safe_load((PASTA / (nome + ".yml")).read_text(encoding="utf-8"))["jobs"]


class Agendamento(unittest.TestCase):
    def test_horarios_da_reserva(self):
        comando = jobs("gatilho-reserva")["conferir"]["steps"][0]["run"]
        simular = r"""
date() { echo "2026-12-15 $HORA"; }
tee() { while read -r linha; do echo "$linha"; done; }
gh() {
  case "$1 $2" in
    'run list')
        [[ "$*" == *">=2026-12-15T03:00:00Z"* ]] || return 2
        echo "$EXISTENTES" ;;
    'workflow run')
        [[ "$*" == "workflow run pipeline-diario.yml --ref main" ]] || return 3
        echo DISPARO ;;
    *) return 4 ;;
  esac
}
"""
        casos = [
            ("0000", 0, False), ("0043", 0, False), ("0317", 0, False),
            ("0416", 0, False), ("0417", 0, True), ("0417", 1, False),
            ("0835", 1, False), ("2359", 0, True),
        ]
        with tempfile.TemporaryDirectory() as pasta:
            for evento, testes in [("schedule", casos), ("workflow_dispatch", [
                    ("0043", 0, True), ("0500", 1, False)])]:
                for hora, existentes, esperado in testes:
                    with self.subTest(hora=hora, evento=evento, existentes=existentes):
                        env = dict(PATH=pasta, GITHUB_STEP_SUMMARY=pasta + "/resumo",
                                   GITHUB_EVENT_NAME=evento, HORA=hora, EXISTENTES=str(existentes))
                        r = subprocess.run(["/bin/bash", "-c", simular + comando],
                                           env=env, text=True, capture_output=True, check=True)
                        self.assertEqual(r.stdout.count("DISPARO"), int(esperado))

    def test_dia_publicado_e_marcador_invalido(self):
        hoje = date(2026, 12, 15)
        marcador = dict(observado_em="2026-12-15", produtos_observados=23913, marcas_observadas=14)
        self.assertFalse(precisa_coletar(hoje, marcador))
        self.assertTrue(precisa_coletar(hoje, dict(marcador, observado_em="2026-12-14")))
        self.assertTrue(precisa_coletar(hoje, {}))
        for alteracao in (dict(observado_em="2026-12-16"), dict(produtos_observados=0)):
            with self.assertRaises(ValueError):
                precisa_coletar(hoje, dict(marcador, **alteracao))

    def test_os_dois_caminhos_respeitam_a_decisao(self):
        fluxo = jobs("pipeline-diario")
        for nome in ("varejo-vtex", "arquivo", "saude-inicial", "candidatas"):
            self.assertIn("planejar", fluxo[nome]["needs"])
            self.assertIn("needs.planejar.outputs.coletar == 'true'", fluxo[nome]["if"])
        self.assertIn("!= 'skipped'", fluxo["saude"]["if"])
        self.assertIn("needs.planejar.outputs.coletar != 'false'", fluxo["alerta"]["if"])
        for nome in ("recuperar-busca", "recuperar-shopify"):
            self.assertIn("needs.saude-inicial.result == 'success'", fluxo[nome]["if"])

    def test_ambas_as_plataformas_sem_repetir_marca(self):
        mapa = {"a": "vtex", "b": "shopify"}
        estado = {k: {"motivo": "sem_observacao_no_dia"} for k in mapa}
        self.assertEqual(planejar(mapa, estado, "todas"), {"vtex", "shopify"})
        estado["a"]["motivo"] = "observada"
        self.assertEqual(planejar(mapa, estado, "todas"), {"shopify"})
        estado["b"]["motivo"] = "observada"
        self.assertFalse(planejar(mapa, estado, "todas"))
        with self.assertRaises(ValueError):
            planejar(mapa, estado, "todas", "b")


if __name__ == "__main__":
    unittest.main()
