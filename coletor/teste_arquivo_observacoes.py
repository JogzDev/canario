"""Sem rede. Prova o contrato SQL, o destino privado e a volta pelo PostgreSQL."""
import hashlib
from pathlib import Path
from unittest.mock import patch

import arquivo_observacoes as a


def main():
    raiz = Path(__file__).resolve().parents[1]
    arq, = (raiz / "supabase/migrations").glob("*_p30_*.sql")
    sql = arq.read_text().lower()
    for trecho in ["stable security invoker", "json_populate_recordset(null::public.snapshots",
                   "where data <= current_date-18", "revoke all on function",
                   "from public, anon, authenticated", "to service_role", "set timezone = 'utc'"]:
        assert trecho in sql
    for trecho in ["delete from", "insert into", "truncate ", "update public."]:
        assert trecho not in sql
    fonte = '{"id":1,"preco_atual":124.90}\n'
    lote = {"n": 1, "dia": "2026-10-13", "sha256": hashlib.sha256(fonte.encode()).hexdigest(),
            "existe": False}
    inventario = {"publico": False, "ocupado": 128, "dias": [lote]}
    arquivos = {}
    restauracao = {"n": 1, "sha256": lote["sha256"]}

    def storage(rota, corpo=None):
        if corpo:
            assert rota.startswith("object/" + a.BUCKET + "/v1/")
            assert rota not in arquivos
            arquivos[rota] = corpo
        else:
            return arquivos[rota.replace("/authenticated/", "/")]

    def rpc(nome, params=None):
        assert nome == a.RPC
        if not params:
            return inventario
        if "p_restaurar" in params:
            assert params["p_restaurar"] == '[{"id":1,"preco_atual":124.90}]'
            return restauracao
        return {"jsonl": fonte}

    def recusar():
        try:
            a.arquivar()
        except ValueError:
            return
        raise AssertionError("a prova aceitou um arquivo inseguro")

    with patch.object(a, "storage", storage), patch.object(a.rest, "rpc", rpc):
        inventario["publico"] = True
        recusar()
        inventario.update(publico=False, ocupado=a.TETO)
        recusar()
        assert not arquivos
        inventario["ocupado"] = 128
        a.arquivar()
        lote["existe"] = True
        a.arquivar()
        assert len(arquivos) == 1
        restauracao["n"] = 0
        recusar()
        restauracao["n"] = 1
        arquivos[next(iter(arquivos))] = a.gzip.compress(b"adulterado\n")
        recusar()
    print("Arquivo privado, limite, idempotência, adulteração e restauração conferidos")


if __name__ == "__main__":
    main()
