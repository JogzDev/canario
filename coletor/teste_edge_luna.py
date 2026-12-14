#!/usr/bin/env python3
"""Contrato estático da rota paga de visão, sem rede e sem consumir tokens."""

from pathlib import Path


RAIZ = Path(__file__).resolve().parents[1]
FUNCAO = RAIZ / "supabase/functions/analisar-peca/index.ts"
CONFIG = RAIZ / "supabase/config.toml"
MIGRACAO = RAIZ / "supabase/migrations/20260814150000_p6_limite_da_analise_visual.sql"
APP = RAIZ / "app/Canario/Rede/Supabase.swift"


def exigir(texto, trechos, nome):
    for trecho in trechos:
        assert trecho in texto, "{} não garante {!r}".format(nome, trecho)


def main():
    funcao = FUNCAO.read_text(encoding="utf-8")
    config = CONFIG.read_text(encoding="utf-8")
    migracao = MIGRACAO.read_text(encoding="utf-8")
    app = APP.read_text(encoding="utf-8")

    exigir(funcao, [
        'withSupabase({ auth: "publishable" }',
        # 23/09/2026: 5.6 Luna principal (benchmark de foto), 6 Sol de
        # reserva, uma tentativa cada.
        'const MODELOS = ["gpt-5.6-luna", "gpt-6-sol"] as const',
        'for (const model of MODELOS)',
        'normalize(JSON.parse(text), model)',
        'return response(falha.status, { error: falha.error })',
        'const PROMPT_VERSION = "alvo-estrutura-cintura-v11"',
        # A48 tirou `print_motifs` do contrato. O guarda-chuva `conversacional`
        # ficou, e e ele que a Luna precisa continuar sabendo reconhecer.
        'conversacional',
        'cintura_baixa',
        'A pullover, sweatshirt, hoodie or quarter-zip fleece is upper_other',
        'store: false',
        'detail: "high"',
        'strict: true',
        'MAX_IMAGE_BYTES = 3_000_000',
        'target_hint',
        'targetHint.length > 160',
        'never let it override visible pixels',
        '"_reservar_analise_visual"',
        'Deno.env.get("OPENAI_API_KEY")',
        'Deno.env.get("AI_RATE_LIMIT_SALT")',
        'Cache-Control": "no-store"',
        'X-Content-Type-Options": "nosniff"',
        'npm:@supabase/server@1.7.0',
    ], "Edge Function")
    assert funcao.index('if (req.method !== "POST") return consultaDeVersao(req)') < min(
        funcao.index('Deno.env.get("OPENAI_API_KEY")'),
        funcao.index('"_reservar_analise_visual"'), funcao.index('fetch(OPENAI_URL'))
    exigir(config, [
        "[functions.analisar-peca]",
        "verify_jwt = false",
    ], "config da função")
    exigir(migracao.lower(), [
        "enable row level security",
        "pg_advisory_xact_lock",
        "grant execute on function public._reservar_analise_visual",
        "to service_role",
        "revoke all on table public._limites_analise_visual",
    ], "limite de custo")
    exigir(app, [
        'req.setValue(chave, forHTTPHeaderField: "apikey")',
        'url.appendingPathComponent("functions/v1/analisar-peca")',
        'dados.base64EncodedString()',
        '"target_hint"',
    ], "cliente iOS")
    assert "OPENAI_API_KEY" not in app, "chave da OpenAI apareceu no binário"
    print("Edge Luna: auth, privacidade, contrato e limite de custo presentes")


if __name__ == "__main__":
    main()
