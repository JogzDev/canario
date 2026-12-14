// Experimento local, fora do app. Requer macOS 27 e modelo disponível.
// Usa só os pixels da foto. Não lê o gabarito, não envia dados e não tem
// alternativa na nuvem. Mede primeiro os quatro campos que têm gabarito.
import Foundation
import FoundationModels

struct Entrada: Decodable { let id: String; let arquivo: String }
struct Linha: Encodable {
    let id: String
    let modelo: String
    let segundos: Double
    let resposta: Resposta?
    let erro: String?
    // A partir da v4, para medir o efeito do desempate sem repetir a inferência.
    var barraAnterior: String?
    var conferiuBarra: Bool?
    var estampaAnterior: String?
    var conferiuEstampa: Bool?
}
struct Resposta: Encodable {
    let garment_structure: String
    let pattern: String
    let colors: [String]
    let length: String
}
struct Escolha: Decodable {
    let item, pattern, color, length: String
}

let categorias = [
    "dress": "one_piece_no_separate_legs", "jumpsuit": "one_piece_with_separate_legs",
    "skirt": "lower_continuous_panel", "shorts": "lower_two_legs_short",
    "pants": "lower_two_legs_long", "button_down_shirt": "upper_shirt_construction",
    "jacket_or_coat": "upper_outer_layer", "top": "upper_other",
    "unclear": "target_not_determinable",
]
let estampas = [
    "solid": "liso", "floral": "floral", "stripes": "listra", "animal_print": "animal_print",
    "plaid": "xadrez", "geometric": "geometrica", "other_print": "conversacional",
    "unclear": "not_visible",
]
let cores = [
    "black": "preto", "white_or_cream": "branco_cru", "gray": "cinza", "blue": "azul",
    "green": "verde", "purple": "lilas_roxo", "red_or_pink": "vermelho_rosa",
    "yellow_or_orange": "amarelo_laranja", "brown_or_tan": "terrosos",
    "other": "outras_cores", "unclear": "not_visible",
]
let comprimentos = ["short": "curto", "midi": "midi", "long": "longo", "unclear": "not_visible"]

func escolha(_ nome: String, _ opcoes: [String: String]) -> DynamicGenerationSchema {
    DynamicGenerationSchema(name: nome, anyOf: opcoes.keys.sorted())
}
let raiz = DynamicGenerationSchema(name: "garment", properties: [
    .init(name: "item", schema: escolha("kind", categorias)),
    .init(name: "pattern", schema: escolha("print", estampas)),
    .init(name: "color", schema: escolha("primaryColor", cores)),
    .init(name: "length", schema: escolha("hem", comprimentos)),
])
let esquema = try GenerationSchema(root: raiz, dependencies: [])
let instrucoes = """
Choose the single most prominent garment in the image. Prefer a complete, centered
garment over a cropped one. If two dominate equally, return unclear. Ignore skin,
hair, shoes, props and background. A dress is continuous from torso to skirt.
A jumpsuit must visibly connect torso and pant legs. Pants extend below the knee.
Shorts have two leg openings above the knee. A skirt has one continuous panel.
A button_down_shirt has both a shirt collar and a placket. Tees, sweaters, hoodies
and other pullovers are tops. Outerwear includes coats, jackets and blazers.
Describe only that item. Give its largest visible color and main print.
For lower garments and dresses choose short above the knee, midi near the knee
or calf, long at the ankle. Otherwise choose unclear. Do not guess hidden details.
"""
// Segunda sessão local opcional, independente da primeira. O foco é a
// superfície do alvo identificado, com vocabulário sobre a posição da barra.
struct Detalhes: Decodable {
    let printType, hem: String
}
let barras = ["above_knee": "curto", "knee_to_calf": "midi",
              "ankle_or_floor": "longo", "not_applicable": "not_visible"]
let esquemaDetalhes = try GenerationSchema(root: DynamicGenerationSchema(name: "details", properties: [
    .init(name: "printType", schema: escolha("surface", estampas)),
    .init(name: "hem", schema: escolha("position", barras)),
]), dependencies: [])
let instrucaoDetalhes = """
Look only at the requested item. Decide if there is a distinct printed or woven
motif covering the fabric. Otherwise select solid. Pleats, seams, pockets,
wrinkles, buttons, trim, logos, lighting and texture do not count as prints.
Use other_print only for actual graphics. If obscured select unclear.
Where would the bottom edge of this garment sit on the body? Estimate from
its waist-to-hem proportions if laid flat. Ignore sleeves. For shirts, tops,
jackets or an invisible bottom edge, answer not_applicable.
"""

