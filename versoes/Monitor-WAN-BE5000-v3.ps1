# Monitor WAN Xiaomi BE5000 - Vivo WAN1 / Claro WAN2
# PowerShell 5.1+; apenas consultas GET ao roteador.
param([int]$IntervaloSegundos = 5, [int]$Confirmacoes = 2)

$ErrorActionPreference = 'Stop'
$Host.UI.RawUI.WindowTitle = 'Monitor Dual WAN - Xiaomi BE5000'
$router = '192.168.31.1'
$logDir = Join-Path $env:USERPROFILE 'Documents\Monitor-BE5000'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$logFile = Join-Path $logDir ('historico-' + (Get-Date -Format 'yyyy-MM') + '.csv')
if (-not (Test-Path $logFile)) { 'DataHora,WAN,Operadora,Evento,Detalhes' | Set-Content -Path $logFile -Encoding UTF8 }

function Registrar($wan,$operadora,$evento,$detalhes) {
    $fields = @((Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$wan,$operadora,$evento,$detalhes) | ForEach-Object { '"' + ([string]$_).Replace('"','""') + '"' }
    Add-Content -Path $logFile -Value ($fields -join ',') -Encoding UTF8
}
# Icone persistente na area de notificacao enquanto o monitor estiver aberto.
$script:notifyIcon = $null
try {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    $script:notifyIcon = New-Object System.Windows.Forms.NotifyIcon
    $script:notifyIcon.Icon = [System.Drawing.SystemIcons]::Information
    $script:notifyIcon.Text = 'Monitor WAN Xiaomi BE5000'
    $script:notifyIcon.Visible = $true
} catch {
    Write-Warning "Icone de notificacao indisponivel: $($_.Exception.Message)"
}
function Notificar($titulo,$mensagem) {
    Write-Host "[AVISO] $titulo - $mensagem" -ForegroundColor Magenta
    if ($null -ne $script:notifyIcon) {
        try {
            $script:notifyIcon.BalloonTipTitle = $titulo
            $script:notifyIcon.BalloonTipText = $mensagem
            $script:notifyIcon.BalloonTipIcon = [System.Windows.Forms.ToolTipIcon]::Info
            $script:notifyIcon.ShowBalloonTip(10000)
        } catch { Write-Warning "Falha no balao: $($_.Exception.Message)" }
    }
    try { [console]::Beep(900,350) } catch { }
}
function Ler-Token {
    # Entrada oculta: o token nao aparece na tela nem no historico do PowerShell.
    $seguro = Read-Host 'Cole o novo token stok (entrada oculta)' -AsSecureString
    $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($seguro)
    try {
        $valor = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr).Trim()
    } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr)
        $seguro.Dispose()
    }
    if ([string]::IsNullOrWhiteSpace($valor)) { throw 'Token vazio.' }
    if ($valor -notmatch '^[a-zA-Z0-9]+$') {
        throw 'Token invalido: cole apenas o valor de stok, sem URL, barras ou espacos.'
    }
    return $valor
}

function Consultar($wan,$token) {
    $uri = "http://${router}/cgi-bin/luci/;stok=$token/api/xqnetwork/wan_info?wan_name=$wan"
    try {
        $r = Invoke-RestMethod -Uri $uri -Method Get -TimeoutSec 5 -ErrorAction Stop
        if ([string]$r.code -eq '401') { return @{ estado='TOKEN_EXPIRADO'; detalhe='API recusou o token (401)' } }
        if ($r.code -ne 0) { return @{ estado='ERRO'; detalhe="API code=$($r.code) $($r.msg)" } }
        $i = $r.info
        if ($null -eq $i) { return @{ estado='ERRO'; detalhe='Resposta sem info' } }
        $ip = @($i.ipv4 | Where-Object { $_.ip -and $_.ip -ne '0.0.0.0' } | Select-Object -First 1 -ExpandProperty ip)
        $temIp = ($ip.Count -gt 0)
        $link = [string]$i.link
        $status = [string]$i.status
        # WAN1 PPPoE apresenta status 0 mesmo quando operacional; NAO usá-lo como sinal de queda.
        # WAN2 DHCP: status 1 observado operacional; status 0 observado durante reconexao.
        $ativo = ($link -eq '1' -and $temIp)
        if ($wan -eq 'WAN2') { $ativo = $ativo -and ($status -eq '1') }
        $detalhe = "link=$link; status=$status; IP=$(if ($temIp) {$ip[0]} else {'ausente'})"
        return @{ estado=$(if ($ativo) {'ONLINE'} else {'OFFLINE'}); detalhe=$detalhe }
    } catch {
        $mensagem = $_.Exception.Message
        $httpStatus = $null
        try { $httpStatus = [int]$_.Exception.Response.StatusCode } catch { }
        if ($httpStatus -eq 401 -or $mensagem -match 'Invalid token') {
            return @{ estado='TOKEN_EXPIRADO'; detalhe='Autenticacao recusada pelo roteador' }
        }
        return @{ estado='ERRO'; detalhe=$mensagem }
    }
}

