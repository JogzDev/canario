import CryptoKit
import Foundation

/// A chave é local. Nem a imagem, nem a dica, nem um identificador da
/// pessoa vão para o arquivo. O servidor só recebe o pedido de versão.
struct ChaveDaFoto: Hashable, Sendable {
    let valor: String

    init(dados: Data, alvo: String?, termos: [Termo], destino: URL) throws {
        let codificador = JSONEncoder()
        codificador.outputFormatting = [.sortedKeys]
        let taxonomia = try codificador.encode(termos.sorted { $0.id < $1.id })
        // Componentes com tamanho fixo. Não concatenar campos de texto livres.
        var hash = SHA256()
        for parte in [dados, Data((alvo ?? "").utf8), taxonomia, Data(destino.absoluteString.utf8)] {
            hash.update(data: Data(SHA256.hash(data: parte)))
        }
        valor = hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

struct ResultadoDaFoto: Codable, Sendable {
    let analise: AnaliseVisualRemota
    let contrato: String?

    static func versaoValida(_ valor: String) -> Bool {
        valor.utf8.count == 64 && valor.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    func reutilizavel(em termos: [Termo]) -> Bool {
        guard let contrato, Self.versaoValida(contrato),
              !analise.alvoAmbiguo, !analise.model.isEmpty, !analise.promptVersion.isEmpty,
              !analise.colors.isEmpty, !analise.decisionEvidence.isEmpty,
              ["clear", "partially_occluded", "multiple_garments_target_clear"].contains(analise.targetClarity)
        else { return false }
        return termos.contains { $0.dimensao == "categoria" && $0.id == analise.category }
    }
}

/// Compartilha uma única requisição entre telas. Os fatos de mercado não
/// sobrevivem ao pedido. Somente os atributos da foto podem ser reutilizados.
actor ReusoDaAnalise {
    static let compartilhado = ReusoDaAnalise(arquivo: FileManager.default
        .urls(for: .cachesDirectory, in: .userDomainMask).first?
        .appendingPathComponent("atributos-visuais-v1.json"))

    private struct Entrada: Codable {
        let data: Date
        let resultado: ResultadoDaFoto
    }
    private struct Arquivo: Codable {
        let espaco: Data
        let entradas: [String: Entrada]
    }
    private let arquivo: URL?
    private let agora: @Sendable () -> Date
    private var espaco: Data?
    private var entradas: [String: Entrada] = [:]
    private var fotos: [ChaveDaFoto: Task<AnaliseVisualRemota, Error>] = [:]
    private var leituras: [Data: Task<LeituraEspecifica, Error>] = [:]
    private var geracao = UUID()

    init(arquivo: URL? = nil, agora: @escaping @Sendable () -> Date = { Date() }) {
        self.arquivo = arquivo
        self.agora = agora
    }

    func usarEspacoDoUsuario(_ id: UUID?) {
        let novo = id.map { Data(SHA256.hash(data: Data($0.uuidString.utf8))) }
        guard novo == nil || novo != espaco else { return }
        cancelarPedidos()
        entradas.removeAll()
        espaco = novo
        guard let arquivo else { return }
        guard let novo, let bytes = try? Data(contentsOf: arquivo),
              let anterior = try? JSONDecoder().decode(Arquivo.self, from: bytes),
              anterior.espaco == novo else {
            try? FileManager.default.removeItem(at: arquivo)
            return
        }
        entradas = anterior.entradas
        podar()
    }

    func limpar() {
        cancelarPedidos()
        entradas.removeAll()
        if let arquivo { try? FileManager.default.removeItem(at: arquivo) }
    }

    private func cancelarPedidos() {
        geracao = UUID()
        for tarefa in fotos.values { tarefa.cancel() }
        for tarefa in leituras.values { tarefa.cancel() }
        fotos.removeAll()
        leituras.removeAll()
    }

    private func podar(salvar: Bool = true) {
        let instante = agora()
        let antes = entradas.count
        entradas = entradas.filter { (0..<(7 * 86400.0)).contains(instante.timeIntervalSince($0.value.data)) }
        while entradas.count > 64, let antiga = entradas.min(by: { $0.value.data < $1.value.data }) {
            entradas.removeValue(forKey: antiga.key)
        }
        if salvar && entradas.count != antes { persistir() }
    }

    private func persistir() {
        // Convidados usam somente a memória da sessão. Caches não é sincronizado.
        guard let arquivo, let espaco else { return }
        do {
            let bytes = try JSONEncoder().encode(Arquivo(espaco: espaco, entradas: entradas))
            #if os(iOS)
            try bytes.write(to: arquivo, options: [.atomic, .completeFileProtection])
            #else
            try bytes.write(to: arquivo, options: .atomic)
            #endif
        } catch {
            try? FileManager.default.removeItem(at: arquivo)
        }
    }

    func foto(_ chave: ChaveDaFoto, termos: [Termo],
              conferir: @escaping @Sendable (String) async throws -> Bool,
              enviar: @escaping @Sendable () async throws -> ResultadoDaFoto) async throws -> AnaliseVisualRemota {
        try Task.checkCancellation()
        let inicio = geracao
        let tarefa: Task<AnaliseVisualRemota, Error>
        if let emCurso = fotos[chave] {
            tarefa = emCurso
        } else {
            tarefa = Task {
                defer { if inicio == geracao { fotos[chave] = nil } }
                try Task.checkCancellation()
                podar()
                if let salva = entradas[chave.valor], salva.resultado.reutilizavel(em: termos),
                   let versao = salva.resultado.contrato, try await conferir(versao) {
                    try Task.checkCancellation()
                    return salva.resultado.analise
                }
                try Task.checkCancellation()
                if entradas.removeValue(forKey: chave.valor) != nil { persistir() }
                let nova = try await enviar()
                try Task.checkCancellation()
                if nova.reutilizavel(em: termos) {
                    entradas[chave.valor] = Entrada(data: agora(), resultado: nova)
                    podar(salvar: false)
                    persistir()
                }
                return nova.analise
            }
            fotos[chave] = tarefa
        }
        let resultado = try await tarefa.value
        try Task.checkCancellation()
        guard geracao == inicio else { throw CancellationError() }
        return resultado
    }

    func leitura(_ corpo: Data, enviar: @escaping @Sendable () async throws -> LeituraEspecifica)
        async throws -> LeituraEspecifica {
        try Task.checkCancellation()
        let chave = Data(SHA256.hash(data: corpo))
        let inicio = geracao
        let tarefa: Task<LeituraEspecifica, Error>
        if let emCurso = leituras[chave] {
            tarefa = emCurso
        } else {
            tarefa = Task {
                defer { if inicio == geracao { leituras[chave] = nil } }
                try Task.checkCancellation()
                return try await enviar()
            }
            leituras[chave] = tarefa
        }
        let resultado = try await tarefa.value
        try Task.checkCancellation()
        guard geracao == inicio else { throw CancellationError() }
        return resultado
    }
}
