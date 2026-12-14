import Foundation
import XCTest
@testable import CanarioLogica

private final class ProtocoloHTTPFalso: URLProtocol {
    static var responder: ((URLRequest) throws -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            guard let responder = Self.responder else {
                throw URLError(.unknown)
            }
            let (codigo, dados) = try responder(request)
            let resposta = HTTPURLResponse(
                url: request.url!, statusCode: codigo,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: resposta,
                                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: dados)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func corpoDaRequisicao(_ pedido: URLRequest) -> Data {
    if let dados = pedido.httpBody { return dados }
    guard let fluxo = pedido.httpBodyStream else { return Data() }
    fluxo.open()
    defer { fluxo.close() }
    var dados = Data()
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 1024)
    defer { buffer.deallocate() }
    while fluxo.hasBytesAvailable {
        let lidos = fluxo.read(buffer, maxLength: 1024)
        if lidos <= 0 { break }
        dados.append(buffer, count: lidos)
    }
    return dados
}

final class SupabaseRedeTests: XCTestCase {
    private struct Linha: Decodable, Equatable {
        let id: Int
        let nome: String
    }

    private func cliente() -> Supabase {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ProtocoloHTTPFalso.self]
        return Supabase(
            url: URL(string: "https://projeto.supabase.co")!,
            chave: "publicavel-teste",
            sessao: URLSession(configuration: cfg),
            esperaEntreTentativas: 0)
    }

    override func tearDown() {
        ProtocoloHTTPFalso.responder = nil
        super.tearDown()
    }

    func testEndpointExigeHTTPSMesmoQuandoConfiguracaoTrazEsquema() {
        XCTAssertEqual(Supabase.endpointSeguro("projeto.supabase.co").absoluteString,
                       "https://projeto.supabase.co")
        XCTAssertEqual(Supabase.endpointSeguro("https://projeto.supabase.co").host,
                       "projeto.supabase.co")
        XCTAssertEqual(Supabase.endpointSeguro("http://projeto.supabase.co").host,
                       "invalido.invalido")
    }

