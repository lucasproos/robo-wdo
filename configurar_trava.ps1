# =====================================================================
#  Configurador da trava de risco - Robo WDO  (versao 1.5.0)
#  Uso:
#    configurar_trava.ps1               -> pergunta os limites, grava e
#                                          copia o robo para colar no Profit
#    configurar_trava.ps1 -SemColar     -> pergunta e grava (usado pelo instalador)
#    configurar_trava.ps1 -Aplicar ARQ  -> aplica os limites salvos no ARQ .ntsl
#                                          sem perguntar (instalador/atualizador)
#
#  Escala por ativo (stop, alvo, folga do stop, tolerancia do Fibo e valor
#  do ponto) e aplicada automaticamente. Para usar outro stop/alvo, edite
#  config_trava.txt:  StopPontos=...  e  AlvoPontos=...  (vazio = padrao).
# =====================================================================
param([string]$Aplicar = "", [switch]$SemColar)

$Pasta   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Config  = Join-Path $Pasta "config_trava.txt"
$Robo    = Join-Path $Pasta "RoboExecucaoWDO.ntsl"
$Analise = Join-Path $Pasta "RoboAnaliseWDO.ntsl"

$Padrao = [ordered]@{
    Ativo             = "WDO"
    Contratos         = "1"
    PerdaMaximaDia    = "300"
    MaxPerdasSeguidas = "2"
    MetaGanhoDia      = "0"
    MaxOperacoesDia   = "3"
    StopPontos        = ""      # vazio = padrao do ativo
    AlvoPontos        = ""      # vazio = padrao do ativo
}

# Escala de cada ativo (valores iniciais; valide no backtest).
# FolgaStop 0 = limite automatico da plataforma (30 ticks: 15 pts WDO, 150 pts WIN).
$Escala = @{
    WDO = @{ ValorPonto = "10.0"; StopPontos = "5.0";   AlvoPontos = "10.0";  FolgaStop = "0"; ToleranciaFibo = "1.5"; Tick = 0.5 }
    WIN = @{ ValorPonto = "0.20"; StopPontos = "150.0"; AlvoPontos = "300.0"; FolgaStop = "0"; ToleranciaFibo = "30";  Tick = 5.0 }
}

function Ler-Config {
    $c = [ordered]@{}
    foreach ($k in $Padrao.Keys) { $c[$k] = $Padrao[$k] }
    if (Test-Path $Config) {
        foreach ($l in Get-Content $Config) {
            if ($l -match "^\s*([A-Za-z]+)\s*=\s*(.*?)\s*$" -and $c.Contains($matches[1])) { $c[$matches[1]] = $matches[2] }
        }
    }
    $c.Ativo = ([string]$c.Ativo).Trim().ToUpper()
    if ($c.Ativo -ne "WIN") { $c.Ativo = "WDO" }
    return $c
}
function Salvar-Config($c) {
    $linhas = @("# Limites da trava de risco escolhidos pelo operador",
                "# StopPontos / AlvoPontos vazios = padrao do ativo (WDO 5/10; WIN 150/300)")
    foreach ($k in $c.Keys) { $linhas += "$k=$($c[$k])" }
    Set-Content -Path $Config -Value $linhas -Encoding ASCII
}
function Para-Numero($s) {
    $n = 0.0
    $t = ([string]$s).Trim().Replace(",", ".")
    if ([double]::TryParse($t, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$n)) { return $n }
    return $null
}
function Formatar-Pontos($s) {
    $n = Para-Numero $s
    if ($null -eq $n) { return $null }
    $t = $n.ToString([Globalization.CultureInfo]::InvariantCulture)
    if ($t -notmatch "\.") { $t += ".0" }
    return $t
}
# Stop/alvo efetivos: o valor do config_trava.txt, se valido e multiplo do tick; senao o padrao do ativo
function Pontos-Efetivos($c, $chave) {
    $e = $Escala[$c.Ativo]
    $v = [string]$c[$chave]
    if ($v) {
        $n = Para-Numero $v
        if ($null -ne $n -and $n -gt 0 -and ([math]::Abs($n / $e.Tick - [math]::Round($n / $e.Tick)) -lt 1e-9)) { return (Formatar-Pontos $v) }
        Write-Host "  [!] $chave=$v invalido para $($c.Ativo) (precisa ser maior que 0 e multiplo de $($e.Tick)). Usando $($e[$chave])." -ForegroundColor Yellow
    }
    return $e[$chave]
}
function Valores-Novos($c) {
    $e = $Escala[$c.Ativo]
    return @{
        ValorPonto = $e.ValorPonto; Contratos = $c.Contratos; PerdaMaximaDia = $c.PerdaMaximaDia
        MaxPerdasSeguidas = $c.MaxPerdasSeguidas; MetaGanhoDia = $c.MetaGanhoDia; MaxOperacoesDia = $c.MaxOperacoesDia
        StopPontos = (Pontos-Efetivos $c "StopPontos"); AlvoPontos = (Pontos-Efetivos $c "AlvoPontos")
        FolgaStop = $e.FolgaStop; ToleranciaFibo = $e.ToleranciaFibo
    }
}
# Aplica os valores no .ntsl. No robo de execucao troca todos os inputs da
# trava e da escala; no indicador (sem PerdaMaximaDia) so a ToleranciaFibo.
# Devolve $true se o arquivo mudou.
function Aplicar-Em($arquivo, $c) {
    if (-not (Test-Path $arquivo)) { return $false }
    $novos = Valores-Novos $c
    $orig = [IO.File]::ReadAllText($arquivo, [Text.Encoding]::UTF8)
    $ehExecucao = [regex]::IsMatch($orig, "(?m)^\s*PerdaMaximaDia\(")
    $chaves = if ($ehExecucao) { @($novos.Keys) } else { @("ToleranciaFibo") }
    $txt = $orig
    foreach ($k in $chaves) {
        $re = "(?m)^(\s*$k\()[^)]*(\);)"
        if (-not [regex]::IsMatch($txt, $re)) {
            Write-Host "  [!] Input $k nao encontrado em $(Split-Path -Leaf $arquivo); nao foi alterado." -ForegroundColor Yellow
            continue
        }
        $txt = [regex]::Replace($txt, $re, "`${1}$($novos[$k])`${2}")
    }
    if ($txt -ne $orig) {
        [IO.File]::WriteAllText($arquivo, $txt, (New-Object Text.UTF8Encoding($false)))
        return $true
    }
    return $false
}
function Perguntar-Numero($rotulo, $atual, $min, $max) {
    while ($true) {
        $r = Read-Host "  $rotulo [atual: $atual]"
        if (-not $r) { return $atual }
        $r = $r.Trim().Replace("R$", "").Replace(".", "").Replace(",", ".").Trim()
        $n = 0.0
        if ([double]::TryParse($r, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$n) -and $n -ge $min -and $n -le $max -and $n -eq [math]::Floor($n)) {
            return [string][int]$n
        }
        Write-Host "     Valor invalido. Digite um numero inteiro entre $min e $max." -ForegroundColor Yellow
    }
}

