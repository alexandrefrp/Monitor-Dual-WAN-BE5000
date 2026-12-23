# Monitor Dual WAN Xiaomi BE5000 V7.3 protegida - painel visual + OneDrive
# PowerShell 5.1+; consultas GET e POST somente para login na interface local.
param([int]$IntervaloSegundos = 5, [int]$Confirmacoes = 2)

$ErrorActionPreference = 'Stop'
$Host.UI.RawUI.WindowTitle = 'Monitor Dual WAN - Xiaomi BE5000'
$router = '192.168.31.1'
# Descobre a pasta local sincronizada do OneDrive nesta conta Windows.
$oneDriveRoot = $null
foreach ($var in @('OneDrive','OneDriveCommercial','OneDriveConsumer')) {
    $candidate = [Environment]::GetEnvironmentVariable($var)
    if ($candidate -and (Test-Path -LiteralPath $candidate)) { $oneDriveRoot = $candidate; break }
}
if (-not $oneDriveRoot) {
    $candidates = @(
        (Join-Path $env:USERPROFILE 'OneDrive'),
        (Join-Path $env:USERPROFILE 'OneDrive - Personal')
    )
    foreach ($candidate in $candidates) { if (Test-Path -LiteralPath $candidate) { $oneDriveRoot=$candidate; break } }
}
if (-not $oneDriveRoot) {
    throw 'Nao encontrei a pasta local do OneDrive. Abra o OneDrive, conclua a sincronizacao e execute novamente.'
}
$sharedDir = Join-Path $oneDriveRoot 'Monitor-BE5000-Compartilhado'
New-Item -ItemType Directory -Force -Path $sharedDir | Out-Null
$localLogDir = Join-Path $env:USERPROFILE 'Documents\Monitor-BE5000'
New-Item -ItemType Directory -Force -Path $localLogDir | Out-Null
$credFile = Join-Path $localLogDir 'senha-admin.dpapi.xml'
$logFile = $null
$nodeName = $null
$nodeTag = $null
$script:peerAlertKeys = @{}
# Constantes observadas no codigo JS da pagina de login do firmware 1.0.53.
$loginKey = 'a2ffa5c9be07488bbb04a3a47d3c5f6a'
$deviceId = 'BE5000-EXEMPLO'
$loginUrl = "http://${router}/cgi-bin/luci/api/xqsystem/login"
function Gravar-LinhaCsv($wan,$operadora,$evento,$medio,$maximo,$perda,$jitter,$falhas,$detalhes) {
    $obj = [pscustomobject]@{
        DataHora=(Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Dispositivo=$nodeName; Identificador=$nodeTag
        WAN=$wan; Operadora=$operadora; Evento=$evento; PingMedioMs=$medio; PingMaximoMs=$maximo
        PerdaPct=$perda; JitterMs=$jitter; FalhasConsecutivas=$falhas; Detalhes=$detalhes
    }
    $linha = ($obj | ConvertTo-Csv -NoTypeInformation)[1]
    Add-Content -LiteralPath $logFile -Value $linha -Encoding UTF8
}
function Registrar($wan,$operadora,$evento,$detalhes) {
    Gravar-LinhaCsv $wan $operadora $evento '' '' '' '' '' $detalhes
}
function Registrar-Metrica($wan,$operadora,$evento,$medio,$maximo,$perda,$jitter,$falhas,$detalhes) {
    Gravar-LinhaCsv $wan $operadora $evento $medio $maximo $perda $jitter $falhas $detalhes
}
function Mostrar-HistoricoCompartilhado {
    # Le todos os arquivos mensais, mas exibe somente o registro mais recente
    # de cada notebook remoto. O CSV original permanece intacto.
    $arquivos = @(Get-ChildItem -LiteralPath $sharedDir -Filter 'historico-v6-*.csv' -File -ErrorAction SilentlyContinue)
    if ($arquivos.Count -eq 0) {
        Write-Host 'OneDrive compartilhado: aguardando registros dos notebooks.' -ForegroundColor DarkCyan
        return
    }

    $ultimosPorNotebook = @{}
    foreach ($arquivo in $arquivos) {
        try {
            foreach ($registro in (Import-Csv -LiteralPath $arquivo.FullName -ErrorAction Stop)) {
                if ([string]::IsNullOrWhiteSpace($registro.Identificador)) { continue }
                # Nao repetir neste bloco o proprio notebook; seus eventos ja aparecem acima.
                if ($registro.Identificador -eq $nodeTag) { continue }
                $data = [datetime]::MinValue
                if (-not [datetime]::TryParse($registro.DataHora, [ref]$data)) { continue }
                $chave = [string]$registro.Identificador
                if (-not $ultimosPorNotebook.ContainsKey($chave) -or $data -gt $ultimosPorNotebook[$chave].Data) {
                    $ultimosPorNotebook[$chave] = [pscustomobject]@{ Data=$data; Registro=$registro }
                }
            }
        } catch {
            # Um arquivo que esteja sendo sincronizado sera tentado novamente no proximo ciclo.
        }
    }

    if ($ultimosPorNotebook.Count -eq 0) {
        Write-Host 'OneDrive compartilhado: aguardando o primeiro registro do outro notebook.' -ForegroundColor DarkCyan
        return
    }

    foreach ($item in @($ultimosPorNotebook.Values | Sort-Object { $_.Registro.Dispositivo })) {
        $ultimo = $item.Registro
        $idadeMinutos = [math]::Max(0, ((Get-Date) - $item.Data).TotalMinutes)
        $idadeTexto = '{0:N1} min atras' -f $idadeMinutos
        if ($idadeMinutos -gt 5) {
            $estadoPeer = 'SEM COMUNICACAO'
            $corPeer = 'Red'
        } elseif ($idadeMinutos -gt 2) {
            $estadoPeer = 'ATRASADO'
            $corPeer = 'Yellow'
        } else {
            $estadoPeer = 'ATUALIZADO'
            $corPeer = 'Cyan'
        }
        $resumo = "COMPARTILHADO | $($ultimo.Dispositivo) | $($ultimo.WAN) $($ultimo.Operadora) | $($ultimo.Evento) | $idadeTexto | $estadoPeer"
        if ($ultimo.Evento -eq 'METRICAS') {
            $resumo += " | ping=$($ultimo.PingMedioMs)ms perda=$($ultimo.PerdaPct)% jitter=$($ultimo.JitterMs)ms"
        }
        Write-Host $resumo -ForegroundColor $corPeer
    }
}
function Medir-Internet {
    param([string[]]$Destinos = @('1.1.1.1','8.8.8.8'), [int]$AmostrasPorDestino = 5, [int]$TimeoutMs = 1200)
    $ping = New-Object System.Net.NetworkInformation.Ping
    $tempos = New-Object System.Collections.Generic.List[double]
    $total = 0
    try {
        foreach ($destino in $Destinos) {
            for ($i=0; $i -lt $AmostrasPorDestino; $i++) {
                $total++
                try {
                    $res = $ping.Send($destino, $TimeoutMs)
                    if ($res.Status -eq [System.Net.NetworkInformation.IPStatus]::Success) {
                        $tempos.Add([double]$res.RoundtripTime)
                    }
                } catch { }
                if ($i -lt ($AmostrasPorDestino-1)) { Start-Sleep -Milliseconds 250 }
            }
        }
    } finally { $ping.Dispose() }
    $sucesso = $tempos.Count
    $perda = [math]::Round((($total-$sucesso)/[double]$total)*100,1)
    if ($sucesso -gt 0) {
        $medio = [math]::Round((($tempos | Measure-Object -Average).Average),1)
        $maximo = [math]::Round((($tempos | Measure-Object -Maximum).Maximum),1)
    } else { $medio = $null; $maximo = $null }
    $diferencas = New-Object System.Collections.Generic.List[double]
    for ($j=1; $j -lt $tempos.Count; $j++) { $diferencas.Add([math]::Abs($tempos[$j]-$tempos[$j-1])) }
    if ($diferencas.Count -gt 0) { $jitter = [math]::Round((($diferencas | Measure-Object -Average).Average),1) } else { $jitter = $null }
    return [pscustomobject]@{ Total=$total; Sucessos=$sucesso; Perda=$perda; Medio=$medio; Maximo=$maximo; Jitter=$jitter }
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
function Hash-Sha256([string]$valor) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($valor)
        $hash = $sha.ComputeHash($bytes)
        return ([BitConverter]::ToString($hash)).Replace('-','').ToLowerInvariant()
    } finally { $sha.Dispose() }
}

