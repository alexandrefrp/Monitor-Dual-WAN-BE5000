# Monitor Dual WAN Xiaomi BE5000 V8.4 eventos + status atual - painel no PowerShell + OneDrive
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
        $soma = 0.0; $maximo = 0.0
        foreach ($t in $tempos) { $soma += $t; if ($t -gt $maximo) { $maximo = $t } }
        $medio = [math]::Round(($soma / $sucesso),1)
        $maximo = [math]::Round($maximo,1)
    } else { $medio = $null; $maximo = $null }
    $somaDiferencas = 0.0; $qtdDiferencas = 0
    for ($j=1; $j -lt $tempos.Count; $j++) { $somaDiferencas += [math]::Abs($tempos[$j]-$tempos[$j-1]); $qtdDiferencas++ }
    if ($qtdDiferencas -gt 0) { $jitter = [math]::Round(($somaDiferencas / $qtdDiferencas),1) } else { $jitter = $null }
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

Write-Host 'MONITOR DUAL WAN V8 - PAINEL NO POWERSHELL + ONEDRIVE' -ForegroundColor Cyan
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
Write-Host 'CSV de eventos por notebook; painel remoto consome o JSON de status atual.' -ForegroundColor Yellow
Write-Host 'V8.4: CSV somente com erros/transicoes; status atual em JSON separado, sobrescrito.' -ForegroundColor Yellow
Write-Host 'Painel remoto: leitura do JSON atual a cada 30s. CSV antigo preservado sem alteracoes.' -ForegroundColor Yellow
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
$logFile = Join-Path $sharedDir ('eventos-v8-' + $nodeTag + '-' + (Get-Date -Format 'yyyy-MM') + '.csv')
$statusFile = Join-Path $sharedDir ('status-atual-' + $nodeTag + '.json')
$script:statusFile = $statusFile
$script:ultimoStatusGravado = ''
$script:proximoHeartbeatStatus = Get-Date
$script:estadoExterno = 'NORMAL'
$script:ultimoResumoExterno = [pscustomobject]@{ Ping=$null; Max=$null; Perda=$null; Jitter=$null; Respostas='--'; Atualizacao=$null }
if (-not (Test-Path -LiteralPath $logFile)) {
    '"DataHora","Dispositivo","Identificador","WAN","Operadora","Evento","PingMedioMs","PingMaximoMs","PerdaPct","JitterMs","FalhasConsecutivas","Detalhes"' | Set-Content -LiteralPath $logFile -Encoding UTF8
}
Write-Host "Pasta compartilhada OneDrive: $sharedDir" -ForegroundColor Cyan
Write-Host "Arquivo exclusivo deste notebook: $logFile" -ForegroundColor Cyan
Write-Host "Historico: $logFile" -ForegroundColor Cyan
Write-Host "Teste externo configurado: $operadoraExterna ($wanExterna)" -ForegroundColor Green
Write-Host 'Amostras: 5 pings para 1.1.1.1 e 5 para 8.8.8.8 a cada 30 segundos.' -ForegroundColor Yellow
Write-Host 'Jitter = media da diferenca absoluta entre RTTs consecutivos recebidos.' -ForegroundColor Yellow
Write-Host 'V8.4: logs por evento; arquivo JSON remoto mantem somente o estado mais recente.' -ForegroundColor DarkGray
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
$script:ultimoErroCiclo = ''
$script:ultimoCiclo = Get-Date
$script:uiBusy = $false
$script:token = $token
$script:senhaAdmin = $senhaAdmin
$script:wanExterna = $wanExterna
$script:operadoraExterna = $operadoraExterna
$script:Confirmacoes = $Confirmacoes