# ---------- modo silencioso (instalador / atualizador) ----------
if ($Aplicar) {
    if ((Test-Path $Config) -and (Test-Path $Aplicar)) { [void](Aplicar-Em $Aplicar (Ler-Config)) }
    exit
}

# ---------- modo interativo ----------
$c = Ler-Config
$ativoAntes = $c.Ativo
Write-Host ""
Write-Host ("=" * 64) -ForegroundColor DarkCyan
Write-Host "  TRAVA DE RISCO - escolha os seus limites" -ForegroundColor Cyan
Write-Host ("=" * 64) -ForegroundColor DarkCyan
Write-Host "  O robo para de abrir posicoes ate o dia seguinte quando bater"
Write-Host "  qualquer um destes limites. ENTER mantem o valor atual; 0 desliga."
Write-Host "  A protecao PRINCIPAL deve ficar na plataforma (aba Risco da"
Write-Host "  Automacao e Gestao de Risco da conta); esta trava e um reforco."
Write-Host ""

while ($true) {
    $r = Read-Host "  Ativo: WDO (mini dolar) ou WIN (mini indice) [atual: $($c.Ativo)]"
    if (-not $r) { break }
    $r = $r.Trim().ToUpper()
    if ($r -in @("WDO", "WIN")) { $c.Ativo = $r; break }
    Write-Host "     Digite WDO ou WIN." -ForegroundColor Yellow
}
if ($c.Ativo -ne $ativoAntes) {
    # trocou de ativo: stop/alvo personalizados do outro ativo nao valem mais
    $c.StopPontos = ""; $c.AlvoPontos = ""
}
$c.Contratos         = Perguntar-Numero "Contratos por operacao" $c.Contratos 1 100
$c.PerdaMaximaDia    = Perguntar-Numero "Perda maxima do dia em R$ (0 = sem limite)" $c.PerdaMaximaDia 0 1000000
$c.MaxPerdasSeguidas = Perguntar-Numero "Perdas seguidas que bloqueiam o dia (0 = sem limite)" $c.MaxPerdasSeguidas 0 50
$c.MetaGanhoDia      = Perguntar-Numero "Meta de ganho do dia em R$ (0 = sem meta)" $c.MetaGanhoDia 0 1000000
$c.MaxOperacoesDia   = Perguntar-Numero "Maximo de operacoes por dia" $c.MaxOperacoesDia 1 100

