"""Confere a data publicada dentro da fila única do painel, antes das lojas."""
from datetime import date, datetime
import os
from zoneinfo import ZoneInfo

from catalogo_candidato import PRINCIPAL, publicacao


def precisa_coletar(hoje, marcador):
    if marcador == {}:
        return True
    data = date.fromisoformat(marcador["observado_em"])
    if data > hoje or not all(isinstance(marcador.get(k), int) and marcador[k] > 0
                              for k in ("produtos_observados", "marcas_observadas")):
        raise ValueError("Marcador do painel inconsistente")
    return data < hoje


def main():
    hoje = datetime.now(ZoneInfo("America/Sao_Paulo")).date()
    coletar = precisa_coletar(hoje, publicacao(PRINCIPAL))
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as saida:
        print(f"coletar={str(coletar).lower()}", file=saida)
        print(f"dia={hoje}", file=saida)
    mensagem = "Coleta liberada." if coletar else "Painel já publicado. Nenhuma visita repetida."
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as resumo:
        print(f"Painel de {hoje}. {mensagem}", file=resumo)
    print(mensagem)


if __name__ == "__main__":
    main()