// A descrição curta é um passo interno. Ela não sai da sessão e não entra
// no arquivo de respostas. A segunda sessão conhece só o nome da peça.
private struct Peca: Decodable {
    let item, color, hem, pattern: String
}
private struct Tecido: Decodable {
    let surface, design: String
    let hem: String?
}

private func escolhas(_ nome: String, _ opcoes: [String]) -> DynamicGenerationSchema {
    DynamicGenerationSchema(name: nome, anyOf: opcoes)
}

private func analisar<T: Decodable>(
    _ foto: Entrada, instrucoes: String,
    pedido: String, raiz: DynamicGenerationSchema
) async throws -> T {
    let esquema = try GenerationSchema(root: raiz, dependencies: [])
    let sessao = LanguageModelSession(model: SystemLanguageModel.default, instructions: instrucoes)
    let r = try await sessao.respond(
        to: Prompt {
            pedido
            Attachment(imageURL: URL(fileURLWithPath: foto.arquivo))
        },
        schema: esquema, options: GenerationOptions(samplingMode: .greedy))
    return try JSONDecoder().decode(T.self, from: Data(r.content.jsonString.utf8))
}

private func identificar(_ foto: Entrada) async throws -> Peca {
    let instrucoes = """
        Identify one main item of clothing. Prefer a centered garment visible from top to hem,
        occupying the most space. A waist seam in one piece is not a separate top. A visible top
        edge overlapping a waistband means two garments. A skirt is a continuous panel.
        Only call it shorts if you see two separate short legs with a crotch. Pullovers and
        hoodies are tops, not jackets. A shirt has a placket and collar. Blazers are jackets.
        Ignore skin, accessories, other garments and the background.
        Describe the main garment briefly with length, color, pattern and type. If there is no
        clear target, choose uncertain. Folds, knit texture, buttons, trim, fading, lace and logos
        are not prints. Polka dots are geometric. Checks have crossing lines.
        Length is above the knee for mini and shorts, knee to calf for midi, ankle to floor for
        maxi and full trousers. Ignore sleeves. Use hidden when inapplicable or cropped out.
        """
    let raiz = DynamicGenerationSchema(
        name: "clothing",
        properties: [
            .init(
                name: "caption", description: "A brief description of the main item only, up to eight words",
                schema: DynamicGenerationSchema(type: String.self)),
            .init(
                name: "item",
                schema: escolhas(
                    "kind",
                    [
                        "dress", "jumpsuit", "skirt", "pants", "shorts", "button_down_shirt",
                        "jacket_or_coat", "top", "unclear",
                    ])),
            .init(
                name: "color",
                schema: escolhas(
                    "primaryColor",
                    [
                        "black", "white_or_cream", "gray", "blue", "green", "purple", "red_or_pink",
                        "yellow_or_orange", "brown_or_tan", "other", "unclear",
                    ].sorted())),
            .init(name: "hem", schema: escolhas("length", ["short", "midi", "long", "hidden"])),
            .init(
                name: "pattern",
                schema: escolhas(
                    "print",
                    [
                        "solid", "stripes", "checks", "floral", "animal_print", "geometric", "pictures",
                        "unclear",
                    ])),
        ])
    let pedido = "Which garment is shown? Classify its features."
    return try await analisar(foto, instrucoes: instrucoes, pedido: pedido, raiz: raiz)
}

private func conferirTecido(_ foto: Entrada, tipo: String) async throws -> Tecido {
    let item = tipo.replacingOccurrences(of: "_", with: " ")
    let instrucoes = """
        Examine only the fabric of the requested garment. Ignore the background and the other clothes.
        First look for clear recurring motifs across the material. Plain or textured fabric, faded
        denim, tailoring lines, folds, ribbing, knit texture, lace, trim, buttons and small logos
        count as plain. Label only visible repeated prints. Parallel lines are stripes. Crossing
        stripes are checks. Dots or repeated shapes are geometric. Pictures are graphics.
        Judge the bottom hem of the garment, ignoring the sleeve length. A mini ends above
        the knee, a midi near the knee or mid-calf, a maxi at the ankle or floor. Estimate
        from proportions if on a hanger. Do not assert length if cropped out of frame.
        """
    var campos: [DynamicGenerationSchema.Property] = [
        .init(
            name: "surface", description: "Is there a distinct print covering the garment fabric?",
            schema: escolhas("fabric", ["plain", "patterned", "cannot_see"])),
        .init(
            name: "design", description: "Choose none for an unprinted fabric.",
            schema: escolhas(
                "motif",
                [
                    "none", "flowers", "checks", "dots_or_geometric", "stripes", "animal_print",
                    "repeated_graphics", "uncertain",
                ])),
    ]
    let opcoes: [String]
    switch tipo {
    case "dress", "skirt": opcoes = ["mini", "midi", "maxi", "hidden"]
    case "pants", "jumpsuit": opcoes = ["full_length", "mid_calf", "hidden"]
    case "shorts": opcoes = ["above_knee", "hidden"]
    default: opcoes = []
    }
    if !opcoes.isEmpty {
        campos.append(
            .init(
                name: "hem", description: "Length of the requested item", schema: escolhas("hemline", opcoes))
        )
    }
    let raiz = DynamicGenerationSchema(name: "garmentDetails", properties: campos)
    let pedido = "Is the " + item + " plain or patterned? Check only this piece."
    return try await analisar(foto, instrucoes: instrucoes, pedido: pedido, raiz: raiz)
}

