# Histórico de versões — Monitor Dual WAN Xiaomi BE5000

Esta pasta reúne a evolução dos scripts PowerShell do projeto **Monitor Dual WAN — Xiaomi BE5000**, desde as primeiras versões até a versão atual.

O objetivo é preservar o histórico de desenvolvimento, facilitar comparações e permitir que outros usuários conheçam a evolução do monitor.

## Versão atual

**V8.4 — Versão de referência**

A V8.4 é a versão de referência atual do projeto, com monitoramento das duas conexões WAN, testes externos de conectividade, sincronização entre notebooks e registro de eventos.

## Histórico de versões

| Versão | Arquivo | Descrição |
|---|---|---|
| V1 | Monitor-WAN-BE5000-v1.ps1 | Primeira implementação do monitor. |
| V2 | Monitor-WAN-BE5000-v2.ps1 | Evolução do monitoramento e notificações. |
| V3 | Monitor-WAN-BE5000-v3.ps1 | Melhorias na autenticação e tratamento de sessão. |
| V4 | Monitor-WAN-BE5000-v4.ps1 | Autenticação automática no roteador. |
| V5 | Monitor-WAN-BE5000-v5.ps1 | Inclusão de testes externos de conectividade. |
| V6 | Monitor-WAN-BE5000-v6.ps1 | Integração de registros entre notebooks. |
| V6.1 | Monitor-WAN-BE5000-v6.1.ps1 | Melhorias no resumo e sincronização. |
| V7 a V7.3 | Arquivos correspondentes | Evolução do painel e melhorias de monitoramento. |
| V8 | Monitor-Dual-WAN-BE5000-v8.ps1 | Evolução da estrutura do monitor. |
| V8.1 | Monitor-Dual-WAN-BE5000-v8.1.ps1 | Melhorias incrementais. |
| V8.2 | Monitor-Dual-WAN-BE5000-v8.2.ps1 | Melhorias incrementais. |
| V8.3 | Monitor-Dual-WAN-BE5000-v8.3.ps1 | Melhorias de desempenho e monitoramento. |
| V8.4 | Monitor-Dual-WAN-BE5000-v8.4.ps1 | Registro orientado a eventos e otimização dos logs. |

*Observação: as descrições resumidas das versões antigas representam sua evolução geral; consulte os respectivos scripts e o CHANGELOG para detalhes.*

## Funcionalidades da versão V8.4

- Consulta do estado das conexões WAN1 e WAN2.
- Identificação das operadoras Vivo Fibra e Claro.
- Testes externos de conectividade.
- Medição de ping médio, máximo, perda de pacotes e jitter.
- Alertas após falhas consecutivas de conectividade.
- Sincronização de informações entre dois notebooks por meio do OneDrive.
- Registro de eventos, evitando gravação desnecessária de medições normais.
- Preservação do histórico de falhas e da recuperação das conexões.

## Compatibilidade

- Windows 10 e Windows 11.
- PowerShell.
- Roteador Xiaomi BE5000.

A compatibilidade pode variar conforme a versão do firmware e as configurações de rede.

## Segurança

Nunca publique senhas, tokens de autenticação, arquivos de credenciais, logs pessoais ou informações privadas da rede.

Os arquivos desta pasta são disponibilizados para fins de estudo, testes e colaboração.

## Projeto

Repositório: https://github.com/alexandrefrp/Monitor-Dual-WAN-BE5000

Desenvolvimento independente e comunitário. Este projeto não é oficial nem possui vínculo com a Xiaomi.
