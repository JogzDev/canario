#!/usr/bin/env python3
"""O alerta do pipeline não pode virar ruído — regressões da decisão."""

import os
import sys

sys.path.insert(0, os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "ferramentas"))

from alertar import Github, corpo_da_falha, decidir  # noqa: E402


def main():
    # Primeira noite ruim: abre.
    if decidir("vermelho", None) != "abrir":
        print("FALHOU: falha sem incidente aberto nao abriu alerta")
        return 1

    # Outra noite vermelha usa a mesma issue. Antes de comentar,
    # falha_repetida confere se o estado mudou.
    if decidir("vermelho", {"number": 7}) != "comentar":
        print("FALHOU: segunda falha abriria issue nova e viraria ruido")
        return 1

    # Voltou o verde com incidente aberto: fecha. E isto que faz "issue aberta"
    # significar "esta quebrado agora"; sem fechar, vira lixo.
    if decidir("verde", {"number": 7}) != "fechar":
        print("FALHOU: verde nao fechou o incidente e a issue vira lixo")
        return 1

    # Dia bom sem incidente aberto: silencio absoluto.
    if decidir("verde", None) != "nada":
        print("FALHOU: dia bom gerou notificacao")
        return 1

    # Estado que nao e nem um nem outro e erro, nao "provavelmente verde":
    # tratar desconhecido como saudavel e como os quatro dias passaram.
    for ruim in ("", "amarelo", "success", None):
        try:
            decidir(ruim, None)
        except ValueError:
            continue
        except TypeError:
            continue
        print("FALHOU: estado {!r} passou como valido".format(ruim))
        return 1

    corpo = corpo_da_falha("https://exemplo/run/1", "Pipeline diario", "motor")
    api = Github("lab", "")
    aberta = {"number": 7, "body": corpo, "comments": 0}
    assert api.falha_repetida(aberta, "motor")
    assert not api.falha_repetida(aberta, "arquivo")
    aberta["comments"] = 3
    def ultima(metodo, rota):
        assert metodo == "GET" and rota == "/issues/7/comments?per_page=1&page=3"
        return [{"body": corpo_da_falha("outra", "Pipeline diario", "arquivo")}]
    api._pedir = ultima
    assert not api.falha_repetida(aberta, "motor")
    assert api.falha_repetida(aberta, "arquivo")
    for esperado in ("Pipeline diario", "motor", "SAUDE.md", "desta execução",
                     "fecha sozinha", "verificar_capacidade_banco"):
        if esperado not in corpo:
            print("FALHOU: corpo do alerta sem {!r}".format(esperado))
            return 1

    print("Alerta do pipeline: abre, agrupa, fecha sozinho e cala em dia bom")
    return 0


if __name__ == "__main__":
    sys.exit(main())