private struct Cobertura: Decodable {
    let motif: String
}

// Uma terceira leitura só é necessária quando há indício de estampa.
// As alternativas de barra seguem no esquema para manter o contexto da peça,
// mas para o comprimento só vale a pergunta específica da etapa anterior.
private func conferirCobertura(_ foto: Entrada, tipo: String) async throws -> Cobertura {
    let item = tipo.replacingOccurrences(of: "_", with: " ")
    let instrucoes = """
        You are inspecting ONE requested garment. Ignore other layers, accessories and scenery.
        What covers most of its fabric? Describe a print only if the same motif is clearly visible
        in several places. If there is no all-over print select plain, even with a logo, text in
        one place, a patch, buttons, side trim, a belt, lace, texture, ribs, distressing or pleats.
        Straight parallel bands are stripes. Lines crossing in both directions are checks.
        Polka dots, diamonds and repeated abstract shapes are geometric. Animal print means
        spotted fur or zebra stripes. Illustrated objects or creatures are graphics.
        Estimate the bottom edge of the requested item. For a flat garment use proportions of
        the skirt or legs relative to its width. If the bottom edge is outside the frame or
        obscured, mark it hidden. Do not use the length of sleeves.
        """
    var campos: [DynamicGenerationSchema.Property] = [
        .init(
            name: "motif",
            description: "Main pattern on this garment only. Plain if no clear repeated print.",
            schema: escolhas(
                "fabric",
                ["plain", "stripes", "checks", "floral", "geometric", "animal_print", "graphics", "unclear"]))
    ]
    let opcoes: [String]
    switch tipo {
    case "dress", "skirt": opcoes = ["short", "midi", "maxi", "hidden"]
    case "pants", "jumpsuit": opcoes = ["long", "capri", "hidden"]
    case "shorts": opcoes = ["short", "hidden"]
    default: opcoes = []
    }
    if !opcoes.isEmpty {
        campos.append(
            .init(
                name: "hem",
                description:
                    "Short ends above the knee, midi near the knee or mid-calf, maxi or long at ankle or floor. Capri pants end near the calf.",
                schema: escolhas("hemline", opcoes)))
    }
    let raiz = DynamicGenerationSchema(name: "details", properties: campos)
    let pedido = "Inspect the " + item + ". Ignore everything else."
    return try await analisar(foto, instrucoes: instrucoes, pedido: pedido, raiz: raiz)
}

private func estampaDaPeca(_ foto: Entrada, _ peca: Peca, _ detalhe: Tecido) async throws -> String {
    let inicial = [
        "solid": "liso", "stripes": "listra", "checks": "xadrez", "floral": "floral",
        "animal_print": "animal_print", "geometric": "geometrica", "pictures": "conversacional",
    ]
    let motivos = [
        "flowers": "floral", "checks": "xadrez", "dots_or_geometric": "geometrica",
        "stripes": "listra", "animal_print": "animal_print", "repeated_graphics": "conversacional",
    ]
    let sugestao = inicial[peca.pattern]
    let motivo = motivos[detalhe.design]
    if detalhe.surface == "cannot_see" { return "not_visible" }
    // Se a leitura de superfície diz liso, só reabrir a decisão quando
    // as duas classificações independentes indicam o mesmo motivo.
    let lisa = detalhe.surface == "plain"
    if lisa && (motivo == nil || motivo != sugestao) { return "liso" }
    let cobertura = try await conferirCobertura(foto, tipo: peca.item)
    let confirmados = [
        "plain": "liso", "stripes": "listra", "checks": "xadrez",
        "floral": "floral", "geometric": "geometrica", "animal_print": "animal_print",
        "graphics": "conversacional",
    ]
    guard let padrao = confirmados[cobertura.motif] else { return "not_visible" }
    if lisa { return motivo == padrao ? padrao : "liso" }
    // Estampa figurativa genérica aceita o tipo mais específico reconhecido na primeira leitura.
    if padrao == "conversacional", let sugestao, sugestao != "liso" { return sugestao }
    return padrao
}

