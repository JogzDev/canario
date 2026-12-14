from unittest.mock import patch

import conferir_publicacao as c


def main():
    assert [c.faixa(n) for n in (350000000, 350000001, 375000000, 425000000,
                                 449999999, 450000000, 480000000)] == [
        "normal", "preventiva", "arquivamento prioritário", "incidente",
        "incidente", "perigo", "bloqueio"]
    dia = "2025-12-13"
    obs = {"painel_observado_em": dia, "eventos_ate": dia,
           "painel_dias_desde_a_observacao": 1, "eventos_dias_desde_o_fim": 1}
    marcas = [{"coberta": True}]
    uso = dict(bytes_da_cota=400000000, banco_principal_bytes=385000000,
               overhead_interno_bytes=15000000)
    def rpc(nome, *args):
        return {"uso_do_banco": uso, "cobertura_de_publicacao": marcas}[nome]
    with patch.object(c.supabase_rest, "rpc", rpc), patch.object(c.sonda, "configuracao", return_value=()), \
            patch.object(c.sonda, "sondar_painel", return_value={"observacao": obs}):
        def passou():
            return c.conferir(dia, lambda s: None)
        assert passou()
        obs["eventos_ate"] = "2025-10-14"
        assert not passou()
        obs["eventos_ate"] = dia
        marcas.append({"coberta": False})
        assert not passou()
        marcas.clear()
        assert not passou()
        marcas.append({"coberta": True})
        uso.update(bytes_da_cota=450000000, banco_principal_bytes=435000000)
        assert not passou()
    print("Conferência de publicação, cobertura e capacidade aprovada")


if __name__ == "__main__":
    main()