function Obter-Senha {
    if (Test-Path $credFile) {
        try {
            $segura = Import-Clixml -Path $credFile
            if ($segura -isnot [securestring]) { throw 'Arquivo de credencial invalido.' }
            return $segura
        } catch {
            Write-Warning 'Nao foi possivel ler a senha salva. Sera solicitada novamente.'
        }
    }
    $segura = Read-Host 'Digite a senha de administrador do BE5000 (oculta)' -AsSecureString
    if ($segura.Length -eq 0) { throw 'Senha vazia.' }
    # DPAPI: arquivo so pode ser descriptografado pelo mesmo usuario no mesmo Windows.
    $segura | Export-Clixml -Path $credFile -Force
    Write-Host "Credencial protegida salva em: $credFile" -ForegroundColor Cyan
    return $segura
}

function Entrar-Roteador([securestring]$senhaSegura) {
    $ptr = [IntPtr]::Zero
    $senha = $null
    try {
        $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($senhaSegura)
        $senha = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr)
        $segundos = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        $aleatorio = Get-Random -Minimum 0 -Maximum 10000
        $nonce = "0_${deviceId}_${segundos}_${aleatorio}"
        $passwordHash = Hash-Sha256 ($nonce + (Hash-Sha256 ($senha + $loginKey)))
        $form = @{ username='admin'; password=$passwordHash; logtype='2'; nonce=$nonce }
        $resposta = Invoke-RestMethod -Uri $loginUrl -Method Post -Body $form -ContentType 'application/x-www-form-urlencoded; charset=UTF-8' -TimeoutSec 8 -ErrorAction Stop
        if ([string]$resposta.code -ne '0') { throw "Login recusado pelo roteador (codigo $($resposta.code))." }
        $novo = [string]$resposta.token
        if ($novo -notmatch '^[a-zA-Z0-9]{10,}$') { throw 'Login respondeu sem token valido.' }
        return $novo
    } finally {
        $senha = $null
        if ($ptr -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    }
}

