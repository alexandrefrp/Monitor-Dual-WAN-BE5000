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
function Consultar($wan,$token) {
    $uri = "http://${router}/cgi-bin/luci/;stok=$token/api/xqnetwork/wan_info?wan_name=$wan"
    try {
        $r = Invoke-RestMethod -Uri $uri -Method Get -TimeoutSec 5 -ErrorAction Stop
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
    } catch { return @{ estado='ERRO'; detalhe=$_.Exception.Message } }
}

Write-Host 'MONITOR DUAL WAN - Xiaomi BE5000' -ForegroundColor Cyan
Write-Host 'Acesse o roteador no navegador e copie somente o stok da sessao.'
$token = (Read-Host 'Cole o token stok (nao sera exibido novamente)').Trim()
if ([string]::IsNullOrWhiteSpace($token)) { throw 'Token vazio.' }
Write-Host "Historico: $logFile"
Write-Host 'Pressione Ctrl+C para encerrar.' -ForegroundColor Yellow
Write-Host 'Nota: ERRO de consulta nao e considerado queda da operadora.' -ForegroundColor Yellow
Write-Host 'Notificacoes usam o icone persistente na bandeja do Windows. Balões podem ser bloqueados pelas configuracoes do sistema.' -ForegroundColor Yellow

$wans = @(
    @{ id='WAN1'; nome='Vivo Fibra'; estado=$null; candidato=$null; repeticoes=0; inicioQueda=$null },
    @{ id='WAN2'; nome='Claro'; estado=$null; candidato=$null; repeticoes=0; inicioQueda=$null }
)
while ($true) {
    foreach ($w in $wans) {
        $r = Consultar $w.id $token
        $hora = Get-Date -Format 'HH:mm:ss'
        $cor = switch ($r.estado) { 'ONLINE' {'Green'} 'OFFLINE' {'Red'} default {'Yellow'} }
        Write-Host ("{0} | {1} ({2}) | {3} | {4}" -f $hora,$w.id,$w.nome,$r.estado,$r.detalhe) -ForegroundColor $cor
        if ($r.estado -eq 'ERRO') {
            if ($r.detalhe -match '401|Invalid token') {
                Write-Warning 'Sessao expirada ou token invalido. Abra novamente o roteador e reinicie o monitor com novo token.'
                return
            }
            continue
        }
        if ($null -eq $w.estado) {
            $w.estado = $r.estado
            Registrar $w.id $w.nome 'INICIAL' "$($r.estado); $($r.detalhe)"
            continue
        }
        if ($r.estado -eq $w.estado) { $w.candidato=$null; $w.repeticoes=0; continue }
        if ($w.candidato -eq $r.estado) { $w.repeticoes++ } else { $w.candidato=$r.estado; $w.repeticoes=1 }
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
                if ($null -ne $w.inicioQueda) { $duracao=('{0:n0} segundos' -f ((Get-Date)-$w.inicioQueda).TotalSeconds) }
                $w.inicioQueda=$null
                $msg="$($w.nome) ($($w.id)) voltou. $duracao. $($r.detalhe)"
                Registrar $w.id $w.nome 'RESTABELECIDA' $msg
                Write-Host "*** RECUPERADA: $msg ***" -ForegroundColor Green
                Notificar 'BE5000 - WAN restabelecida' $msg
            }
        }
    }
    Start-Sleep -Seconds $IntervaloSegundos
}