    func testBuscarMontaGETAutenticadoECodificaQuery() async throws {
        ProtocoloHTTPFalso.responder = { pedido in
            XCTAssertEqual(pedido.httpMethod, "GET")
            XCTAssertEqual(pedido.value(forHTTPHeaderField: "apikey"),
                           "publicavel-teste")
            XCTAssertEqual(pedido.value(forHTTPHeaderField: "Authorization"),
                           "Bearer publicavel-teste")
            XCTAssertEqual(pedido.value(forHTTPHeaderField: "Accept"),
                           "application/json")
            XCTAssertEqual(pedido.url?.path, "/rest/v1/itens")
            XCTAssertTrue(pedido.url?.absoluteString.contains("nome=eq.vestido%20midi") == true)
            return (200, Data(#"[{"id":7,"nome":"Midi"}]"#.utf8))
        }

        let linhas: [Linha] = try await cliente().buscar(
            "itens", "select=*&nome=eq.vestido midi")
        XCTAssertEqual(linhas, [Linha(id: 7, nome: "Midi")])
    }

    func testCincoXXRecebeUmaSegundaChance() async throws {
        var chamadas = 0
        ProtocoloHTTPFalso.responder = { _ in
            chamadas += 1
            if chamadas == 1 { return (503, Data(#"{"error":"temporario"}"#.utf8)) }
            return (200, Data(#"[{"id":8,"nome":"Voltou"}]"#.utf8))
        }

        let linhas: [Linha] = try await cliente().buscar("itens", "select=*")
        XCTAssertEqual(chamadas, 2)
        XCTAssertEqual(linhas.first?.nome, "Voltou")
    }

    func testQuatroXXNaoRepeteEPreservaCorpo() async {
        var chamadas = 0
        ProtocoloHTTPFalso.responder = { _ in
            chamadas += 1
            return (401, Data(#"{"error":"negado"}"#.utf8))
        }

        do {
            let _: [Linha] = try await cliente().buscar("itens", "select=*")
            XCTFail("401 deveria falhar")
        } catch Supabase.Falha.resposta(let codigo, let corpo) {
            XCTAssertEqual(codigo, 401)
            XCTAssertTrue(corpo.contains("negado"))
        } catch {
            XCTFail("erro inesperado: \(error)")
        }
        XCTAssertEqual(chamadas, 1)
    }

    func testRPCUsaPOSTJSONEMesmaAutenticacao() async throws {
        ProtocoloHTTPFalso.responder = { pedido in
            XCTAssertEqual(pedido.httpMethod, "POST")
            XCTAssertEqual(pedido.url?.path, "/rest/v1/rpc/resumir")
            XCTAssertEqual(pedido.value(forHTTPHeaderField: "Content-Type"),
                           "application/json")
            XCTAssertEqual(pedido.value(forHTTPHeaderField: "apikey"),
                           "publicavel-teste")
            let corpo = try JSONSerialization.jsonObject(with: corpoDaRequisicao(pedido))
                as? [String: Int]
            XCTAssertEqual(corpo, ["limite": 3])
            return (200, Data(#"{"id":9,"nome":"Resumo"}"#.utf8))
        }

        let linha: Linha = try await cliente().chamar("resumir", ["limite": 3])
        XCTAssertEqual(linha, Linha(id: 9, nome: "Resumo"))
    }

    func testRPCCanceladaContinuaSendoCancelamento() async {
        var chamadas = 0
        ProtocoloHTTPFalso.responder = { _ in
            chamadas += 1
            // Reproduz o erro que URLSession entrega quando a tarefa HTTP e
            // cancelada. Ele atravessa a sessao e `comUmaSegundaChance`; a
            // fronteira publica da RPC nao pode embrulha-lo em `Falha.rede`.
            throw URLError(.cancelled)
        }

        do {
            let _: Linha = try await cliente().chamar("resumir", ["limite": 3])
            XCTFail("uma RPC cancelada deveria interromper o fluxo")
        } catch is CancellationError {
            // Contrato esperado: a tela consegue calar o cancelamento.
        } catch {
            XCTFail("cancelamento foi transformado em falha: \(error)")
        }
        XCTAssertEqual(chamadas, 1, "cancelamento nao pode receber retry")
    }
}

extension SupabaseRedeTests {
    private var jpeg: Data { Data([255, 216, 255]) + Data(repeating: 123, count: 1050) }
    private var vestido: Termo {
        Termo(id: "vestido", rotulo: "Vestido", dimensao: "categoria", exclusiva: true,
              sinonimos: nil, semPernaBusca: nil, palavrasPt: nil, palavrasEn: nil)
    }
    private var versao: String { String(repeating: "a", count: 64) }

    private func respostaFoto(_ contrato: String?, alvo: String = "clear",
                              categoria: String = "vestido") -> Data {
        let versao = contrato.map { #","contrato":"\#($0)""# } ?? ""
        return Data("""
        {"target_clarity":"\(alvo)","garment_structure":"one_piece_no_separate_legs",
        "category":"\(categoria)","decision_evidence":["hem"],"pattern":"liso",
        "fabrics":[],"length":"midi","silhouette":"not_visible","waist":"not_visible",
        "aesthetics":[],"colors":["verde"],"additional_visual_attributes":[],
        "model":"principal","prompt_version":"v11"\(versao)}
        """.utf8)
    }

    private func pastaTemporaria() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func clienteVisual(_ pasta: URL, _ reuso: ReusoDaAnalise,
                               preferencia: PreferenciasDaAnaliseVisual? = nil) async -> Supabase {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ProtocoloHTTPFalso.self]
        let pref = preferencia ?? PreferenciasDaAnaliseVisual(arquivo: pasta.appendingPathComponent("pref"), reuso: reuso)
        await pref.definir(.nuvem)
        return Supabase(url: URL(string: "https://teste.invalid")!, chave: "publicavel-teste",
                        sessao: URLSession(configuration: cfg), esperaEntreTentativas: 0,
                        permiteAnalise: true, reuso: reuso,
                        registro: RegistroDeAnalises(arquivo: pasta.appendingPathComponent("contador")),
                        preferenciaVisual: pref)
    }

    func testFotoSimultaneaERepetidaUsaUmEnvioESoConfereVersao() async throws {
        let pasta = try pastaTemporaria()
        let arquivo = pasta.appendingPathComponent("atributos")
        let c = await clienteVisual(pasta, ReusoDaAnalise(arquivo: arquivo))
        let resposta = respostaFoto(versao)
        let versaoAtual = Data("{\"contrato\":\"\(versao)\"}".utf8)
        var metodos: [String] = []
        ProtocoloHTTPFalso.responder = { pedido in
            metodos.append(pedido.httpMethod!)
            if pedido.httpMethod == "GET" {
                XCTAssertEqual(pedido.url?.query, "contrato=1")
                XCTAssertTrue(corpoDaRequisicao(pedido).isEmpty)
                return (200, versaoAtual)
            }
            Thread.sleep(forTimeInterval: 0.08)
            return (200, resposta)
        }
        async let a = c.analisarPeca(jpeg, alvo: " vestido ", termos: [vestido])
        async let b = c.analisarPeca(jpeg, alvo: "vestido", termos: [vestido])
        let par = try await (a, b)
        XCTAssertEqual(par.0, par.1)
        let repetida = try await c.analisarPeca(jpeg, alvo: "vestido", termos: [vestido])
        XCTAssertEqual(par.0, repetida)
        XCTAssertEqual(metodos, ["POST", "GET"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: arquivo.path))
        let gravado = try Data(contentsOf: pasta.appendingPathComponent("contador"))
        XCTAssertEqual(try JSONDecoder().decode(AnalisesDeHoje.self, from: gravado).quantidade, 1)
    }

    func testFotoRecorteAlvoTaxonomiaEImplantacaoInvalidam() async throws {
        let c = await clienteVisual(try pastaTemporaria(), ReusoDaAnalise())
        let resposta = respostaFoto(versao)
        var metodos: [String] = []
        ProtocoloHTTPFalso.responder = { pedido in
            metodos.append(pedido.httpMethod!)
            if pedido.httpMethod == "GET" {
                return (200, Data("{\"contrato\":\"\(String(repeating: "b", count: 64))\"}".utf8))
            }
            return (200, resposta)
        }
        let termos = [vestido]
        let outra = Termo(id: "saia", rotulo: "Saia", dimensao: "categoria", exclusiva: true,
                          sinonimos: nil, semPernaBusca: nil, palavrasPt: nil, palavrasEn: nil)
        _ = try await c.analisarPeca(jpeg, termos: termos)
        _ = try await c.analisarPeca(jpeg + Data([0]), termos: termos)
        _ = try await c.analisarPeca(jpeg, alvo: "esquerda", termos: termos)
        _ = try await c.analisarPeca(jpeg, termos: [outra, vestido])
        _ = try await c.analisarPeca(jpeg, termos: [vestido, outra])
        XCTAssertEqual(metodos, ["POST", "POST", "POST", "POST", "GET", "POST"])
    }

    func testFotoNuncaReutilizaAmbiguidadeReservaOuCategoriaInvalida() async throws {
        let c = await clienteVisual(try pastaTemporaria(), ReusoDaAnalise())
        var respostas = [respostaFoto(versao, alvo: "ambiguous_target"), respostaFoto(nil),
                         respostaFoto("curta"), respostaFoto(versao, categoria: "inventada"), respostaFoto(versao)]
        ProtocoloHTTPFalso.responder = { pedido in
            XCTAssertEqual(pedido.httpMethod, "POST")
            return (200, respostas.removeFirst())
        }
        for _ in 0..<5 { _ = try await c.analisarPeca(jpeg, termos: [vestido]) }
        XCTAssertTrue(respostas.isEmpty)
    }

    func testFotoFalhaDeRedeOuServidorNaoRepetePost() async throws {
        let c = await clienteVisual(try pastaTemporaria(), ReusoDaAnalise())
        var chamadas = 0
        ProtocoloHTTPFalso.responder = { _ in
            chamadas += 1
            if chamadas == 1 { throw URLError(.networkConnectionLost) }
            return (503, Data())
        }
        for _ in 0..<2 {
            do {
                _ = try await c.analisarPeca(jpeg, termos: [vestido])
                XCTFail("Era esperada uma falha")
            } catch is Supabase.Falha {}
        }
        XCTAssertEqual(chamadas, 2)
    }

    func testFotoExpiraEmSeteDiasEIsolaContaESaida() async throws {
        let pasta = try pastaTemporaria()
        let arquivo = pasta.appendingPathComponent("atributos")
        let inicio = Date()
        let id = UUID()
        let resposta = respostaFoto(versao)
        let versaoAtual = Data("{\"contrato\":\"\(versao)\"}".utf8)
        var metodos: [String] = []
        ProtocoloHTTPFalso.responder = { pedido in
            metodos.append(pedido.httpMethod!)
            return (200, pedido.httpMethod == "GET" ? versaoAtual : resposta)
        }
        for dia in [0, 6, 7] {
            let cache = ReusoDaAnalise(arquivo: arquivo, agora: { inicio.addingTimeInterval(Double(dia * 86400)) })
            let c = await clienteVisual(pasta, cache)
            await cache.usarEspacoDoUsuario(id)
            _ = try await c.analisarPeca(jpeg, alvo: "minha dica privada", termos: [vestido])
            let conteudo = try String(contentsOf: arquivo, encoding: .utf8)
            for segredo in ["minha dica privada", jpeg.base64EncodedString(), id.uuidString] {
                XCTAssertFalse(conteudo.contains(segredo))
            }
            if dia == 7 {
                await cache.usarEspacoDoUsuario(UUID())
                _ = try await c.analisarPeca(jpeg, alvo: "minha dica privada", termos: [vestido])
                await cache.usarEspacoDoUsuario(nil)
                XCTAssertFalse(FileManager.default.fileExists(atPath: arquivo.path))
            }
        }
        XCTAssertEqual(metodos, ["POST", "GET", "POST", "POST"])
    }

    func testLeituraSoUnePedidosSimultaneosEMantemMercadoAtual() async throws {
        let c = await clienteVisual(try pastaTemporaria(), ReusoDaAnalise())
        var chamadas = 0
        ProtocoloHTTPFalso.responder = { _ in
            chamadas += 1
            Thread.sleep(forTimeInterval: 0.06)
            return (200, Data("{\"nome\":\"painel \(chamadas)\"}".utf8))
        }
        async let a = c.lerPeca(texto: "vestido", preco: 50)
        async let b = c.lerPeca(texto: "vestido", preco: 50)
        let par = try await (a, b)
        XCTAssertEqual(par.0.nome, par.1.nome)
        let nova = try await c.lerPeca(texto: "vestido", preco: 50)
        XCTAssertEqual(nova.nome, "painel 2")
        XCTAssertEqual(chamadas, 2)
    }
}

extension SupabaseRedeTests {
    func testFotoRevogarPermissaoApagaArquivoEBloqueiaEnvios() async throws {
        let pasta = try pastaTemporaria()
        let arquivo = pasta.appendingPathComponent("atributos")
        let cache = ReusoDaAnalise(arquivo: arquivo)
        let pref = PreferenciasDaAnaliseVisual(arquivo: pasta.appendingPathComponent("pref"), reuso: cache)
        let c = await clienteVisual(pasta, cache, preferencia: pref)
        await cache.usarEspacoDoUsuario(UUID())
        let resposta = respostaFoto(versao)
        var metodos: [String] = []
        ProtocoloHTTPFalso.responder = { pedido in
            metodos.append(pedido.httpMethod!)
            return (200, resposta)
        }
        _ = try await c.analisarPeca(jpeg, termos: [vestido])
        XCTAssertTrue(FileManager.default.fileExists(atPath: arquivo.path))
        await pref.definir(.aparelho)
        XCTAssertFalse(FileManager.default.fileExists(atPath: arquivo.path))
        do {
            _ = try await c.analisarPeca(jpeg, termos: [vestido])
            XCTFail("A leitura local não autoriza reuso de nuvem ou envio")
        } catch is CancellationError {}
        await pref.definir(.nuvem)
        _ = try await c.analisarPeca(jpeg, termos: [vestido])
        XCTAssertEqual(metodos, ["POST", "POST"])
    }

    func testFotoConsultaDeVersaoIndisponivelNaoDisparaCobranca() async throws {
        let c = await clienteVisual(try pastaTemporaria(), ReusoDaAnalise())
        let resposta = respostaFoto(versao)
        var metodos: [String] = []
        ProtocoloHTTPFalso.responder = { pedido in
            metodos.append(pedido.httpMethod!)
            if pedido.httpMethod == "GET" { return (503, Data()) }
            return (200, resposta)
        }
        _ = try await c.analisarPeca(jpeg, termos: [vestido])
        do {
            _ = try await c.analisarPeca(jpeg, termos: [vestido])
            XCTFail("Sem a versão, usa a leitura local")
        } catch is Supabase.Falha {}
        XCTAssertEqual(metodos, ["POST", "GET", "GET"])
    }

    func testFotoLogoutDuranteOEnvioNaoRestauraOsDados() async throws {
        let pasta = try pastaTemporaria()
        let arquivo = pasta.appendingPathComponent("atributos")
        let cache = ReusoDaAnalise(arquivo: arquivo)
        await cache.usarEspacoDoUsuario(UUID())
        let chave = try ChaveDaFoto(dados: jpeg, alvo: nil, termos: [vestido],
                                   destino: URL(string: "https://teste.invalid")!)
        let a = try JSONDecoder().decode(AnaliseVisualRemota.self, from: respostaFoto(versao))
        let resultado = ResultadoDaFoto(analise: a, contrato: versao)
        do {
            _ = try await cache.foto(chave, termos: [vestido], conferir: { _ in true }) {
                await cache.usarEspacoDoUsuario(nil)
                return resultado
            }
            XCTFail("A resposta da conta anterior deveria ser descartada")
        } catch is CancellationError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: arquivo.path))
    }
}

extension SupabaseRedeTests {
    func testFotoRecuperaArquivoInvalidoELimitaEspaco() async throws {
        let arquivo = try pastaTemporaria().appendingPathComponent("atributos")
        try Data("incompleto".utf8).write(to: arquivo)
        let cache = ReusoDaAnalise(arquivo: arquivo)
        await cache.usarEspacoDoUsuario(UUID())
        XCTAssertFalse(FileManager.default.fileExists(atPath: arquivo.path))
        let a = try JSONDecoder().decode(AnaliseVisualRemota.self, from: respostaFoto(versao))
        let resultado = ResultadoDaFoto(analise: a, contrato: versao)
        for i in 0..<65 {
            let chave = try ChaveDaFoto(dados: Data([UInt8(i)]), alvo: nil, termos: [vestido],
                                       destino: URL(string: "https://teste.invalid")!)
            _ = try await cache.foto(chave, termos: [vestido], conferir: { _ in true }) { resultado }
        }
        let salvo = try JSONSerialization.jsonObject(with: Data(contentsOf: arquivo)) as? [String: Any]
        XCTAssertEqual((salvo?["entradas"] as? [String: Any])?.count, 64)
        await cache.limpar()
        XCTAssertFalse(FileManager.default.fileExists(atPath: arquivo.path))
    }
}
