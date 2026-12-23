# Monitor Dual WAN — Xiaomi BE5000

Projeto comunitário em PowerShell para acompanhar as duas conexões WAN do roteador Xiaomi BE5000 em Windows 10/11.

**Versão de referência:** V8.4 (painel no console, métricas externas, sincronização entre notebooks e log orientado a eventos).

> Projeto independente, desenvolvido por usuários. Não é oficial nem afiliado à Xiaomi. Compatibilidade depende do modelo, firmware, configuração de rede e versão do Windows. Faça testes antes de usar continuamente.

## Recursos

- Consulta do estado de WAN1 e WAN2 pela interface local do roteador.
- Testes externos de conectividade usando destinos públicos configurados no script.
- Métricas de latência média, máxima, jitter e perda de pacotes.
- Painel textual atualizado no próprio PowerShell.
- Notificações de falha e recuperação.
- Autenticação com senha solicitada ao usuário e proteção local via DPAPI do Windows.
- Sincronização do estado mais recente entre computadores por pasta OneDrive.
- Log compacto de eventos, priorizando falhas e recuperação/normalização.

## Requisitos

- Windows 10 ou Windows 11.
- Windows PowerShell 5.1 (incluído no Windows) ou ambiente compatível validado pelo usuário.
- Xiaomi BE5000 acessível pela rede local e firmware com endpoints/API compatíveis.
- OneDrive configurado, caso queira usar a sincronização entre notebooks.
- Permissão para executar scripts PowerShell. A política de execução deve ser avaliada pelo próprio usuário/administrador.

## Como começar

1. Baixe `versoes/Monitor-Dual-WAN-BE5000-v8.4.ps1`.
2. Abra o arquivo e confira as configurações no início do script, especialmente o endereço local do roteador e os parâmetros de rede.
3. Execute no PowerShell com uma conta Windows que tenha acesso ao roteador.
4. Na primeira execução, informe a senha administrativa do roteador quando solicitado.
5. Se usar dois notebooks, execute o mesmo script nos dois e escolha a WAN correspondente a cada computador, conforme as regras de roteamento que você já configurou.
6. Confira o painel e os arquivos locais/compartilhados antes de deixar o monitor em execução contínua.

## Segurança e privacidade

- Nunca publique senha, token de sessão, arquivo DPAPI, logs reais, endereço IP público, identificadores de dispositivos ou dados da sua rede.
- O `.gitignore` deste projeto exclui logs, arquivos de credenciais e configurações locais.
- A senha protegida por DPAPI é vinculada ao perfil/ambiente Windows que a criou; não compartilhe nem copie o arquivo de credenciais para outro computador.
- O endereço `192.168.31.1` presente na configuração padrão é um exemplo comum de rede local. Ajuste se o seu roteador usar outro endereço.
- Os testes ICMP dependem de a rede de destino permitir ping. Um destino bloquear ICMP não significa necessariamente que a internet caiu.

## Estrutura

- `versoes/`: scripts históricos disponíveis nesta coleção.
- `documentacao/`: notas de funcionamento, configuração e evolução.
- `CHANGELOG.md`: resumo das mudanças conhecidas.

## Limitações conhecidas

- O monitor observa o roteador e a conectividade dos computadores onde é executado; não substitui monitoramento profissional nem garante que todo tráfego esteja passando por uma WAN específica.
- O teste externo por notebook depende das regras de preferência/roteamento já configuradas no roteador. Não altera regras de Xbox nem cria isolamento de tráfego por conta própria.
- API/endpoints podem mudar com atualizações de firmware. Faça backup das configurações e valide após atualizar o roteador.
- As versões históricas são preservadas para referência; para uso novo, comece pela V8.4 e não execute versões antigas sem entender suas diferenças.

## Contribuições

Relate modelo exato, versão do firmware, versão do Windows, mensagem de erro e passos para reproduzir. Remova IPs públicos, tokens, senhas, MACs e outros dados privados antes de abrir uma issue.

## Licença

MIT. Consulte `LICENSE`.
