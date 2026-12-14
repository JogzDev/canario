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
let args = CommandLine.arguments
guard args.count == 4, ["simples", "revisao"].contains(args[3]), SystemLanguageModel.default.isAvailable else {
    print("Requer modelo local disponível. Uso: foco locais.json saida.jsonl simples|revisao")
    exit(2)
}
let revisar = args[3] == "revisao"
let fotos = try JSONDecoder().decode([Entrada].self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
let saida = URL(fileURLWithPath: args[2])
try Data().write(to: saida, options: .withoutOverwriting)
let arquivo = try FileHandle(forWritingTo: saida)
defer { try? arquivo.close() }
for foto in fotos {
    let inicio = Date()
    var resposta: Resposta?
    var erro: String?
    do {
        let sessao = LanguageModelSession(model: SystemLanguageModel.default, instructions: instrucoes)
        let r = try await sessao.respond(
            to: Prompt { "Classify the garment."; Attachment(imageURL: URL(fileURLWithPath: foto.arquivo)) },
            schema: esquema, options: GenerationOptions(samplingMode: .greedy))
        let leitura = try JSONDecoder().decode(Escolha.self, from: Data(r.content.jsonString.utf8))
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
    } catch {
        erro = String(describing: type(of: error))
    }
    let linha = Linha(id: foto.id, modelo: revisar ? "apple-foco-v2" : "apple-foco-v1",
                      segundos: Date().timeIntervalSince(inicio), resposta: resposta, erro: erro)
    try arquivo.write(contentsOf: JSONEncoder().encode(linha) + Data([10]))
}
