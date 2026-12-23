# Monitor Dual WAN — Xiaomi BE5000

Projeto comunitário em PowerShell para monitoramento das duas conexões WAN do roteador Xiaomi BE5000, utilizando computadores com Windows 10/11.

**Desenvolvedor:** [@alexandrefrp](https://github.com/alexandrefrp)

**Versão de referência:** V8.4

## Objetivo

Monitorar continuamente o estado das conexões WAN1 e WAN2, acompanhar a qualidade da internet e registrar eventos importantes, facilitando a identificação de quedas e instabilidades.

O projeto foi desenvolvido e testado em um ambiente com duas operadoras de internet e dois notebooks Windows.

## Recursos

- Consulta do estado das interfaces WAN1 e WAN2.
- Identificação da operadora, endereço IP e estado do link.
- Testes externos de conectividade utilizando 1.1.1.1 e 8.8.8.8.
- Cálculo de ping médio, ping máximo, perda de pacotes e jitter.
- Monitoramento periódico das conexões.
- Alertas após três ciclos consecutivos sem respostas nos testes externos.
- Registro de eventos, priorizando falhas e o primeiro registro de recuperação.
- Compartilhamento do estado mais recente entre dois notebooks por meio de pasta sincronizada do OneDrive.
- Histórico de versões anteriores disponível na pasta `versoes`.

## Versão atual — V8.4

A V8.4 é a versão de referência do projeto.

Ela mantém o monitoramento das duas WANs, os testes externos, a sincronização entre notebooks e o registro de eventos, reduzindo o volume de gravação dos logs.

## Requisitos

- Roteador Xiaomi BE5000.
- Windows 10 ou Windows 11.
- Windows PowerShell.
- Acesso à rede local do roteador.
- Conta de administrador do roteador.
- OneDrive, caso queira utilizar a sincronização entre notebooks.

**Atenção:** o funcionamento pode variar conforme a versão do firmware do roteador e as configurações de rede.

## Instalação e utilização

1. Acesse a pasta `versoes`.
2. Localize o arquivo da versão mais recente.
3. Baixe o arquivo `.ps1` correspondente.
4. Execute o PowerShell no Windows.
5. Autorize a execução do script, caso necessário, conforme as políticas de segurança do seu computador.
6. Siga as instruções apresentadas pelo monitor.

A primeira execução poderá solicitar informações de autenticação e identificação da conexão monitorada pelo notebook.

Para utilizar dois notebooks, execute o monitor em ambos e configure a identificação correspondente a cada equipamento.

## Segurança e privacidade

- Não compartilhe sua senha de administrador do roteador.
- Não publique tokens de autenticação, arquivos de credenciais ou dados pessoais.
- Os arquivos de credenciais protegidos pelo Windows devem permanecer locais.
- Os registros de monitoramento podem conter endereços IP e informações da sua rede.
- Utilize uma pasta privada do OneDrive para sincronização dos registros.

O projeto não deve ser executado em redes ou equipamentos sem autorização.

## Compatibilidade e limitações

Este projeto foi desenvolvido para o Xiaomi BE5000 e utiliza recursos da interface local do roteador.

Não há garantia de compatibilidade com outros modelos Xiaomi ou versões futuras de firmware.

O projeto não altera as regras de roteamento dos dispositivos configurados no roteador.

## Histórico de versões

Os scripts anteriores estão disponíveis na pasta [`versoes`](./versoes/).

A V8.4 é a versão de referência atual. As versões anteriores são mantidas para documentação da evolução do projeto.

## Aviso legal

Este é um projeto independente, desenvolvido por usuários, sem vínculo, patrocínio ou afiliação com a Xiaomi.

Xiaomi e BE5000 são marcas de seus respectivos proprietários.

Utilize o projeto por sua conta e risco. Recomenda-se testar o funcionamento antes de utilizá-lo continuamente.

## Licença

Consulte o arquivo [LICENSE](./LICENSE).

## Contribuições

Sugestões, correções e melhorias são bem-vindas. Consulte [CONTRIBUTING.md](./CONTRIBUTING.md).