# Painel de linha de comando: sem janela Windows Forms e sem temporizador de UI.
# O desenho e atualizado na propria janela do PowerShell, sem acumular linhas.
$script:wanState = @{
    WAN1 = [pscustomobject]@{ Estado='INICIANDO'; Detalhe='Aguardando consulta'; Operadora='Vivo Fibra'; Ping=$null; Max=$null; Perda=$null; Jitter=$null; Respostas='--'; Atualizacao=$null }
    WAN2 = [pscustomobject]@{ Estado='INICIANDO'; Detalhe='Aguardando consulta'; Operadora='Claro'; Ping=$null; Max=$null; Perda=$null; Jitter=$null; Respostas='--'; Atualizacao=$null }
}
$script:peerState = [pscustomobject]@{ Nome='Aguardando outro notebook'; WAN='--'; Operadora='--'; Estado='AGUARDANDO'; Idade=$null; Ping='--'; Max='--'; Perda='--'; Jitter='--'; Respostas='--'; Evento='--'; EventoMetricas=$false }
$script:wanRuntime = @(
    @{ id='WAN1'; nome='Vivo Fibra'; estado=$null; candidato=$null; repeticoes=0; inicioQueda=$null },
    @{ id='WAN2'; nome='Claro'; estado=$null; candidato=$null; repeticoes=0; inicioQueda=$null }
)
$script:falhasExternas = 0
$script:alertaExternoAtivo = $false
$script:proximoTesteExterno = Get-Date
$script:ultimoTesteExterno = 'Aguardando primeiro ciclo'
$script:ultimoErroCiclo = ''
$script:token = $token
$script:senhaAdmin = $senhaAdmin
$script:wanExterna = $wanExterna
$script:operadoraExterna = $operadoraExterna
$script:Confirmacoes = $Confirmacoes

$script:proximaLeituraCompartilhada = Get-Date
function Gravar-StatusAtual {
    # Publica um snapshot pequeno. Grava quando algo muda ou a cada 30s como heartbeat.
    $wan1=$script:wanState['WAN1']; $wan2=$script:wanState['WAN2']
    $snapshot=[ordered]@{
        DataHora=(Get-Date).ToString('o')
        Dispositivo=$nodeName
        Identificador=$nodeTag
        WANExterna=$script:wanExterna
        OperadoraExterna=$script:operadoraExterna
        WAN1=[ordered]@{ Estado=$wan1.Estado; Detalhe=$wan1.Detalhe }
        WAN2=[ordered]@{ Estado=$wan2.Estado; Detalhe=$wan2.Detalhe }
        Metricas=[ordered]@{
            Ping=$script:ultimoResumoExterno.Ping
            Max=$script:ultimoResumoExterno.Max
            Perda=$script:ultimoResumoExterno.Perda
            Jitter=$script:ultimoResumoExterno.Jitter
            Respostas=$script:ultimoResumoExterno.Respostas
            Atualizacao=if($script:ultimoResumoExterno.Atualizacao){$script:ultimoResumoExterno.Atualizacao.ToString('o')}else{$null}
        }
        EstadoExterno=$script:estadoExterno
        FalhasConsecutivas=$script:falhasExternas
        UltimoTeste=$script:ultimoTesteExterno
    }
    $json=$snapshot | ConvertTo-Json -Depth 6 -Compress
    $assinatura=($json -replace '"DataHora":"[^"]+"','"DataHora":"TIMESTAMP"')
    $agora=Get-Date
    if($assinatura -eq $script:ultimoStatusGravado -and $agora -lt $script:proximoHeartbeatStatus){ return }
    $temp=$script:statusFile + '.tmp'
    try {
        [System.IO.File]::WriteAllText($temp,$json,(New-Object System.Text.UTF8Encoding($false)))
        if(Test-Path -LiteralPath $script:statusFile){
            try { [System.IO.File]::Replace($temp,$script:statusFile,$null) }
            catch { Move-Item -LiteralPath $temp -Destination $script:statusFile -Force }
        } else { Move-Item -LiteralPath $temp -Destination $script:statusFile -Force }
        $script:ultimoStatusGravado=$assinatura
        $script:proximoHeartbeatStatus=$agora.AddSeconds(30)
    } catch {
        if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue}
    }
}
function Ler-UltimoCompartilhado {
    # Lê apenas o JSON de estado atual do outro notebook; não importa CSV histórico.
    $agora=Get-Date
    if($agora -lt $script:proximaLeituraCompartilhada){return}
    $script:proximaLeituraCompartilhada=$agora.AddSeconds(30)
    $arquivos=@(Get-ChildItem -LiteralPath $sharedDir -Filter 'status-atual-*.json' -File -ErrorAction SilentlyContinue)
    $candidatos=@()
    foreach($arquivo in $arquivos){
        if($arquivo.FullName -eq $script:statusFile){continue}
        try{
            $obj=Get-Content -LiteralPath $arquivo.FullName -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            if([string]::IsNullOrWhiteSpace([string]$obj.Identificador) -or $obj.Identificador -eq $nodeTag){continue}
            $dt=[datetime]::MinValue
            if(-not [datetime]::TryParse([string]$obj.DataHora,[ref]$dt)){continue}
            $candidatos+= [pscustomobject]@{ Dados=$obj; Data=$dt }
        }catch{}
    }
    if($candidatos.Count -eq 0){
        $script:peerState=[pscustomobject]@{Nome='Aguardando outro notebook';WAN='--';Operadora='--';Estado='AGUARDANDO';Idade=$null;Ping='--';Max='--';Perda='--';Jitter='--';Respostas='--';Evento='--';EventoMetricas=$false}
        return
    }
    $n=$candidatos | Sort-Object Data -Descending | Select-Object -First 1
    $o=$n.Dados
    $idade=[math]::Max(0,((Get-Date)-$n.Data).TotalMinutes)
    $estado=if($idade -gt 5){'SEM COMUNICACAO'}elseif($idade -gt 2){'ATRASADO'}else{'ATUALIZADO'}
    $m=$o.Metricas
    $temMetrica=($null -ne $m -and $null -ne $m.Atualizacao)
    $ping='--';$max='--';$perda='--';$jitter='--';$respostas='--'
    if($temMetrica){
        $ping=Converter-NumeroSeguro $m.Ping
        $max=Converter-NumeroSeguro $m.Max
        $perda=Converter-NumeroSeguro $m.Perda
        $jitter=Converter-NumeroSeguro $m.Jitter
        $respostas=[string]$m.Respostas
    }
    $script:peerState=[pscustomobject]@{
        Nome=[string]$o.Dispositivo;WAN=[string]$o.WANExterna;Operadora=[string]$o.OperadoraExterna
        Estado=$estado;Idade=$idade;Ping=$ping;Max=$max;Perda=$perda;Jitter=$jitter
        Respostas=$respostas;Evento=[string]$o.EstadoExterno;EventoMetricas=$temMetrica
    }
}

