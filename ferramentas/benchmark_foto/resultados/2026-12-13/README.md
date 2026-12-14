# Análise no aparelho · 13 de dezembro de 2026

O 5.6 Luna permanece como primeira opção para fotos novas. O melhor protótipo local identificou a categoria de 47 das 50 peças soltas. O 5.6 Luna acertou 48. Mesmo com essa proximidade, em 15 dessas fotos o protótipo perdeu pelo menos um acerto do 5.6 Luna entre categoria, estampa, cor principal e comprimento.

Os ensaios locais usam o modelo do próprio Mac com macOS 27.0.1. O primeiro pede quatro atributos com vocabulário reduzido. O segundo mantém categoria e cor e pergunta sobre estampa e posição da barra em uma segunda sessão independente. A revisão acertou quatro estampas a mais e doze comprimentos a menos. Ambos continuam experimentais, fora do aplicativo. Não medem os demais campos da leitura, como tecidos, nem demonstram equivalência no iPhone.

As 99 fotos públicas disponíveis vieram do [manifesto de licenças e fontes](../../manifesto.json), com o preparo JPEG de setembro. A fonte de v-146a7ffb devolveu 404. Os testes locais não leram o gabarito. A segunda variante foi desenhada após analisar erros da primeira, então esta amostra serve para desenvolvimento. Uma decisão de troca ainda exige uma amostra independente e validação no iPhone. As quatro séries anteriores vêm das [respostas salvas de setembro](../2026-09-23/). Nenhuma chamada paga foi feita para esta comparação.

## Uso histórico e preço estimado da análise visual

| Modelo | Imagens | Categoria solta | Categoria vestida | Categoria geral | US$ no lote |
|---|---:|---:|---:|---:|---:|
| gpt-6-luna | 100 | 41/50 | 46/50 | 87/100 | 0.04318 |
| gpt-5.6-luna | 100 | 48/50 | 43/50 | 91/100 | 0.06737 |
| gpt-6-sol | 100 | 47/50 | 46/50 | 93/100 | 0.62019 |
| apple-aparelho | 100 | 37/50 | 28/50 | 65/100 | 0.00000 |

Valores de referência em 13/12/2026, com os tokens registrados no ensaio de 23/09/2026. Considerei preços padrão e gravação em cache de 30 minutos. Excluí a interpretação de mercado, a redação, novas tentativas e impostos. A execução local não consome créditos de API.

## Comparação nas 99 fotos em comum

Sem comparação pareada para v-146a7ffb.

Cada coluna usa as mesmas fotos para todos os modelos. Um erro de alvo ou de leitura também perde o ponto dos atributos avaliáveis. A última coluna conta fotos com pelo menos um acerto perdido em relação ao 5.6 Luna, mesmo quando o candidato ganhou pontos em outras fotos.

### Conjunto completo disponível

| Modelo | Categoria | Estampa | Cor principal | Comprimento | Mediana (s) | Fotos com perda |
|---|---:|---:|---:|---:|---:|---:|
| gpt-6-luna | 86/99 | 59/98 | 66/97 | 30/48 | 8.8 | 27 |
| gpt-5.6-luna | 90/99 | 71/98 | 70/97 | 30/48 | 5.6 | 0 |
| gpt-6-sol | 92/99 | 70/98 | 74/97 | 31/48 | 7.6 | 15 |
| apple-aparelho | 64/99 | 45/98 | 43/97 | 22/48 | 4.9 | 57 |
| apple-foco-v1 | 85/99 | 54/98 | 71/97 | 25/48 | 1.1 | 33 |
| apple-foco-v2 | 85/99 | 58/98 | 71/97 | 13/48 | 1.7 | 37 |

### Peças soltas

| Modelo | Categoria | Estampa | Cor principal | Comprimento | Mediana (s) | Fotos com perda |
|---|---:|---:|---:|---:|---:|---:|
| gpt-6-luna | 41/50 | 36/49 | 37/50 | 16/23 | 7.9 | 19 |
| gpt-5.6-luna | 48/50 | 47/49 | 48/50 | 22/23 | 5.2 | 0 |
| gpt-6-sol | 47/50 | 45/49 | 46/50 | 19/23 | 6.2 | 6 |
| apple-aparelho | 37/50 | 28/49 | 26/50 | 15/23 | 4.9 | 30 |
| apple-foco-v1 | 47/50 | 37/49 | 45/50 | 15/23 | 1.1 | 15 |
| apple-foco-v2 | 47/50 | 41/49 | 45/50 | 9/23 | 1.7 | 18 |

### Peças vestidas

| Modelo | Categoria | Estampa | Cor principal | Comprimento | Mediana (s) | Fotos com perda |
|---|---:|---:|---:|---:|---:|---:|
| gpt-6-luna | 45/49 | 23/49 | 29/47 | 14/25 | 10.0 | 8 |
| gpt-5.6-luna | 42/49 | 24/49 | 22/47 | 8/25 | 6.0 | 0 |
| gpt-6-sol | 45/49 | 25/49 | 28/47 | 12/25 | 8.5 | 9 |
| apple-aparelho | 27/49 | 17/49 | 17/47 | 7/25 | 4.9 | 27 |
| apple-foco-v1 | 38/49 | 17/49 | 26/47 | 10/25 | 1.0 | 18 |
| apple-foco-v2 | 38/49 | 17/49 | 26/47 | 4/25 | 1.6 | 19 |

## Como reproduzir

A partir de ferramentas/benchmark_foto, a comparação e os testes usam os arquivos do repositório. Funcionam sem rede ou chaves.

```sh
python3 teste_sem_creditos.py
python3 avaliar_sem_creditos.py resultados/2026-12-13/simples.jsonl resultados/2026-12-13/revisao.jsonl
```

Para novos ensaios no Mac com o modelo local disponível, use o mesmo formato de entrada de [apple.swift](../../apple.swift). Cada entrada em locais.json tem os campos id e arquivo com o caminho do JPEG. Escolha saídas novas para preservar as anteriores.

```sh
xcrun swiftc -O foco.swift -o /tmp/foco
/tmp/foco locais.json rodada-simples.jsonl simples
/tmp/foco locais.json rodada-revisao.jsonl revisao
python3 avaliar_sem_creditos.py rodada-simples.jsonl rodada-revisao.jsonl
```

O cálculo aplica a [tabela de preços padrão](https://developers.openai.com/api/docs/pricing?latest-pricing=standard&latest-pricing-expanded=true&site_locale=en) à entrada comum, leitura e gravação de cache e à saída. A conta subtrai os tokens de [leitura e gravação](https://developers.openai.com/api/docs/guides/prompt-caching) da entrada total antes de precificar a entrada comum. O aproveitamento em produção depende do intervalo entre pedidos e do prefixo compartilhado.
