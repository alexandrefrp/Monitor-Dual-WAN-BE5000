# Monitor WAN Xiaomi BE5000 V6 - logs compartilhados pelo OneDrive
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

Write-Host 'MONITOR DUAL WAN V6.1 - Xiaomi BE5000 + OneDrive' -ForegroundColor Cyan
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
            Write-Warning 'Sessao expirada. Tentando renovar o token automaticamente.'
            Registrar '-' '-' 'SESSAO_EXPIRADA' 'Roteador recusou a autenticacao; tentando renovar'
            $novoToken = Autenticar-Com-Tentativas $senhaAdmin
            if ($novoToken) {
                $token = $novoToken
                foreach ($w in $wans) { $w.candidato=$null; $w.repeticoes=0 }
                Registrar '-' '-' 'SESSAO_RENOVADA' 'Token renovado automaticamente; monitoramento retomado'
                Write-Host 'Token renovado automaticamente.' -ForegroundColor Green
            } else {
                Registrar '-' '-' 'FALHA_AUTENTICACAO' 'Nao foi possivel renovar a sessao; sem inferir queda de WAN'
                Notificar 'BE5000 - Autenticacao falhou' 'Nao foi possivel renovar a sessao. Verifique a senha ou a conexao com o roteador.'
                Write-Host 'Nova tentativa automatica em 30 segundos. Ctrl+C para encerrar.' -ForegroundColor Yellow
                Start-Sleep -Seconds 30
            }
        }
        if ((Get-Date) -ge $proximoTesteExterno) {
            $inicioTesteExterno = Get-Date
            $m = Medir-Internet
            $horaTeste = Get-Date -Format 'HH:mm:ss'
            if ($m.Sucessos -eq 0) {
                $falhasExternas++
                $det = "Nenhuma resposta ICMP; perda=$($m.Perda)% em $($m.Total) amostras"
                Write-Host "$horaTeste | TESTE EXTERNO $operadoraExterna | SEM RESPOSTA | $det | falhas consecutivas=$falhasExternas" -ForegroundColor Red
                Registrar-Metrica $wanExterna $operadoraExterna 'TESTE_EXTERNO_FALHA' '' '' $m.Perda '' $falhasExternas $det
                if ($falhasExternas -ge 3 -and -not $alertaExternoAtivo) {
                    $alertaExternoAtivo=$true
                    $msg="$operadoraExterna ($wanExterna) sem resposta em 3 testes consecutivos. Verifique a conexao."
                    Registrar-Metrica $wanExterna $operadoraExterna 'ALERTA_3_FALHAS' '' '' $m.Perda '' $falhasExternas $msg
                    Notificar 'BE5000 - Falha externa' $msg
                }
            } else {
                $falhasAntes=$falhasExternas
                $falhasExternas=0
                $det="respostas=$($m.Sucessos)/$($m.Total); destino=1.1.1.1 e 8.8.8.8"
                Write-Host ("{0} | TESTE EXTERNO {1} | medio={2}ms | max={3}ms | perda={4}% | jitter={5}ms" -f $horaTeste,$operadoraExterna,$m.Medio,$m.Maximo,$m.Perda,$m.Jitter) -ForegroundColor Green
                Registrar-Metrica $wanExterna $operadoraExterna 'METRICAS' $m.Medio $m.Maximo $m.Perda $m.Jitter 0 $det
                if ($alertaExternoAtivo) {
                    $alertaExternoAtivo=$false
                    $msg="$operadoraExterna ($wanExterna) voltou a responder aos testes externos."
                    Registrar-Metrica $wanExterna $operadoraExterna 'TESTE_RESTABELECIDO' $m.Medio $m.Maximo $m.Perda $m.Jitter 0 $msg
                    Notificar 'BE5000 - Internet restabelecida' $msg
                }
            }
            Mostrar-HistoricoCompartilhado
            $proximoTesteExterno = $inicioTesteExterno.AddSeconds(30)
        }
        Start-Sleep -Seconds $IntervaloSegundos
    }
} finally {
    if ($null -ne $script:notifyIcon) {
        $script:notifyIcon.Visible = $false
        $script:notifyIcon.Dispose()
    }
}