private func barraDaPeca(_ peca: Peca, _ detalhe: Tecido) -> String {
    guard let hem = detalhe.hem, hem != "hidden" else { return "not_visible" }
    switch peca.item {
    case "dress", "skirt":
        return ["mini": "curto", "midi": "midi", "maxi": "longo"][hem] ?? "not_visible"
    case "pants", "jumpsuit":
        if peca.hem == "long" || hem == "full_length" { return "longo" }
        return hem == "mid_calf" ? "midi" : "not_visible"
    case "shorts":
        return hem == "above_knee" ? "curto" : "not_visible"
    default:
        return "not_visible"
    }
}

private func primeiraLeitura(_ foto: Entrada) async throws -> Escolha {
    let sessao = LanguageModelSession(model: SystemLanguageModel.default, instructions: instrucoes)
    let r = try await sessao.respond(
        to: Prompt { "Classify the garment."; Attachment(imageURL: URL(fileURLWithPath: foto.arquivo)) },
        schema: esquema, options: GenerationOptions(samplingMode: .greedy))
    return try JSONDecoder().decode(Escolha.self, from: Data(r.content.jsonString.utf8))
}

// Quando a leitura de conjunto e a da barra discordam, uma sessão
// independente pode confirmar a primeira. Só vale para a mesma peça.
// Um comprimento oculto nunca é preenchido pelo desempate.
private func resolverBarra(_ foto: Entrada, peca: Peca, barra: String) async throws -> (String, Bool) {
    guard ["dress", "skirt"].contains(peca.item), barra != "not_visible",
          let inteira = comprimentos[peca.hem], inteira != "not_visible", inteira != barra
    else { return (barra, false) }
    let outra = try await primeiraLeitura(foto)
    if outra.item == peca.item && comprimentos[outra.length] == inteira {
        return (inteira, true)
    }
    return (barra, true)
}

private func conferirAtributos(_ foto: Entrada, consenso: Bool) async throws -> (Resposta, String, Bool) {
    let peca = try await identificar(foto)
    guard let categoria = categorias[peca.item], let cor = cores[peca.color]
    else { throw CocoaError(.coderInvalidValue) }
    guard peca.item != "unclear" else {
        let vazia = Resposta(garment_structure: categoria, pattern: "not_visible", colors: [], length: "not_visible")
        return (vazia, vazia.length, false)
    }
    let detalhe = try await conferirTecido(foto, tipo: peca.item)
    let estampa = try await estampaDaPeca(foto, peca, detalhe)
    let barra = barraDaPeca(peca, detalhe)
    let (final, conferiu) = consenso ? try await resolverBarra(foto, peca: peca, barra: barra) : (barra, false)
    let resposta = Resposta(garment_structure: categoria, pattern: estampa,
                            colors: cor == "not_visible" ? [] : [cor], length: final)
    return (resposta, barra, conferiu)
}

private struct Alternativa: Decodable {
    let surface: String
}

// Uma classificação específica da primeira versão merece uma segunda
// conferência quando o restante da análise diz liso. "Outros" não é um
// desenho específico. Na dúvida, preservar a leitura da superfície.
private func testarMotivo(_ foto: Entrada, tipo: String, padrao: String) async throws -> Bool {
    let instrucoes = """
    Test the two alternatives fairly for ONE garment in the photo. Choose a patterned
    surface only with clear evidence of recognizable recurring motifs across the fabric.
    Do not count shadows, creases, pleats, fibers, buttons, logos, seams, trim, or prints
    on a different garment. If the design cannot be seen clearly, select unclear.
    """
    let raiz = DynamicGenerationSchema(name: "fabricCheck", properties: [
        .init(name: "surface", schema: escolhas("fabric", ["plain", padrao, "unclear"]))
    ])
    let pedido = "Look just at the " + tipo + ". Which surface describes most of it?"
    let leitura: Alternativa = try await analisar(foto, instrucoes: instrucoes, pedido: pedido, raiz: raiz)
    return leitura.surface == padrao
}

