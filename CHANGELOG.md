# Histórico de versões

Este resumo foi reconstruído a partir dos scripts disponíveis e das decisões/testes registrados durante o desenvolvimento. Nem todas as versões históricas tiveram validação independente em todos os firmwares.

- **V1** — monitoramento inicial das conexões WAN.
- **V2** — consulta periódica, notificações e histórico CSV.
- **V3** — tratamento de sessão expirada e solicitação de nova autenticação.
- **V4** — autenticação automática com senha protegida localmente pelo Windows (DPAPI).
- **V5** — testes externos de conectividade, latência, perda e jitter.
- **V6** — logs separados por notebook e compartilhamento via OneDrive.
- **V6.1** — resumo do último registro compartilhado entre notebooks.
- **V7 a V7.3** — painel gráfico Windows Forms e correções de estabilidade/tratamento de erros.
- **V8** — painel textual no próprio PowerShell, sem janela gráfica separada.
- **V8.1** — correções na sincronização entre notebooks.
- **V8.2** — ajustes de estabilidade e tratamento de valores numéricos/locale.
- **V8.3** — otimizações para reduzir trabalho repetitivo e melhorar a execução do painel.
- **V8.4** — log orientado a eventos, mantendo falhas e recuperação/normalização, além de um arquivo de estado atual para leitura do outro notebook.

## Próximas melhorias sugeridas

- Testes automatizados e validação em diferentes versões de firmware.
- Separar configuração local de código-fonte.
- Documentar claramente o formato dos arquivos de sincronização.
- Medir CPU/memória em diferentes computadores e intervalos.