function Converter-NumeroSeguro($valor) {
    if ($null -eq $valor -or [string]::IsNullOrWhiteSpace([string]$valor)) { return $null }
    $texto = ([string]$valor).Trim()
    $numero = 0.0
    # Se houver ponto sem virgula, trata ponto como decimal (CSV en-US), evitando
    # que o Windows pt-BR interprete 19.4 como 194 por causa do separador de milhar.
    if ($texto.Contains('.') -and -not $texto.Contains(',')) {
        if ([double]::TryParse($texto,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$numero)) { return $numero }
    }
    if ($texto.Contains(',') -and -not $texto.Contains('.')) {
        if ([double]::TryParse($texto,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::GetCultureInfo('pt-BR'),[ref]$numero)) { return $numero }
    }
    if ([double]::TryParse($texto,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture,[ref]$numero)) { return $numero }
    return $null
}
function Texto-Metrica($valor,[string]$sufixo='') {
    $numero = Converter-NumeroSeguro $valor
    if ($null -eq $numero) { return '--' }
    # Zero e um resultado valido: deve aparecer como 0%, nunca como dado ausente.
    return (('{0:N1}{1}' -f $numero,$sufixo) -replace ',0(?=\D|$)','')
}
function Desenhar-Painel {
    Clear-Host
    $agora=Get-Date -Format 'dd/MM/yyyy HH:mm:ss'
    Write-Host ('=' * 78) -ForegroundColor DarkCyan
    Write-Host ' MONITOR DUAL WAN V8.4  |  XIAOMI BE5000' -ForegroundColor Cyan
    Write-Host " Notebook: $nodeName  |  Teste externo: $operadoraExterna ($wanExterna)  |  $agora" -ForegroundColor Gray
    Write-Host ('=' * 78) -ForegroundColor DarkCyan
    foreach($id in @('WAN1','WAN2')) {
        $s=$script:wanState[$id]
        $ping=$s.Ping; $perda=$s.Perda; $jitter=$s.Jitter; $maximo=$s.Max; $respostas=$s.Respostas
        # Se este notebook mede a outra WAN, aproveita as métricas sincronizadas pelo parceiro.
        if($script:peerState.WAN -eq $id -and $script:peerState.EventoMetricas){
            $ping=$script:peerState.Ping; $perda=$script:peerState.Perda; $jitter=$script:peerState.Jitter; $maximo=$script:peerState.Max
            $respostas="Respostas: $($script:peerState.Respostas) | via $($script:peerState.Nome)"
        }
        $titulo=if($id -eq 'WAN1'){'WAN 1 — VIVO FIBRA'}else{'WAN 2 — CLARO'}
        $cor=if($s.Estado -eq 'ONLINE'){'Green'}elseif($s.Estado -eq 'OFFLINE'){'Red'}else{'Yellow'}
        Write-Host "`n $titulo" -ForegroundColor White
        Write-Host ("   ● {0}   {1}" -f $s.Estado,$s.Detalhe) -ForegroundColor $cor
        Write-Host ("   Ping médio: {0}   Perda: {1}   Jitter: {2}   Máximo: {3}" -f (Texto-Metrica $ping ' ms'),(Texto-Metrica $perda '%'),(Texto-Metrica $jitter ' ms'),(Texto-Metrica $maximo ' ms')) -ForegroundColor Gray
        Write-Host ("   {0}" -f $respostas) -ForegroundColor DarkGray
    }
    Write-Host "`n" ('-' * 78) -ForegroundColor DarkCyan
    Write-Host ' SINCRONIZAÇÃO / OUTRO NOTEBOOK' -ForegroundColor Cyan
    $p=$script:peerState
    $pcor=if($p.Estado -eq 'ATUALIZADO'){'Green'}elseif($p.Estado -eq 'ATRASADO'){'Yellow'}elseif($p.Estado -eq 'SEM COMUNICACAO'){'Red'}else{'DarkGray'}
    $idade=if($null -ne $p.Idade){'{0:N1} min atrás' -f $p.Idade}else{'sem registro'}
    Write-Host ("   ● {0} — {1} | {2}" -f $p.Estado,$p.Nome,$idade) -ForegroundColor $pcor
    Write-Host ("   Último registro: {0} {1} | Evento: {2} | Ping: {3} | Perda: {4} | Jitter: {5}" -f $p.WAN,$p.Operadora,$p.Evento,(Texto-Metrica $p.Ping " ms"),(Texto-Metrica $p.Perda "%"),(Texto-Metrica $p.Jitter " ms")) -ForegroundColor Gray
    Write-Host "`n" ('-' * 78) -ForegroundColor DarkCyan
    Write-Host ' ATIVIDADE DO MONITOR' -ForegroundColor Cyan
    Write-Host "   Último teste externo: $script:ultimoTesteExterno" -ForegroundColor White
    Write-Host ("   Falhas consecutivas sem resposta: {0}/3" -f $script:falhasExternas) -ForegroundColor $(if($script:falhasExternas -gt 0){'Yellow'}else{'Green'})
    Write-Host "   Consulta WAN: a cada $IntervaloSegundos s | Teste externo: a cada 30 s | Amostras: 10" -ForegroundColor DarkGray
    Write-Host "   Log de eventos: $logFile" -ForegroundColor DarkGray
    if ($script:ultimoErroCiclo) { Write-Host "   ERRO: $script:ultimoErroCiclo" -ForegroundColor Red }
    Write-Host "`n   Ctrl+C para encerrar. As regras de roteamento dos Xbox não são alteradas." -ForegroundColor Yellow
}