if ($c.PerdaMaximaDia -eq "0" -and $c.MaxPerdasSeguidas -eq "0") {
    Write-Host ""
    Write-Host "  ATENCAO: perda maxima e perdas seguidas estao desligadas." -ForegroundColor Red
    Write-Host "  O robo nao vai parar por prejuizo no dia." -ForegroundColor Red
    $r = Read-Host "  Confirmar assim mesmo? (S/N)"
    if ($r -notmatch "^[sS]") { Write-Host "  Nada foi alterado."; Read-Host "  ENTER para fechar" | Out-Null; exit }
}

$v = Valores-Novos $c
Write-Host ""
Write-Host "  Resumo:" -ForegroundColor Cyan
Write-Host "    Ativo .................. $($c.Ativo)  ($($c.Contratos) contrato(s), R$ $($v.ValorPonto) por ponto)"
Write-Host "    Stop / alvo ............ $($v.StopPontos) / $($v.AlvoPontos) pontos  (mude em config_trava.txt)"
Write-Host "    Tolerancia do Fibo ..... $($v.ToleranciaFibo) pontos"
Write-Host "    Perda maxima do dia .... $(if ($c.PerdaMaximaDia -eq '0') {'desligada'} else {'R$ ' + $c.PerdaMaximaDia})"
Write-Host "    Perdas seguidas ........ $(if ($c.MaxPerdasSeguidas -eq '0') {'desligado'} else {$c.MaxPerdasSeguidas})"
Write-Host "    Meta de ganho .......... $(if ($c.MetaGanhoDia -eq '0') {'desligada'} else {'R$ ' + $c.MetaGanhoDia})"
Write-Host "    Operacoes por dia ...... $($c.MaxOperacoesDia)"

# Perda maxima que nunca dispara: todas as operacoes do dia no stop somam menos que o limite
$inv = [Globalization.CultureInfo]::InvariantCulture
$piorDia = [double]$c.MaxOperacoesDia * [double]::Parse($v.StopPontos, $inv) * [double]::Parse($v.ValorPonto, $inv) * [double]$c.Contratos
if ($c.PerdaMaximaDia -ne "0" -and [double]$c.PerdaMaximaDia -ge $piorDia) {
    Write-Host ""
    Write-Host "  AVISO: com $($c.MaxOperacoesDia) operacoes no stop o dia perde cerca de R$ $($piorDia.ToString('0.##', $inv))" -ForegroundColor Yellow
    Write-Host "  (sem custos e slippage), menos que a perda maxima de R$ $($c.PerdaMaximaDia)." -ForegroundColor Yellow
    Write-Host "  Esse limite so dispara com slippage. Considere um valor menor." -ForegroundColor Yellow
}

$r = Read-Host "  Salvar? (S/N)"
if ($r -notmatch "^[sS]") { Write-Host "  Nada foi alterado."; Read-Host "  ENTER para fechar" | Out-Null; exit }

Salvar-Config $c
[void](Aplicar-Em $Robo $c)
$analiseMudou = Aplicar-Em $Analise $c
Write-Host "  [OK] Limites salvos e aplicados ao RoboExecucaoWDO." -ForegroundColor Green
if ($analiseMudou) { Write-Host "  [OK] Tolerancia do Fibo ajustada no RoboAnaliseWDO." -ForegroundColor Green }

if (-not $SemColar) {
    if ($analiseMudou) {
        Set-Clipboard -Value ([IO.File]::ReadAllText($Analise, [Text.Encoding]::UTF8))
        Write-Host ""
        Write-Host "  >> Codigo do RoboAnaliseWDO (indicador) COPIADO." -ForegroundColor Green
        Write-Host "     Profit > Ferramentas > Editor de Estrategias > abra 'RoboAnaliseWDO'"
        Write-Host "     Ctrl+A, Ctrl+V, Compilar e Salvar."
        Read-Host "  Quando terminar, pressione ENTER" | Out-Null
    }
    Set-Clipboard -Value ([IO.File]::ReadAllText($Robo, [Text.Encoding]::UTF8))
    Write-Host ""
    Write-Host "  >> Codigo do RoboExecucaoWDO com os seus limites COPIADO." -ForegroundColor Green
    Write-Host "     Profit > Ferramentas > Editor de Estrategias > abra 'RoboExecucaoWDO'"
    Write-Host "     Ctrl+A, Ctrl+V, Compilar e Salvar."
    Write-Host "     Troque o robo na Automacao so FORA DO PREGAO. Nao reinicie a"
    Write-Host "     automacao no mesmo dia depois de perdas: a contagem da trava do"
    Write-Host "     codigo recomeca do zero (a da plataforma nao)." -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  Obs.: se a estrategia ja estiver no grafico, confira nas propriedades dela"
    Write-Host "  se os valores mudaram; o Profit pode manter os valores antigos ali." -ForegroundColor Yellow
    Read-Host "  ENTER para fechar" | Out-Null
}