function Autenticar-Com-Tentativas([securestring]$senhaSegura) {
    for ($tentativa=1; $tentativa -le 3; $tentativa++) {
        try { return Entrar-Roteador $senhaSegura }
        catch {
            Write-Warning "Login automatico falhou (tentativa $tentativa/3): $($_.Exception.Message)"
            if ($tentativa -lt 3) { Start-Sleep -Seconds 5 }
        }
    }
    return $null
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

Write-Host 'MONITOR DUAL WAN V7.2 INTEGRADA - Xiaomi BE5000 + OneDrive + Painel' -ForegroundColor Cyan
Write-Host 'Login automatico com senha protegida pelo Windows (DPAPI).'
$senhaAdmin = Obter-Senha
$token = Autenticar-Com-Tentativas $senhaAdmin
if (-not $token) {
    Write-Warning 'Nao foi possivel autenticar. Confira a senha e as constantes do firmware.'
    Write-Host 'Para redefinir a senha salva, exclua o arquivo senha-admin.dpapi.xml da pasta Monitor-BE5000 e execute novamente.'
    if ($null -ne $script:notifyIcon) { $script:notifyIcon.Visible=$false; $script:notifyIcon.Dispose() }
    return
}
Write-Host 'Autenticacao automatica concluida.' -ForegroundColor Green
Write-Host 'Pressione Ctrl+C para encerrar.' -ForegroundColor Yellow
Write-Host 'Nota: ERRO de consulta nao e considerado queda da operadora.' -ForegroundColor Yellow
Write-Host 'Logs individuais por notebook na pasta compartilhada do OneDrive; leitura do historico do outro notebook.' -ForegroundColor Yellow
Write-Host 'Resumo compartilhado: somente o registro mais recente de cada notebook remoto.' -ForegroundColor Yellow
Write-Host 'Acima de 2 min: ATRASADO; acima de 5 min: SEM COMUNICACAO. Historico CSV completo preservado.' -ForegroundColor Yellow
Write-Host 'Notificacoes usam o icone persistente na bandeja do Windows.' -ForegroundColor Yellow
Write-Host 'Se o token expirar, o monitor tentara renovar automaticamente.' -ForegroundColor Yellow
Write-Host ''
Write-Host 'Selecione a operadora que ESTE notebook deve testar:' -ForegroundColor Cyan
Write-Host '1 - Vivo (WAN1) - AlePCAcer'
Write-Host '2 - Claro (WAN2) - ASUS_ALE'
$escolha = Read-Host 'Digite 1 ou 2'
if ($escolha -eq '1') { $wanExterna='WAN1'; $operadoraExterna='Vivo Fibra' }
elseif ($escolha -eq '2') { $wanExterna='WAN2'; $operadoraExterna='Claro' }
else { throw 'Opcao invalida. Execute novamente e escolha 1 ou 2.' }
if ($escolha -eq '1') { $nodeName='AlePCAcer'; $nodeTag='VIVO-AlePCAcer' }
else { $nodeName='ASUS_ALE'; $nodeTag='CLARO-ASUS_ALE' }
$nodeTag = ($nodeTag + '-' + $env:COMPUTERNAME) -replace '[^a-zA-Z0-9_-]','_'
$logFile = Join-Path $sharedDir ('historico-v6-' + $nodeTag + '-' + (Get-Date -Format 'yyyy-MM') + '.csv')
if (-not (Test-Path -LiteralPath $logFile)) {
    '"DataHora","Dispositivo","Identificador","WAN","Operadora","Evento","PingMedioMs","PingMaximoMs","PerdaPct","JitterMs","FalhasConsecutivas","Detalhes"' | Set-Content -LiteralPath $logFile -Encoding UTF8
}
Write-Host "Pasta compartilhada OneDrive: $sharedDir" -ForegroundColor Cyan
Write-Host "Arquivo exclusivo deste notebook: $logFile" -ForegroundColor Cyan
Write-Host "Historico: $logFile" -ForegroundColor Cyan
Write-Host "Teste externo configurado: $operadoraExterna ($wanExterna)" -ForegroundColor Green
Write-Host 'Amostras: 5 pings para 1.1.1.1 e 5 para 8.8.8.8 a cada 30 segundos.' -ForegroundColor Yellow
Write-Host 'Jitter = media da diferenca absoluta entre RTTs consecutivos recebidos.' -ForegroundColor Yellow
$proximoTesteExterno = Get-Date
$falhasExternas = 0
$alertaExternoAtivo = $false

# Estado compartilhado do monitor, usado pelo painel e pelo temporizador.
$script:wanState = @{
    WAN1 = [pscustomobject]@{ Estado='INICIANDO'; Detalhe='Aguardando consulta'; Operadora='Vivo Fibra'; Ping=$null; Max=$null; Perda=$null; Jitter=$null; Respostas='--'; Atualizacao=$null }
    WAN2 = [pscustomobject]@{ Estado='INICIANDO'; Detalhe='Aguardando consulta'; Operadora='Claro'; Ping=$null; Max=$null; Perda=$null; Jitter=$null; Respostas='--'; Atualizacao=$null }
}
$script:peerState = [pscustomobject]@{ Nome='Aguardando outro notebook'; WAN='--'; Operadora='--'; Estado='AGUARDANDO'; Idade=$null; Ping=$null; Perda=$null; Jitter=$null; Evento='--' }
$script:wanRuntime = @(
    @{ id='WAN1'; nome='Vivo Fibra'; estado=$null; candidato=$null; repeticoes=0; inicioQueda=$null },
    @{ id='WAN2'; nome='Claro'; estado=$null; candidato=$null; repeticoes=0; inicioQueda=$null }
)
$script:falhasExternas = 0
$script:alertaExternoAtivo = $false
$script:proximoTesteExterno = Get-Date
$script:ultimoTesteExterno = 'Aguardando primeiro ciclo'
$script:ultimoCiclo = Get-Date
$script:uiBusy = $false
$script:token = $token
$script:senhaAdmin = $senhaAdmin
$script:wanExterna = $wanExterna
$script:operadoraExterna = $operadoraExterna
$script:Confirmacoes = $Confirmacoes

# Interface visual nativa do Windows; o monitor e o painel ficam no mesmo .ps1.
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Monitor Dual WAN V7 - Xiaomi BE5000'
$form.Size = New-Object System.Drawing.Size(900,650)
$form.MinimumSize = New-Object System.Drawing.Size(820,600)
$form.StartPosition = 'CenterScreen'
$form.BackColor = [System.Drawing.Color]::FromArgb(18,25,38)
$form.ForeColor = [System.Drawing.Color]::White
$form.Font = New-Object System.Drawing.Font('Segoe UI',10)
$form.Topmost = $false

function Add-PanelLabel($parent,[string]$text,[int]$x,[int]$y,[int]$w,[int]$h,[int]$size=10,[bool]$bold=$false,[System.Drawing.Color]$color=[System.Drawing.Color]::White) {
    $l=New-Object System.Windows.Forms.Label
    $l.Text=$text; $l.Location=New-Object System.Drawing.Point($x,$y); $l.Size=New-Object System.Drawing.Size($w,$h)
    $style=if($bold){[System.Drawing.FontStyle]::Bold}else{[System.Drawing.FontStyle]::Regular}
    $l.Font=New-Object System.Drawing.Font('Segoe UI',$size,$style)
    $l.ForeColor=$color; $l.BackColor=[System.Drawing.Color]::Transparent
    $parent.Controls.Add($l); return $l
}
function New-WanCard([string]$title,[int]$x) {
    $panel=New-Object System.Windows.Forms.Panel
    $panel.Location=New-Object System.Drawing.Point($x,92); $panel.Size=New-Object System.Drawing.Size(405,205)
    $panel.BackColor=[System.Drawing.Color]::FromArgb(31,43,61)
    $panel.BorderStyle=[System.Windows.Forms.BorderStyle]::FixedSingle
    $form.Controls.Add($panel)
    $null=Add-PanelLabel $panel $title 16 12 250 30 16 $true
    $status=Add-PanelLabel $panel '● INICIANDO' 16 48 360 28 15 $true ([System.Drawing.Color]::Khaki)
    $oper=Add-PanelLabel $panel '' 16 80 360 22 10 $false ([System.Drawing.Color]::LightGray)
    $ping=Add-PanelLabel $panel 'Ping médio: --' 16 111 180 24 11 $true
    $loss=Add-PanelLabel $panel 'Perda: --' 210 111 170 24 11 $true
    $jitter=Add-PanelLabel $panel 'Jitter: --' 16 143 180 24 11 $true
    $max=Add-PanelLabel $panel 'Máximo: --' 210 143 170 24 11 $true
    $detail=Add-PanelLabel $panel 'Teste externo aguardando' 16 174 370 20 9 $false ([System.Drawing.Color]::Silver)
    return [pscustomobject]@{Panel=$panel;Status=$status;Operadora=$oper;Ping=$ping;Loss=$loss;Jitter=$jitter;Max=$max;Detail=$detail}
}
$null=Add-PanelLabel $form 'MONITOR DUAL WAN' 24 18 520 42 23 $true
$null=Add-PanelLabel $form ("Xiaomi BE5000  |  Notebook: $nodeName  |  Teste externo: $operadoraExterna ($wanExterna)") 26 59 820 22 10 $false ([System.Drawing.Color]::LightSteelBlue)
$script:cardWan1=New-WanCard 'WAN 1 — VIVO FIBRA' 24
$script:cardWan2=New-WanCard 'WAN 2 — CLARO' 450

$peerPanel=New-Object System.Windows.Forms.Panel
$peerPanel.Location=New-Object System.Drawing.Point(24,315); $peerPanel.Size=New-Object System.Drawing.Size(831,130)
$peerPanel.BackColor=[System.Drawing.Color]::FromArgb(31,43,61); $peerPanel.BorderStyle=[System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($peerPanel)
$null=Add-PanelLabel $peerPanel 'SINCRONIZAÇÃO / OUTRO NOTEBOOK' 16 10 600 26 13 $true
$script:peerStatus=Add-PanelLabel $peerPanel 'Aguardando primeiro registro do outro notebook...' 16 43 790 25 12 $true ([System.Drawing.Color]::Khaki)
$script:peerMetrics=Add-PanelLabel $peerPanel 'Métricas compartilhadas: --' 16 76 790 22 10 $false ([System.Drawing.Color]::LightGray)

$infoPanel=New-Object System.Windows.Forms.Panel
$infoPanel.Location=New-Object System.Drawing.Point(24,460); $infoPanel.Size=New-Object System.Drawing.Size(831,105)
$infoPanel.BackColor=[System.Drawing.Color]::FromArgb(24,35,51); $form.Controls.Add($infoPanel)
$null=Add-PanelLabel $infoPanel 'ATIVIDADE DO MONITOR' 16 10 500 24 12 $true
$script:activity=Add-PanelLabel $infoPanel 'Autenticação concluída. Monitoramento iniciado.' 16 42 790 24 10 $false ([System.Drawing.Color]::LightGray)
$script:lastExternal=Add-PanelLabel $infoPanel 'Próximo teste externo: em até 30 segundos' 16 70 790 20 9 $false ([System.Drawing.Color]::Silver)
$null=Add-PanelLabel $form 'Atualização local: 5 s  |  Testes externos: 30 s  |  Alertas: 3 ciclos sem resposta' 26 575 810 22 9 $false ([System.Drawing.Color]::Gray)

function Set-Card($card,$state) {
    $estado=[string]$state.Estado
    switch ($estado) {
        'ONLINE' { $card.Status.Text='● ONLINE'; $card.Status.ForeColor=[System.Drawing.Color]::LimeGreen }
        'OFFLINE' { $card.Status.Text='● OFFLINE'; $card.Status.ForeColor=[System.Drawing.Color]::Tomato }
        'ERRO' { $card.Status.Text='● SEM LEITURA'; $card.Status.ForeColor=[System.Drawing.Color]::Khaki }
        default { $card.Status.Text="● $estado"; $card.Status.ForeColor=[System.Drawing.Color]::Khaki }
    }
    $card.Operadora.Text=$state.Detalhe
    if ($null -ne $state.Ping -and $state.Ping -ne '') { $card.Ping.Text="Ping médio: $($state.Ping) ms" } else { $card.Ping.Text='Ping médio: --' }
    if ($null -ne $state.Perda -and -not [string]::IsNullOrWhiteSpace([string]$state.Perda)) { $card.Loss.Text="Perda: $($state.Perda)%" } else { $card.Loss.Text='Perda: --' }
    if ($null -ne $state.Jitter -and $state.Jitter -ne '') { $card.Jitter.Text="Jitter: $($state.Jitter) ms" } else { $card.Jitter.Text='Jitter: --' }
    if ($null -ne $state.Max -and $state.Max -ne '') { $card.Max.Text="Máximo: $($state.Max) ms" } else { $card.Max.Text='Máximo: --' }
    $card.Detail.Text=$state.Respostas
}
function Atualizar-Painel {
    # Combina as metricas locais com as metricas recebidas do outro notebook.
    # Cada notebook testa uma WAN diferente; assim, os dois cartoes ficam completos.
    $estadoWan1 = [pscustomobject]@{
        Estado=$script:wanState.WAN1.Estado; Detalhe=$script:wanState.WAN1.Detalhe
        Ping=$script:wanState.WAN1.Ping; Max=$script:wanState.WAN1.Max
        Perda=$script:wanState.WAN1.Perda; Jitter=$script:wanState.WAN1.Jitter
        Respostas=$script:wanState.WAN1.Respostas
    }
    $estadoWan2 = [pscustomobject]@{
        Estado=$script:wanState.WAN2.Estado; Detalhe=$script:wanState.WAN2.Detalhe
        Ping=$script:wanState.WAN2.Ping; Max=$script:wanState.WAN2.Max
        Perda=$script:wanState.WAN2.Perda; Jitter=$script:wanState.WAN2.Jitter
        Respostas=$script:wanState.WAN2.Respostas
    }
    $peer=$script:peerState
    if ($peer.EventoMetricas -and $peer.WAN -eq 'WAN1') {
        $estadoWan1.Ping=$peer.Ping; $estadoWan1.Max=$peer.Max
        $estadoWan1.Perda=$peer.Perda; $estadoWan1.Jitter=$peer.Jitter
        $estadoWan1.Respostas="Respostas: $($peer.Respostas) | via $($peer.Nome)"
    } elseif ($peer.EventoMetricas -and $peer.WAN -eq 'WAN2') {
        $estadoWan2.Ping=$peer.Ping; $estadoWan2.Max=$peer.Max
        $estadoWan2.Perda=$peer.Perda; $estadoWan2.Jitter=$peer.Jitter
        $estadoWan2.Respostas="Respostas: $($peer.Respostas) | via $($peer.Nome)"
    }
    Set-Card $script:cardWan1 $estadoWan1
    Set-Card $script:cardWan2 $estadoWan2
    switch ($peer.Estado) {
        'ATUALIZADO' { $script:peerStatus.Text="● ATUALIZADO — $($peer.Nome) | $([math]::Round($peer.Idade,1)) min atrás"; $script:peerStatus.ForeColor=[System.Drawing.Color]::LimeGreen }
        'ATRASADO' { $script:peerStatus.Text="● ATRASADO — $($peer.Nome) | $([math]::Round($peer.Idade,1)) min atrás"; $script:peerStatus.ForeColor=[System.Drawing.Color]::Gold }
        'SEM COMUNICACAO' { $script:peerStatus.Text="● SEM COMUNICAÇÃO — $($peer.Nome) | $([math]::Round($peer.Idade,1)) min atrás"; $script:peerStatus.ForeColor=[System.Drawing.Color]::Tomato }
        default { $script:peerStatus.Text='● Aguardando primeiro registro do outro notebook'; $script:peerStatus.ForeColor=[System.Drawing.Color]::Khaki }
    }
    $script:peerMetrics.Text="Último registro: $($peer.WAN) $($peer.Operadora) | Evento: $($peer.Evento) | Ping: $($peer.Ping) ms | Perda: $($peer.Perda)% | Jitter: $($peer.Jitter) ms"
    $script:lastExternal.Text="Último teste externo: $script:ultimoTesteExterno"
}
function Ler-UltimoCompartilhado {
    $arquivos=@(Get-ChildItem -LiteralPath $sharedDir -Filter 'historico-v6-*.csv' -File -ErrorAction SilentlyContinue | Where-Object { $_.FullName -ne $logFile })
    $maisNovo=$null
    $ultimaMetrica=$null
    foreach($arquivo in $arquivos) {
        try {
            $regs=Import-Csv -LiteralPath $arquivo.FullName -ErrorAction Stop
            foreach($reg in $regs) {
                if([string]::IsNullOrWhiteSpace($reg.DataHora)){continue}
                $dt=[datetime]::MinValue
                if(-not [datetime]::TryParse($reg.DataHora,[ref]$dt)){continue}
                if($null -eq $maisNovo -or $dt -gt $maisNovo.Data){$maisNovo=[pscustomobject]@{Data=$dt;Registro=$reg}}
                if($reg.Evento -eq 'METRICAS' -and $null -ne $reg.PingMedioMs -and $reg.PingMedioMs -ne '') {
                    if($null -eq $ultimaMetrica -or $dt -gt $ultimaMetrica.Data){$ultimaMetrica=[pscustomobject]@{Data=$dt;Registro=$reg}}
                }
            }
        } catch { }
    }
    if($null -eq $maisNovo){$script:peerState=[pscustomobject]@{Nome='Aguardando outro notebook';WAN='--';Operadora='--';Estado='AGUARDANDO';Idade=$null;Ping='--';Max='--';Perda='--';Jitter='--';Respostas='--';Evento='--';EventoMetricas=$false};return}
    $r=$maisNovo.Registro; $idade=[math]::Max(0,((Get-Date)-$maisNovo.Data).TotalMinutes)
    $estado=if($idade -gt 5){'SEM COMUNICACAO'}elseif($idade -gt 2){'ATRASADO'}else{'ATUALIZADO'}
    $mr=$null
    if($null -ne $ultimaMetrica){$mr=$ultimaMetrica.Registro}
    $temMetricas=($null -ne $mr)
    $wanMetricas=if($temMetricas){$mr.WAN}else{$r.WAN}
    $opMetricas=if($temMetricas){$mr.Operadora}else{$r.Operadora}
    $respostas='--'
    if($temMetricas -and $mr.Detalhes -match 'respostas=([^; ]+)'){$respostas=$Matches[1]}
    $script:peerState=[pscustomobject]@{
        Nome=$r.Dispositivo;WAN=$wanMetricas;Operadora=$opMetricas;Estado=$estado;Idade=$idade
        Ping=$(if($temMetricas){$mr.PingMedioMs}else{'--'});Max=$(if($temMetricas){$mr.PingMaximoMs}else{'--'})
        Perda=$(if($temMetricas){$mr.PerdaPct}else{'--'});Jitter=$(if($temMetricas){$mr.JitterMs}else{'--'})
        Respostas=$respostas;Evento=$r.Evento;EventoMetricas=$temMetricas
    }
}

# Timer WinForms mantém a janela responsiva e executa as mesmas rotinas da V6.1.
# Evita duas instancias simultaneas no mesmo Windows.
$script:instanceMutex = New-Object System.Threading.Mutex($false, 'Local\MonitorDualWAN_BE5000')
$script:ownsMutex = $false
try { $script:ownsMutex = $script:instanceMutex.WaitOne(0, $false) } catch { $script:ownsMutex = $false }
if (-not $script:ownsMutex) {
    [System.Windows.Forms.MessageBox]::Show('O Monitor Dual WAN ja esta aberto neste notebook. Use a janela existente para evitar duas instancias.', 'Monitor Dual WAN', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    $script:instanceMutex.Dispose()
    return
}

# Ctrl+C passa a solicitar encerramento normal, sem interromper o pipeline
# que hospeda os eventos do Windows Forms.
$script:shutdownRequested = $false
$script:cancelKeyHandler = [System.ConsoleCancelEventHandler]{
    param($sender, $eventArgs)
    $eventArgs.Cancel = $true
    $script:shutdownRequested = $true
}
[Console]::add_CancelKeyPress($script:cancelKeyHandler)

$timer=New-Object System.Windows.Forms.Timer
$timer.Interval=[math]::Max(1000,($IntervaloSegundos*1000))
$timer.Add_Tick({
    if ($script:shutdownRequested) {
        try { $timer.Stop(); $form.Close() } catch { }
        return
    }
    if($script:uiBusy){return}
    $script:uiBusy=$true
    try {
        $sessaoExpirada=$false
        foreach($w in $script:wanRuntime) {
            $r=Consultar $w.id $script:token
            if($r.estado -eq 'TOKEN_EXPIRADO'){$sessaoExpirada=$true;break}
            $script:wanState[$w.id].Estado=$r.estado
            $script:wanState[$w.id].Detalhe=$r.detalhe
            $script:wanState[$w.id].Atualizacao=Get-Date
            if($r.estado -eq 'ERRO'){continue}
            if($null -eq $w.estado){$w.estado=$r.estado;Registrar $w.id $w.nome 'INICIAL' "$($r.estado); $($r.detalhe)";continue}
            if($r.estado -eq $w.estado){$w.candidato=$null;$w.repeticoes=0;continue}
            if($w.candidato -eq $r.estado){$w.repeticoes++}else{$w.candidato=$r.estado;$w.repeticoes=1}
            if($w.repeticoes -ge $script:Confirmacoes){
                $w.estado=$r.estado;$w.candidato=$null;$w.repeticoes=0
                if($r.estado -eq 'OFFLINE'){
                    $w.inicioQueda=Get-Date;$msg="$($w.nome) ($($w.id)) perdeu a conexão WAN. $($r.detalhe)"
                    Registrar $w.id $w.nome 'QUEDA' $msg;Notificar 'BE5000 - Queda de WAN' $msg
                    $script:activity.Text="ALERTA: $msg";$script:activity.ForeColor=[System.Drawing.Color]::Tomato
                }else{
                    $duracao='duração desconhecida';if($null -ne $w.inicioQueda){$duracao=('{0:n0} segundos' -f ((Get-Date)-$w.inicioQueda).TotalSeconds)}
                    $w.inicioQueda=$null;$msg="$($w.nome) ($($w.id)) voltou. $duracao. $($r.detalhe)"
                    Registrar $w.id $w.nome 'RESTABELECIDA' $msg;Notificar 'BE5000 - WAN restabelecida' $msg
                    $script:activity.Text="RECUPERADA: $msg";$script:activity.ForeColor=[System.Drawing.Color]::LimeGreen
                }
            }
        }
        if($sessaoExpirada){
            Registrar '-' '-' 'SESSAO_EXPIRADA' 'Roteador recusou a autenticação; tentando renovar'
            $novoToken=Autenticar-Com-Tentativas $script:senhaAdmin
            if($novoToken){$script:token=$novoToken;Registrar '-' '-' 'SESSAO_RENOVADA' 'Token renovado automaticamente';$script:activity.Text='Token renovado automaticamente.'}
            else{Registrar '-' '-' 'FALHA_AUTENTICACAO' 'Não foi possível renovar a sessão';Notificar 'BE5000 - Autenticação falhou' 'Verifique a senha ou a conexão com o roteador.'}
        }
        if((Get-Date) -ge $script:proximoTesteExterno){
            $m=Medir-Internet;$hora=Get-Date -Format 'HH:mm:ss'
            $estadoMetricas=$script:wanState[$script:wanExterna]
            $estadoMetricas.Ping=$m.Medio;$estadoMetricas.Max=$m.Maximo;$estadoMetricas.Perda=$m.Perda;$estadoMetricas.Jitter=$m.Jitter
            $estadoMetricas.Respostas="Respostas: $($m.Sucessos)/$($m.Total) | Destinos: 1.1.1.1 e 8.8.8.8"
            if($m.Sucessos -eq 0){
                $script:falhasExternas++;$det="Nenhuma resposta ICMP; perda=$($m.Perda)% em $($m.Total) amostras"
                Registrar-Metrica $script:wanExterna $script:operadoraExterna 'TESTE_EXTERNO_FALHA' '' '' $m.Perda '' $script:falhasExternas $det
                $script:ultimoTesteExterno="$hora | SEM RESPOSTA | falhas consecutivas=$script:falhasExternas"
                if($script:falhasExternas -ge 3 -and -not $script:alertaExternoAtivo){$script:alertaExternoAtivo=$true;$msg="$script:operadoraExterna ($script:wanExterna) sem resposta em 3 testes consecutivos.";Registrar-Metrica $script:wanExterna $script:operadoraExterna 'ALERTA_3_FALHAS' '' '' $m.Perda '' $script:falhasExternas $msg;Notificar 'BE5000 - Falha externa' $msg;$script:activity.Text=$msg;$script:activity.ForeColor=[System.Drawing.Color]::Tomato}
            }else{
                $script:falhasExternas=0;$det="respostas=$($m.Sucessos)/$($m.Total); destino=1.1.1.1 e 8.8.8.8"
                Registrar-Metrica $script:wanExterna $script:operadoraExterna 'METRICAS' $m.Medio $m.Maximo $m.Perda $m.Jitter 0 $det
                $script:ultimoTesteExterno="$hora | média=$($m.Medio) ms | perda=$($m.Perda)% | jitter=$($m.Jitter) ms | respostas=$($m.Sucessos)/$($m.Total)"
                if($script:alertaExternoAtivo){$script:alertaExternoAtivo=$false;Registrar-Metrica $script:wanExterna $script:operadoraExterna 'TESTE_RESTABELECIDO' $m.Medio $m.Maximo $m.Perda $m.Jitter 0 'Testes externos restabelecidos';Notificar 'BE5000 - Internet restabelecida' "$script:operadoraExterna voltou a responder."}
            }
            $script:proximoTesteExterno=(Get-Date).AddSeconds(30)
        }
        Ler-UltimoCompartilhado
        Atualizar-Painel
    } catch [System.Management.Automation.PipelineStoppedException] {
        # Encerramento/interrupcao durante um callback: nao deixar a excecao
        # escapar para o Windows Forms.
        $script:shutdownRequested = $true
        try { $timer.Stop(); if (-not $form.IsDisposed) { $form.Close() } } catch { }
    } catch {
        $script:activity.Text = "Erro no ciclo: $($_.Exception.Message)"
        $script:activity.ForeColor = [System.Drawing.Color]::Tomato
    } finally { $script:uiBusy = $false }
})
$form.Add_Shown({$timer.Start();$form.Activate()})
$form.Add_FormClosing({$script:shutdownRequested=$true;$timer.Stop()})
$form.Add_FormClosed({
    $timer.Stop()
    if($null -ne $script:notifyIcon){$script:notifyIcon.Visible=$false;$script:notifyIcon.Dispose()}
})
try {
    Atualizar-Painel
    [void]$form.ShowDialog()
} finally {
    $script:shutdownRequested = $true
    try { $timer.Stop(); $timer.Dispose() } catch { }
    try { [Console]::remove_CancelKeyPress($script:cancelKeyHandler) } catch { }
    if ($null -ne $script:notifyIcon) {
        try { $script:notifyIcon.Visible=$false; $script:notifyIcon.Dispose() } catch { }
    }
    if ($script:ownsMutex) {
        try { $script:instanceMutex.ReleaseMutex() } catch { }
    }
    if ($null -ne $script:instanceMutex) { $script:instanceMutex.Dispose() }
}