# Evita duas instâncias no mesmo Windows.
$script:instanceMutex = New-Object System.Threading.Mutex($false, 'Local\MonitorDualWAN_BE5000')
$script:ownsMutex = $false
try { $script:ownsMutex = $script:instanceMutex.WaitOne(0, $false) } catch { $script:ownsMutex = $false }
if (-not $script:ownsMutex) {
    Write-Warning 'O Monitor Dual WAN já está aberto neste notebook. Feche a outra instância antes de iniciar.'
    $script:instanceMutex.Dispose()
    return
}

try {
    Write-Host "`nPainel iniciado. Atualização a cada $IntervaloSegundos segundos." -ForegroundColor Green
    Gravar-StatusAtual
    while ($true) {
        $inicioCiclo=Get-Date
        try {
            $sessaoExpirada=$false
            foreach($w in $script:wanRuntime) {
                $r=Consultar $w.id $script:token
                if($r.estado -eq 'TOKEN_EXPIRADO'){$sessaoExpirada=$true;break}
                $script:wanState[$w.id].Estado=$r.estado
                $script:wanState[$w.id].Detalhe=$r.detalhe
                $script:wanState[$w.id].Atualizacao=Get-Date
                if($r.estado -eq 'ERRO'){continue}
                if($null -eq $w.estado){
                    $w.estado=$r.estado
                    if($r.estado -eq 'OFFLINE'){
                        $w.inicioQueda=Get-Date
                        $msg="$($w.nome) ($($w.id)) iniciou o monitor OFFLINE. $($r.detalhe)"
                        Registrar $w.id $w.nome 'QUEDA_INICIAL' $msg
                        Notificar 'BE5000 - WAN offline' $msg
                    }
                    continue
                }
                if($r.estado -eq $w.estado){$w.candidato=$null;$w.repeticoes=0;continue}
                if($w.candidato -eq $r.estado){$w.repeticoes++}else{$w.candidato=$r.estado;$w.repeticoes=1}
                if($w.repeticoes -ge $script:Confirmacoes){
                    $w.estado=$r.estado;$w.candidato=$null;$w.repeticoes=0
                    if($r.estado -eq 'OFFLINE'){
                        $w.inicioQueda=Get-Date;$msg="$($w.nome) ($($w.id)) perdeu a conexão WAN. $($r.detalhe)"
                        Registrar $w.id $w.nome 'QUEDA' $msg;Notificar 'BE5000 - Queda de WAN' $msg
                    }else{
                        $duracao='duração desconhecida';if($null -ne $w.inicioQueda){$duracao=('{0:n0} segundos' -f ((Get-Date)-$w.inicioQueda).TotalSeconds)}
                        $w.inicioQueda=$null;$msg="$($w.nome) ($($w.id)) voltou. $duracao. $($r.detalhe)"
                        Registrar $w.id $w.nome 'RESTABELECIDA' $msg;Notificar 'BE5000 - WAN restabelecida' $msg
                    }
                }
            }
            if($sessaoExpirada){
                Registrar '-' '-' 'SESSAO_EXPIRADA' 'Roteador recusou a autenticação; tentando renovar'
                $novoToken=Autenticar-Com-Tentativas $script:senhaAdmin
                if($novoToken){$script:token=$novoToken;Registrar '-' '-' 'SESSAO_RENOVADA' 'Token renovado automaticamente'}
                else{Registrar '-' '-' 'FALHA_AUTENTICACAO' 'Não foi possível renovar a sessão';Notificar 'BE5000 - Autenticação falhou' 'Verifique a senha ou a conexão com o roteador.'}
            }
            if((Get-Date) -ge $script:proximoTesteExterno){
                $m=Medir-Internet
                $estadoMetricas=$script:wanState[$script:wanExterna]
                $estadoMetricas.Ping=$m.Medio;$estadoMetricas.Max=$m.Maximo;$estadoMetricas.Perda=$m.Perda;$estadoMetricas.Jitter=$m.Jitter
                $estadoMetricas.Respostas="Respostas: $($m.Sucessos)/$($m.Total) | Destinos: 1.1.1.1 e 8.8.8.8"
                $hora=Get-Date -Format 'HH:mm:ss'
                $script:ultimoResumoExterno=[pscustomobject]@{
                    Ping=$m.Medio;Max=$m.Maximo;Perda=$m.Perda;Jitter=$m.Jitter
                    Respostas="$($m.Sucessos)/$($m.Total)";Atualizacao=Get-Date
                }
                if($m.Sucessos -eq 0){$script:falhasExternas++}else{$script:falhasExternas=0}
                $novoEstado=if($m.Sucessos -eq 0){'SEM_RESPOSTA'}elseif($m.Perda -gt 0){'DEGRADADO'}else{'NORMAL'}
                $det="respostas=$($m.Sucessos)/$($m.Total); perda=$($m.Perda)%; ping=$($m.Medio); jitter=$($m.Jitter); destinos=1.1.1.1 e 8.8.8.8"
                if($novoEstado -ne $script:estadoExterno){
                    if($novoEstado -eq 'NORMAL'){
                        Registrar-Metrica $script:wanExterna $script:operadoraExterna 'TESTE_RESTABELECIDO' $m.Medio $m.Maximo $m.Perda $m.Jitter 0 "Conexao normalizada. $det"
                        if($script:estadoExterno -ne 'NORMAL'){Notificar 'BE5000 - Internet restabelecida' "$script:operadoraExterna voltou ao normal."}
                        $script:alertaExternoAtivo=$false
                    }else{
                        $evento=if($novoEstado -eq 'SEM_RESPOSTA'){'TESTE_SEM_RESPOSTA'}else{'PERDA_PARCIAL'}
                        Registrar-Metrica $script:wanExterna $script:operadoraExterna $evento $m.Medio $m.Maximo $m.Perda $m.Jitter $script:falhasExternas $det
                        Notificar 'BE5000 - Internet degradada' "$script:operadoraExterna: $det"
                    }
                    $script:estadoExterno=$novoEstado
                }
                if($m.Sucessos -eq 0 -and $script:falhasExternas -ge 3 -and -not $script:alertaExternoAtivo){
                    $script:alertaExternoAtivo=$true
                    $msg="$script:operadoraExterna ($script:wanExterna) sem resposta em 3 testes consecutivos."
                    Registrar-Metrica $script:wanExterna $script:operadoraExterna 'ALERTA_3_FALHAS' '' '' $m.Perda '' $script:falhasExternas $msg
                    Notificar 'BE5000 - Falha externa' $msg
                }
                $script:ultimoTesteExterno="$hora | média=$(if($null -ne $m.Medio){$m.Medio}else{'--'}) ms | perda=$($m.Perda)% | jitter=$(if($null -ne $m.Jitter){$m.Jitter}else{'--'}) ms | respostas=$($m.Sucessos)/$($m.Total)"
                $script:proximoTesteExterno=(Get-Date).AddSeconds(30)
            }
            Ler-UltimoCompartilhado
            Gravar-StatusAtual
            $script:ultimoErroCiclo=''
        } catch {
            $erro=$_.Exception.Message
            $script:ultimoErroCiclo=$erro
            Write-Host "`n[ERRO NO CICLO] $erro" -ForegroundColor Red
            try { Registrar '-' '-' 'ERRO_CICLO' $erro } catch { }
        }
        Desenhar-Painel
        $decorrido=((Get-Date)-$inicioCiclo).TotalSeconds
        $espera=[math]::Max(1,($IntervaloSegundos-$decorrido))
        Start-Sleep -Seconds ([int][math]::Ceiling($espera))
    }
} finally {
    if($null -ne $script:notifyIcon){try{$script:notifyIcon.Visible=$false;$script:notifyIcon.Dispose()}catch{}}
    if($script:ownsMutex){try{$script:instanceMutex.ReleaseMutex()}catch{}}
    if($null -ne $script:instanceMutex){try{$script:instanceMutex.Dispose()}catch{}}
    Write-Host "`nMonitor encerrado. Log de eventos CSV preservado no OneDrive." -ForegroundColor Yellow
}
