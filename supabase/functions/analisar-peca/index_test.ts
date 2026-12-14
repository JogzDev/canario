import { consultaDeVersao, respostaVisual, versaoVisual } from "./index.ts";

function exigir(valor: boolean) {
  if (!valor) throw new Error("Contrato de reuso visual inválido");
}

const rota = "https://teste.invalid/analisar-peca";
const foto = JSON.stringify({
  target_clarity: "clear", garment_structure: "one_piece_no_separate_legs",
  decision_evidence: ["hem"], pattern: "liso", fabrics: [], length: "midi",
  silhouette: "not_visible", waist: "not_visible", aesthetics: [], colors: ["verde"],
  additional_visual_attributes: [], contrato: "injetado",
});

Deno.test("consulta sem rede, sem credenciais do modelo e sem expor atributos", async () => {
  const r = await consultaDeVersao(new Request(rota + "?contrato=1"));
  exigir(r.status === 200 && r.headers.get("cache-control") === "no-store");
  const dados = await r.json();
  exigir(Object.keys(dados).join() === "contrato" && /^[a-f0-9]{64}$/.test(dados.contrato));
  exigir(dados.contrato === await versaoVisual());
  exigir(await versaoVisual("v1") !== await versaoVisual("v2"));
});

Deno.test("métodos e consultas desconhecidos seguem fechados", async () => {
  exigir((await consultaDeVersao(new Request(rota))).status === 405);
  exigir((await consultaDeVersao(new Request(rota + "?contrato=1", { method: "PUT" }))).status === 405);
});

Deno.test("somente o principal oferece reuso, com o mesmo contrato do GET", async () => {
  const principal = await (await respostaVisual(foto, "gpt-5.6-luna")).json();
  const reserva = await (await respostaVisual(foto, "gpt-6-sol")).json();
  exigir(principal.contrato === await versaoVisual() && !("contrato" in reserva));
  exigir(principal.category === "vestido" && reserva.category === principal.category);
  let rejeitou = false;
  try { await respostaVisual("{}", "gpt-5.6-luna"); } catch { rejeitou = true; }
  exigir(rejeitou);
});
