# Estampa e comprimento com o modelo no aparelho

O protótipo local v5 foi avaliado sem novas chamadas à OpenAI. O app e o modelo de produção permanecem inalterados. Os testes cobrem quatro campos da foto. Não cobrem tecidos, cintura, silhueta nem a análise de mercado. A execução foi no Mac com macOS 27.0.1. O código passou pela checagem de tipos do SDK iOS 27, mas desempenho e qualidade no iPhone continuam em aberto.

## Como ler os resultados

Cada número de acertos usa o mesmo conjunto de fotos nos dois lados. Escolher outra peça ou falhar na leitura perde também os pontos dos atributos avaliáveis. Ganhos e perdas contam fotos que mudaram de resultado em cada campo. A barra no app é um recorte do comprimento para vestidos e saias. As duas fotos que aceitam liso ou estampado ficam fora desses subgrupos.

O [protocolo](protocolo.md) registra as versões, a seleção e os comandos de validação. Há 376 fotos distintas ao longo de quatro lotes. Não somamos resultados de testes com composições diferentes.

## Desenvolvimento com 99 fotos do projeto

A referência é o 5.6 Luna nas respostas de setembro, restritas às 99 imagens disponíveis em dezembro. Essas fotos orientaram o desenvolvimento. Em 12 fotos, a v5 ganhou ao menos um acerto e, em 15, perdeu ao menos um. As duas condições podem ocorrer na mesma foto. Os totais não demonstram equivalência para novas fotos.

### 5.6 Luna como referência e Apple v5 como protótipo

| Medida | Fotos | Referência | Protótipo | Ganhos | Perdas |
|---|---:|---:|---:|---:|---:|
| Categoria | 99 | 90 | 91 | 7 | 6 |
| Cor | 97 | 70 | 71 | 10 | 9 |
| Estampa | 98 | 71 | 71 | 10 | 10 |
| Liso | 72 | 50 | 48 | 7 | 9 |
| Com estampa | 24 | 19 | 21 | 3 | 1 |
| Comprimento | 48 | 30 | 33 | 8 | 5 |
| Barra no app | 27 | 17 | 20 | 7 | 4 |

### Apple v1 como referência e Apple v5 como protótipo

| Medida | Fotos | Referência | Protótipo | Ganhos | Perdas |
|---|---:|---:|---:|---:|---:|
| Categoria | 99 | 85 | 91 | 7 | 1 |
| Cor | 97 | 71 | 71 | 5 | 5 |
| Estampa | 98 | 54 | 71 | 19 | 2 |
| Liso | 72 | 34 | 48 | 16 | 2 |
| Com estampa | 24 | 18 | 21 | 3 | 0 |
| Comprimento | 48 | 25 | 33 | 10 | 2 |
| Barra no app | 27 | 17 | 20 | 3 | 0 |

### Peças soltas em comparação ao 5.6 Luna

| Medida | Fotos | Referência | Protótipo | Ganhos | Perdas |
|---|---:|---:|---:|---:|---:|
| Categoria | 50 | 48 | 48 | 2 | 2 |
| Cor | 50 | 48 | 46 | 2 | 4 |
| Estampa | 49 | 47 | 46 | 2 | 3 |
| Liso | 36 | 34 | 33 | 2 | 3 |
| Com estampa | 12 | 12 | 12 | 0 | 0 |
| Comprimento | 23 | 22 | 21 | 1 | 2 |
| Barra no app | 12 | 11 | 10 | 1 | 2 |

### Peças vestidas em comparação ao 5.6 Luna

| Medida | Fotos | Referência | Protótipo | Ganhos | Perdas |
|---|---:|---:|---:|---:|---:|
| Categoria | 49 | 42 | 43 | 5 | 4 |
| Cor | 47 | 22 | 25 | 8 | 5 |
| Estampa | 49 | 24 | 25 | 8 | 7 |
| Liso | 36 | 16 | 15 | 5 | 6 |
| Com estampa | 12 | 7 | 9 | 3 | 1 |
| Comprimento | 25 | 8 | 12 | 7 | 3 |
| Barra no app | 15 | 6 | 10 | 6 | 2 |

### Evolução no mesmo lote

| Versão | Categoria | Cor | Estampa | Comprimento | Barra no app | Mediana (s) |
|---|---:|---:|---:|---:|---:|---:|
| v1 simples | 85/99 | 71/97 | 54/98 | 25/48 | 17/27 | 1,1 |
| v2 revisão | 85/99 | 71/97 | 58/98 | 13/48 | 4/27 | 1,7 |
| v3 conferência | 91/99 | 71/97 | 71/98 | 33/48 | 20/27 | 2,1 |
| v4 consenso | 91/99 | 71/97 | 71/98 | 33/48 | 20/27 | 3,5 |
| v5 conciliação | 91/99 | 71/97 | 71/98 | 33/48 | 20/27 | 3,0 |
| 5.6 Luna | 90/99 | 70/97 | 71/98 | 30/48 | 17/27 | 5,6 |

