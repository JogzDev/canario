# Cópia de laboratório entre dois executores

O fluxo desta branch só responde a mudanças no próprio ensaio. Não há agendamento, acesso ao Supabase ou envio de artefatos ao GitHub.

1. O primeiro executor cria dados fictícios pelo gerador de retenção em um contêiner sem rede. Monta o pacote, valida a contagem, protege o inventário e o conteúdo com AES-256-GCM e envia um só objeto com uma autorização de escrita curta. Repete a gravação condicional com os mesmos bytes para conferir se o serviço impede sobrescrita.
2. A segunda máquina confere se está isolada. Recebe apenas metadados de conferência da primeira, a autorização temporária de leitura e o material de abertura separado. Verifica a recusa anônima antes de recuperar o objeto diretamente do armazenamento privado. Cada arquivo precisa conferir com a origem. Só então o contêiner de restauração sem rede abre o banco, confere consultas, perfis e históricos, e repara uma data.
3. Cada executor descarta as pastas que criou. As autorizações ficam restritas à rodada e são retiradas fora do fluxo, inclusive quando ele falha.

Os links valem no máximo 15 minutos. A credencial de origem do provedor nunca vai para o GitHub. O material descartável da cifra fica em segredo separado do endereço. Os dois executores recebem esse material apenas na etapa que precisa dele. O teste não confere guarda de longo prazo ou recuperação após perda do cofre. Sem as permissões de teste o fluxo falha por desenho.