private func conciliar(_ foto: Entrada, _ atual: Resposta) async throws -> (Resposta, Bool, Bool) {
    let temBarra = ["one_piece_no_separate_legs", "lower_continuous_panel"].contains(atual.garment_structure)
        && atual.length != "not_visible"
    guard temBarra || atual.pattern == "liso" else { return (atual, false, false) }
    let primeira = try await primeiraLeitura(foto)
    guard categorias[primeira.item] == atual.garment_structure else { return (atual, false, false) }
    var barra = atual.length
    if temBarra, let medida = comprimentos[primeira.length], medida != "not_visible" {
        barra = medida
    }
    var estampa = atual.pattern
    var conferiu = false
    let motivos = ["stripes": "striped", "plaid": "plaid",
                   "geometric": "geometric", "floral": "floral", "animal_print": "animal print"]
    if estampa == "liso", let motivo = motivos[primeira.pattern], let id = estampas[primeira.pattern] {
        conferiu = true
        let tipo = primeira.item.replacingOccurrences(of: "_", with: " ")
        if try await testarMotivo(foto, tipo: tipo, padrao: motivo) { estampa = id }
    }
    return (Resposta(garment_structure: atual.garment_structure, pattern: estampa,
                     colors: atual.colors, length: barra), temBarra, conferiu)
}

let args = CommandLine.arguments
guard args.count == 4, ["simples", "revisao", "conferencia", "consenso", "conciliar"].contains(args[3]), SystemLanguageModel.default.isAvailable else {
    print("Requer modelo local disponível. Uso: foco locais.json saida.jsonl simples|revisao|conferencia|consenso|conciliar")
    exit(2)
}
let revisar = args[3] == "revisao"
let conferir = args[3] == "conferencia"
let consenso = args[3] == "consenso"
let combinado = args[3] == "conciliar"
let modelo: String
if combinado { modelo = "apple-foco-v5" }
else if consenso { modelo = "apple-foco-v4" }
else if conferir { modelo = "apple-foco-v3" }
else if revisar { modelo = "apple-foco-v2" }
else { modelo = "apple-foco-v1" }
let fotos = try JSONDecoder().decode([Entrada].self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
let saida = URL(fileURLWithPath: args[2])
try Data().write(to: saida, options: .withoutOverwriting)
let arquivo = try FileHandle(forWritingTo: saida)
defer { try? arquivo.close() }
for foto in fotos {
    let inicio = Date()
    var resposta: Resposta?
    var erro: String?
    var anterior: String?
    var conferiu: Bool?
    var estampaAnterior: String?
    var conferiuEstampa: Bool?
    do {
        if conferir || consenso || combinado {
            let (analise, barra, consultou) = try await conferirAtributos(foto, consenso: consenso)
            resposta = analise
            if combinado {
                let (final, mediu, comparou) = try await conciliar(foto, analise)
                anterior = barra
                conferiu = mediu
                estampaAnterior = analise.pattern
                conferiuEstampa = comparou
                resposta = final
            } else if consenso {
                anterior = barra
                conferiu = consultou
            }
        } else {
            let leitura = try await primeiraLeitura(foto)
            guard let item = categorias[leitura.item], let cor = cores[leitura.color],
                  let estampa = estampas[leitura.pattern], let comprimento = comprimentos[leitura.length]
            else { throw CocoaError(.coderInvalidValue) }
            let incerto = leitura.item == "unclear"
            var padrao = estampa
            var barra = comprimento
            if revisar && !incerto {
                let detalhe = LanguageModelSession(model: SystemLanguageModel.default, instructions: instrucaoDetalhes)
                let pedido = "Describe the " + leitura.item
                let d = try await detalhe.respond(
                    to: Prompt { pedido; Attachment(imageURL: URL(fileURLWithPath: foto.arquivo)) },
                    schema: esquemaDetalhes, options: GenerationOptions(samplingMode: .greedy))
                let v = try JSONDecoder().decode(Detalhes.self, from: Data(d.content.jsonString.utf8))
                guard let novaEstampa = estampas[v.printType], let posicao = barras[v.hem]
                else { throw CocoaError(.coderInvalidValue) }
                padrao = novaEstampa
                barra = posicao
            }
            resposta = Resposta(garment_structure: item, pattern: incerto ? "not_visible" : padrao,
                                colors: incerto || cor == "not_visible" ? [] : [cor],
                                length: incerto ? "not_visible" : barra)
        }
    } catch {
        erro = String(describing: type(of: error))
    }
    let linha = Linha(id: foto.id, modelo: modelo,
                      segundos: Date().timeIntervalSince(inicio), resposta: resposta, erro: erro,
                      barraAnterior: anterior, conferiuBarra: conferiu,
                      estampaAnterior: estampaAnterior, conferiuEstampa: conferiuEstampa)
    try arquivo.write(contentsOf: JSONEncoder().encode(linha) + Data([10]))
}