Os tempos foram medidos em sessões distintas. Houve execução simultânea de ensaios locais durante parte das medições. Servem para acompanhamento, sem concluir superioridade de velocidade.

## O que a validação externa mudou

Usamos fotos e anotações da [Fashionpedia](https://github.com/cvdfoundation/fashionpedia). A comparação externa só considera modelos locais. Não há gabarito de cor nessas amostras. Guardamos somente os totais externos no repositório.

### Primeiro diagnóstico, 97 vestidos e saias

A v3 regrediu nos longos, com 8 acertos em 27, e motivou o desempate da v4. Depois desse ajuste, este lote deixou de ser independente.

### Referência local inicial e duas candidatas

| Medida | Fotos | Referência | Protótipo | Ganhos | Perdas |
|---|---:|---:|---:|---:|---:|
| V3 · estampa | 79 | 39 | 68 | 30 | 1 |
| V3 · comprimento | 97 | 69 | 57 | 7 | 19 |
| V3 · peças longas | 27 | 21 | 8 | 0 | 13 |
| V4 · estampa | 79 | 39 | 68 | 30 | 1 |
| V4 · comprimento | 97 | 69 | 69 | 3 | 3 |
| V4 · peças longas | 27 | 21 | 21 | 0 | 0 |

A v4 passou por uma prova separada com 30 curtos, 30 midi e 30 longos. O resultado de comprimento e a perda de acertos em peças estampadas motivaram a v5.

### Segunda prova, Apple v1 e v4 nas 90 fotos por comprimento

| Medida | Fotos | Referência | Protótipo | Ganhos | Perdas |
|---|---:|---:|---:|---:|---:|
| Categoria | 90 | 79 | 79 | 1 | 1 |
| Estampa | 78 | 42 | 56 | 18 | 4 |
| Liso | 61 | 31 | 48 | 18 | 1 |
| Com estampa | 17 | 11 | 8 | 0 | 3 |
| Comprimento | 90 | 68 | 65 | 0 | 3 |
| Barra no app | 90 | 68 | 65 | 0 | 3 |

## Prova final da v5 em 90 fotos por estampa

Na prova de estampa, a versão local passou de 55 para 61 acertos em 90 fotos. Na identificação de peças lisas, passou de 32 para 37 em 45. Nas estampadas, passou de 23 para 24 em 45. Em 11 fotos, acertou a categoria mas classificou uma estampa como lisa. O comprimento passou de 59 para 60 acertos em 90. Em 19 fotos, identificou a categoria certa e classificou uma peça curta como midi. São os dois erros prioritários para uma próxima avaliação. A comparação direta com o Luna fica restrita ao primeiro lote.

### Apple v1 como referência e Apple v5 como protótipo

| Medida | Fotos | Referência | Protótipo | Ganhos | Perdas |
|---|---:|---:|---:|---:|---:|
| Categoria | 90 | 81 | 81 | 1 | 1 |
| Estampa | 90 | 55 | 61 | 8 | 2 |
| Liso | 45 | 32 | 37 | 5 | 0 |
| Com estampa | 45 | 23 | 24 | 3 | 2 |
| Comprimento | 90 | 59 | 60 | 1 | 0 |
| Barra no app | 90 | 59 | 60 | 1 | 0 |

### Efeito da conciliação dentro da v5

| Medida | Fotos | Referência | Protótipo | Ganhos | Perdas |
|---|---:|---:|---:|---:|---:|
| Estampa | 90 | 59 | 61 | 4 | 2 |
| Liso | 45 | 39 | 37 | 0 | 2 |
| Com estampa | 45 | 20 | 24 | 4 | 0 |
| Comprimento | 90 | 59 | 60 | 10 | 9 |

O lote final tem 45 peças lisas e 45 estampadas. Há 82 vestidos e 8 saias, com 69 peças curtas, 11 midi e 10 longas. A distribuição foi pensada para estampa. Ela não reflete necessariamente o uso do app.

### Reproduzir as tabelas do projeto sem rede

No diretório `ferramentas/benchmark_foto`, execute os comandos abaixo. Eles usam só as respostas salvas.

```sh
python3 teste_atributos.py
python3 comparar_atributos.py resultados/2026-12-14/conciliar.jsonl
python3 avaliar_sem_creditos.py resultados/2026-12-13/simples.jsonl resultados/2026-12-13/revisao.jsonl resultados/2026-12-14/conferencia.jsonl resultados/2026-12-14/consenso.jsonl resultados/2026-12-14/conciliar.jsonl
```
