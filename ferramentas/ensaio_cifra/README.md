# Ensaio de recuperação privada

Laboratório de uso único com uma massa sintética conhecida. A entrada são os 36 objetos de ensaio e um inventário com SHA-256 fixado. O pacote binário contém comprimento do nome, tamanho do conteúdo em big-endian, nome e conteúdo de cada objeto em ordem lexicográfica. O cabeçalho identifica a versão e é autenticado. AES-256-GCM usa um nonce aleatório de 12 bytes e etiqueta de 16 bytes.

O responsável pelo teste concede somente leitura do objeto privado por poucos minutos. O segredo de uso único do Actions leva um endereço HTTPS assinado e um fragmento local ao cliente com o material de abertura descartável e o SHA-256 esperado. O fragmento é retirado antes do pedido. O executor não recebe a credencial do provedor, não imprime endereços, não envia artefatos e só abre o pacote depois de validar o conteúdo. A etapa que abre a cópia termina antes da instalação das ferramentas do banco. A restauração roda sem rede, usando PostgreSQL e PostgREST locais ao contêiner.

Sem a autorização efêmera, a execução falha de propósito. Nunca usar este fluxo para dados reais. O acesso de leitura e a capacidade de decifrar ficam juntos no laboratório. Para uso durável, separar os dois, definir a custódia independente e testar restauração após perda e rotação de acesso. Um link que expira não substitui essa custódia.
