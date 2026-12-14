"""Copia e restaura dias fechados do varejo. A única escrita é no Storage privado."""
from datetime import date
import gzip
import hashlib
import io
import json
import re
import sys
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, Request, build_opener

import supabase_rest as rest

BUCKET = "canario-observacoes"
RPC = "_arquivo_observacoes"
TETO = 800_000_000
MAX_GZIP = 5_000_000
MAX_JSONL = 26_000_000


class SemRedirecionar(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def exigir(ok, motivo):
    if not ok:
        raise ValueError(motivo)


def storage(rota, corpo=None):
    url = urlsplit(rest.URL)
    exigir(url.scheme == "https" and url.hostname and not url.username, "destino inválido")
    headers = {"apikey": rest.KEY, "Authorization": "Bearer " + rest.KEY,
               "Content-Type": "application/json" if rota == "bucket" else "application/gzip"}
    req = Request(rest.URL + "/storage/v1/" + rota, data=corpo, headers=headers)
    with build_opener(SemRedirecionar()).open(req, timeout=45) as resposta:
        return resposta.read(MAX_GZIP + 1)


def verificar(bruto, lote):
    exigir(len(bruto) <= MAX_JSONL and bruto.endswith(b"\n"), "formato JSONL")
    exigir(hashlib.sha256(bruto).hexdigest() == lote["sha256"], "assinatura diferente")
    linhas = bruto[:-1].decode("utf-8").split("\n")
    exigir(len(linhas) == lote["n"], "quantidade diferente")
    return "[" + ",".join(linhas) + "]"


def arquivar():
    info = rest.rpc(RPC)
    if info["publico"] is None:
        storage("bucket", json.dumps({"id": BUCKET, "name": BUCKET, "public": False,
                                      "file_size_limit": MAX_GZIP}).encode())
        info = rest.rpc(RPC)
    exigir(info["publico"] is False, "destino público ou ausente")
    usado = info["ocupado"]
    exigir(isinstance(usado, int) and usado >= 0, "uso desconhecido")
    novos = 0
    for lote in info["dias"]:
        dia = date.fromisoformat(lote["dia"]).isoformat()
        exigir(re.fullmatch("[0-9a-f]{64}", lote["sha256"]), "assinatura inválida")
        chave = f'{BUCKET}/v1/{dia}-{lote["sha256"]}.jsonl.gz'
        if not lote["existe"]:
            bruto = rest.rpc(RPC, {"p_dia": dia})["jsonl"].encode("utf-8")
            verificar(bruto, lote)
            pacote = gzip.compress(bruto, mtime=0)
            usado += len(pacote)
            exigir(usado < TETO and len(pacote) <= MAX_GZIP, "sem margem no Storage")
            storage("object/" + chave, pacote)
            novos += 1
        remoto = storage("object/authenticated/" + chave)
        exigir(len(remoto) <= MAX_GZIP, "arquivo maior que o esperado")
        with gzip.GzipFile(fileobj=io.BytesIO(remoto)) as arquivo:
            restaurar = verificar(arquivo.read(MAX_JSONL + 1), lote)
        prova = rest.rpc(RPC, {"p_dia": dia, "p_restaurar": restaurar})
        exigir(prova == {"n": lote["n"], "sha256": lote["sha256"]}, "restauração divergente")
    print(f'Dias restaurados e conferidos = {len(info["dias"])}. Arquivos novos = {novos}. '
          f'Espaço em arquivos no projeto = {usado / 1e6:.2f} MB.')


if __name__ == "__main__":
    try:
        arquivar()
    except Exception as erro:
        # Evitar inclusive a mensagem da API, que pode repetir parte do lote.
        print("Falha no arquivo privado:", type(erro).__name__, getattr(erro, "code", ""),
              file=sys.stderr)
        sys.exit(1)
