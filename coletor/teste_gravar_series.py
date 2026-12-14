"""Apenas ausência confirmada da RPC permite tentar a tabela pré-P29."""

from unittest.mock import patch

import supabase_rest as rest


def main():
    lote = [{"termo_id": "teste", "meta": {"exemplos": [2, 1]}}]
    chave = "termo_id,segmento,fonte,semana"
    with patch.object(rest, "_requisicao", return_value=(200, 1)) as chamada:
        assert rest.upsert("series_semanais", lote, chave) == []
        chamada.assert_called_once_with("POST", "rpc/_gravar_series_semanais",
                                       corpo={"linhas": lote}, tentativas=3, timeout=None)
    with patch.object(rest, "_requisicao", side_effect=[
            rest.SupabaseErro("ausente", "PGRST202"), (201, None)]) as chamada:
        assert rest.upsert("series_semanais", lote, chave) == []
        assert chamada.call_count == 2
        assert chamada.call_args.args == ("POST", "series_semanais")
        assert chamada.call_args.kwargs["corpo"] == lote
    for codigo in (None, "42501", "23505"):
        with patch.object(rest, "_requisicao", side_effect=rest.SupabaseErro("falha", codigo)) as chamada:
            try:
                rest.upsert("series_semanais", lote, chave)
            except rest.SupabaseErro as erro:
                assert erro.codigo == codigo
            else:
                raise AssertionError("erro ocultado")
            assert chamada.call_count == 1
    print("Séries via RPC, transição pré-P29 e erros conferidos")


if __name__ == "__main__":
    main()