Write-Host 'MONITOR DUAL WAN - Xiaomi BE5000' -ForegroundColor Cyan
Write-Host 'Acesse o roteador no navegador e copie somente o stok da sessao.'
$token = Ler-Token
Write-Host "Historico: $logFile"
Write-Host 'Pressione Ctrl+C para encerrar.' -ForegroundColor Yellow
Write-Host 'Nota: ERRO de consulta nao e considerado queda da operadora.' -ForegroundColor Yellow
Write-Host 'Notificacoes usam o icone persistente na bandeja do Windows.' -ForegroundColor Yellow
Write-Host 'Se o token expirar, o monitor pedira outro sem encerrar.' -ForegroundColor Yellow

$wans = @(
    @{ id='WAN1'; nome='Vivo Fibra'; estado=$null; candidato=$null; repeticoes=0; inicioQueda=$null },
    @{ id='WAN2'; nome='Claro'; estado=$null; candidato=$null; repeticoes=0; inicioQueda=$null }
)
try {
    while ($true) {
        $sessaoExpirada = $false
        foreach ($w in $wans) {
            $r = Consultar $w.id $token
            if ($r.estado -eq 'TOKEN_EXPIRADO') {
                $sessaoExpirada = $true
                break
            }
            $hora = Get-Date -Format 'HH:mm:ss'
            $cor = switch ($r.estado) { 'ONLINE' {'Green'} 'OFFLINE' {'Red'} default {'Yellow'} }
            Write-Host ("{0} | {1} ({2}) | {3} | {4}" -f $hora,$w.id,$w.nome,$r.estado,$r.detalhe) -ForegroundColor $cor
            if ($r.estado -eq 'ERRO') {
                # Falha de API nao deve ser interpretada como queda de WAN.
                continue
            }
            if ($null -eq $w.estado) {
                $w.estado = $r.estado
                Registrar $w.id $w.nome 'INICIAL' "$($r.estado); $($r.detalhe)"
                continue
            }
            if ($r.estado -eq $w.estado) {
                $w.candidato=$null; $w.repeticoes=0
                continue
            }
            if ($w.candidato -eq $r.estado) { $w.repeticoes++ }
            else { $w.candidato=$r.estado; $w.repeticoes=1 }
            if ($w.repeticoes -ge $Confirmacoes) {
                $w.estado=$r.estado; $w.candidato=$null; $w.repeticoes=0
                if ($r.estado -eq 'OFFLINE') {
                    $w.inicioQueda=Get-Date
                    $msg="$($w.nome) ($($w.id)) perdeu a conexao WAN. $($r.detalhe)"
                    Registrar $w.id $w.nome 'QUEDA' $msg
                    Write-Host "*** ALERTA: $msg ***" -ForegroundColor Red
                    Notificar 'BE5000 - Queda de WAN' $msg
                } else {
                    $duracao='duracao desconhecida'
                    if ($null -ne $w.inicioQueda) {
                        $duracao=('{0:n0} segundos' -f ((Get-Date)-$w.inicioQueda).TotalSeconds)
                    }
                    $w.inicioQueda=$null
                    $msg="$($w.nome) ($($w.id)) voltou. $duracao. $($r.detalhe)"
                    Registrar $w.id $w.nome 'RESTABELECIDA' $msg
                    Write-Host "*** RECUPERADA: $msg ***" -ForegroundColor Green
                    Notificar 'BE5000 - WAN restabelecida' $msg
                }
            }
        }

        if ($sessaoExpirada) {
            Write-Warning 'O token stok expirou ou foi invalidado. As WANs NAO foram consideradas offline.'
            Registrar '-' '-' 'SESSAO_EXPIRADA' 'Roteador recusou a autenticacao; monitoramento pausado'
            Notificar 'BE5000 - Sessao expirada' 'Atualize o token no PowerShell para continuar o monitoramento.'
            Write-Host 'Abra o BE5000 no navegador, entre novamente e copie somente o stok.' -ForegroundColor Yellow
            # Nao repetir o alerta: aguardar o usuario informar um novo token.
            while ($true) {
                try {
                    $novoToken = Ler-Token
                    $teste = Consultar 'WAN1' $novoToken
                    if ($teste.estado -eq 'TOKEN_EXPIRADO') {
                        Write-Warning 'Token recusado. Verifique se copiou o stok da sessao atual.'
                        continue
                    }
                    if ($teste.estado -eq 'ERRO') {
                        Write-Warning "Nao foi possivel validar o token: $($teste.detalhe)"
                        Write-Host 'Tente novamente quando o roteador estiver acessivel.' -ForegroundColor Yellow
                        continue
                    }
                    $token = $novoToken
                    # Mantem o estado anterior para que eventos reais nao sejam descartados.
                    foreach ($w in $wans) { $w.candidato=$null; $w.repeticoes=0 }
                    Registrar '-' '-' 'SESSAO_RENOVADA' 'Token atualizado manualmente; monitoramento retomado'
                    Write-Host 'Sessao renovada. Monitoramento retomado.' -ForegroundColor Green
                    break
                } catch {
                    Write-Warning $_.Exception.Message
                }
            }
        }
        Start-Sleep -Seconds $IntervaloSegundos
    }
} finally {
    if ($null -ne $script:notifyIcon) {
        $script:notifyIcon.Visible = $false
        $script:notifyIcon.Dispose()
    }
}
