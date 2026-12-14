# Protocolo de avaliação local

O modo `conferencia` de [foco.swift](../../foco.swift) usa o modelo do aparelho em duas sessões e faz uma terceira consulta local se houver indício de estampa. A primeira sessão descreve a peça dominante e escolhe a categoria, a cor principal e dois atributos preliminares. A segunda trata a superfície e a barra conforme a categoria. A terceira confere se um motivo cobre a peça. Cada sessão recebe os pixels. As sessões de detalhe recebem também o nome da categoria escolhida na primeira etapa.

A descrição livre é descartada. A saída guarda o identificador do ensaio, a versão, os quatro atributos, a duração e eventual tipo de erro. Os modos antigos continuam disponíveis. Este código fica fora do binário do app.

## Critérios fixados antes da validação externa

- O desenvolvimento usa as 99 imagens comuns a 13/12 e às respostas salvas de setembro. Houve comparação de várias instruções e decisões de combinação nessa amostra. A referência remota é a resposta gravada do 5.6 Luna para cada uma das mesmas fotos.
- Cada comparação exige os mesmos identificadores uma única vez. Erro de leitura ou escolha de outra peça perde o ponto dos atributos com gabarito. A categoria aceita qualquer alternativa marcada pelo avaliador. Os atributos exigem a peça indicada como alvo.
- A medida de estampa inclui os tecidos lisos. Fotos em que o gabarito aceita tanto liso como estampado entram no total e ficam fora dos dois subgrupos. A coluna de comprimento no app considera somente saias e vestidos, conforme [FormularioDaPeca](../../../../app/Canario/Rede/Traducao.swift).
- Para a amostra independente, usamos as [anotações de validação da Fashionpedia 2020](https://github.com/cvdfoundation/fashionpedia) com identificadores de licença 0 ou 1. A peça de maior área anotada precisa ser um vestido ou uma saia, ter pelo menos 1,5 vez a área da segunda roupa e ter um único comprimento classificável. Excluímos grupos marcados como multidão. A área é usada apenas na seleção da amostra. A imagem entra inteira, sem recorte, máscara, descrição ou rótulo de referência.
- Micro, mini e acima do joelho correspondem a curto. Joelho, abaixo do joelho e midi correspondem a midi. Maxi e até o chão correspondem a longo. O [mapeamento explícito](../../validar_fashionpedia.py) ignora padrões com múltiplas marcações ou sem equivalente inequívoco. Eles continuam valendo para comprimento e categoria.
- Há 81 vestidos e 16 saias, totalizando 97 fotos. As 79 com estampa comparável incluem 61 lisas e 18 estampadas. Não há referência de cor nessa comparação. Apenas a primeira e a terceira versão local são avaliadas na amostra externa.
- O SHA-256 do arquivo de anotações é `f831f415edad12d52acde8b138fe7ebd1592b57bf0dcd6a3b63ba8cabd208223`. O do [programa Swift avaliado na v3](https://github.com/JogzDev/canario/blob/3193449ff4a4fb920bafd6c4df24c8c1ec5b37c6/ferramentas/benchmark_foto/foco.swift) é `bd1c9891925c43d455107016547982302bd0843dd583d6bd8cc465748faa1f45`.

## Reprodução

Use o diretório `ferramentas/benchmark_foto`. Os testes Python usam somente arquivos locais. Para inferência, o Mac precisa do modelo local disponível e de macOS 27. Não há etapa paga nem alternativa na nuvem.

Para o conjunto do projeto, use o manifesto local das 99 imagens preparadas como em [13/12](../2026-12-13/README.md). Cada entrada tem apenas `id` e `arquivo`. Para a validação externa, obtenha os [metadados](https://s3.amazonaws.com/ifashionist-dataset/annotations/instances_attributes_val2020.json) e o [arquivo de validação e teste](https://s3.amazonaws.com/ifashionist-dataset/images/val_test2020.zip) indicados pelo projeto. As fotos permanecem fora do repositório. Use uma pasta de saída nova.

```sh
python3 teste_atributos.py
xcrun swiftc -O -warnings-as-errors foco.swift -o /tmp/foco3
/tmp/foco3 locais.json /tmp/projeto.jsonl conferencia
python3 comparar_atributos.py /tmp/projeto.jsonl
python3 validar_fashionpedia.py preparar instances_attributes_val2020.json val_test2020.zip /tmp/externas
/tmp/foco3 /tmp/externas/locais.json /tmp/controle.jsonl simples
/tmp/foco3 /tmp/externas/locais.json /tmp/independente.jsonl conferencia
python3 validar_fashionpedia.py conferir instances_attributes_val2020.json /tmp/controle.jsonl /tmp/independente.jsonl
```

Os resultados podem variar com o aparelho e a versão do modelo do sistema. A amostra de desenvolvimento não permite concluir equivalência para outras fotos. A validação externa mede o progresso entre versões locais e não comprova equivalência com o modelo remoto.

## Correção posterior à primeira validação

A v3 regrediu em comprimento nas 97 fotos externas, de 69 para 57 acertos, sobretudo nas peças longas. Esse conjunto passou a fazer parte do diagnóstico. A v4 confere apenas saias e vestidos de barra visível, quando as estimativas da peça inteira e da barra discordam. Uma sessão com o pedido da versão simples pode mudar a decisão somente se confirmar a mesma categoria e o comprimento da primeira leitura. É o mesmo modelo local sob instruções diferentes. A decisão de estampa permanece intacta.

A v4 registra também a decisão antes do desempate e se precisou consultá-lo. Seu SHA-256 é `5d592d5d06e9cccb542498947a3484cfa19e85a30464f5065263b9382833a6a1`.

Para uma nova avaliação, separamos fotos da partição de treino da Fashionpedia, sem treinar modelos. São imagens distintas das duas amostras anteriores. Mantemos as regras de seleção e escolhemos os primeiros 30 exemplos por comprimento na ordem em que cada foto aparece nas anotações. Há 80 vestidos e 10 saias. O total balanceado dá o mesmo peso a curto, midi e longo. Não estima a frequência de uso no app. Não foram consultadas previsões desse lote para definir a regra de desempate.

As anotações e as imagens do lote vêm da [distribuição oficial](https://github.com/cvdfoundation/fashionpedia). Os comandos abaixo usam os arquivos completos em disco. No ensaio, foram lidos trechos dos arquivos por intervalo de bytes para economizar tráfego. Os 90 identificadores e rótulos já estavam definidos pelos primeiros 28 MB das anotações. Ampliar a leitura para 48 MB não alterou a seleção.

```sh
xcrun swiftc -O -warnings-as-errors foco.swift -o /tmp/foco4
python3 validar_fashionpedia.py preparar instances_attributes_train2020.json train2020.zip /tmp/balanceadas --balancear
/tmp/foco4 /tmp/balanceadas/locais.json /tmp/base90.jsonl simples
/tmp/foco4 /tmp/balanceadas/locais.json /tmp/prova90.jsonl consenso
python3 validar_fashionpedia.py conferir instances_attributes_train2020.json /tmp/base90.jsonl /tmp/prova90.jsonl --balancear
```

Os comandos de comparação também aceitam as respostas da v4 nos lotes de desenvolvimento e de diagnóstico. Os arquivos auxiliares da Fashionpedia ficam fora do Git.

## Revisão após a prova de comprimento

Na prova com 30 fotos por faixa, a v4 elevou o acerto de comprimento de 45 para 65 em 90 fotos, abaixo das 68 da v1. Houve três perdas no subgrupo estampado em relação à v1. Esse conjunto passa a ser diagnóstico ao desenvolver a v5.

A v5 dá prioridade à estimativa de comprimento da v1 se a categoria coincidir, a peça for saia ou vestido e ambas as leituras tiverem uma medida visível. Mantém as demais decisões da v3. Se o tecido parecer liso e a leitura inicial reconhecer uma estampa específica, a v5 pede uma confirmação entre liso, o padrão sugerido e indeterminado. Só troca se o padrão for confirmado. A saída registra o valor anterior e a realização de cada conferência. Assim podemos medir as perdas e os ganhos provocados pela mudança.

A última prova tem 45 peças lisas e 45 estampadas. A seleção usa a mesma ordem do arquivo de treino e exclui as 90 imagens já usadas na prova de comprimento. Sobram 82 vestidos e 8 saias, com 69 curtos, 11 midi e 10 longos. Esse desenho prioriza o teste de estampa. Não misturamos os totais entre lotes. Os primeiros 48 MB das anotações e os metadados de imagem bastaram para a seleção.

O SHA-256 do código Swift dessa prova é `fc893a335eaef825bd6e74f1559ad355d2f8127712917db5781a21b8798d476b`. Para auditar os recortes, unir os identificadores em ordem de seleção usando LF, sem quebra final. As assinaturas são `d0f8f6032fefb7724bdc81b1d5b53477e6f991fbf6bbbbf0739f5d0003087bfb` por comprimento e `a1aac378f4424b51c536db7878bde36b8bd6dfa4546d7dd64c10450627d30ee7` por estampa.

```sh
xcrun swiftc -O -warnings-as-errors foco.swift -o /tmp/foco5
python3 validar_fashionpedia.py preparar instances_attributes_train2020.json train2020.zip /tmp/estampas --estampas
/tmp/foco5 /tmp/estampas/locais.json /tmp/base-estampas.jsonl simples
/tmp/foco5 /tmp/estampas/locais.json /tmp/prova-estampas.jsonl conciliar
python3 validar_fashionpedia.py conferir instances_attributes_train2020.json /tmp/base-estampas.jsonl /tmp/prova-estampas.jsonl --estampas
```
