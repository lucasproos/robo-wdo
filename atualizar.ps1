# =====================================================================
#  Atualizador + inicializador - Robo WDO  (versao 1.5.0)
#  1. Confere no GitHub (repositorio FIXO, abaixo) se ha versao nova
#  2. Baixa tudo para uma pasta temporaria e confere o SHA256 de cada
#     arquivo contra o manifesto.txt publicado junto com a versao
#  3. So copia para Documentos\RoboWDO depois da sua confirmacao, e so
#     grava a versao nova se TODOS os arquivos chegaram certos
#  4. Copia o codigo do robo alterado para a area de transferencia
#  5. Abre o Profit
#
#  Seguranca: um configurar_trava.ps1 baixado NUNCA roda na mesma rodada.
#  Os limites da trava sao aplicados com o configurador ja instalado; se
#  ele mudou, o novo so roda na proxima abertura do atalho.
#
#  Limite: o manifesto vem do mesmo repositorio. Ele protege contra
#  download incompleto, corrompido ou trocado no caminho, mas NAO contra
#  alguem que controle a sua conta do GitHub. Proteja a conta (2FA).
# =====================================================================

# ---- Repositorio fixo: preencha UMA vez antes de distribuir (usuario/repositorio) ----
$RepoFixo   = "lucasproos/robo-wdo"
$BranchFixo = "main"

# Arquivos que o atualizador aceita baixar (qualquer outro nome no manifesto e ignorado)
$Permitidos   = @("RoboAnaliseWDO.ntsl", "RoboExecucaoWDO.ntsl", "analisador_wdo.py",
                  "configurar_trava.ps1", "Configurar Trava.bat", "atualizar.ps1", "Atualizar.bat",
                  "desinstalar.ps1", "Desinstalar.bat", "LEIA-ME_RoboWDO.pdf")
# Arquivos que precisam estar no manifesto e chegar certos para a versao valer
$Obrigatorios = @("RoboAnaliseWDO.ntsl", "RoboExecucaoWDO.ntsl", "analisador_wdo.py",
                  "configurar_trava.ps1", "atualizar.ps1")
$Robos = @(
    @{ Arq = "RoboAnaliseWDO.ntsl";  Tipo = "Indicador";  Nome = "RoboAnaliseWDO" },
    @{ Arq = "RoboExecucaoWDO.ntsl"; Tipo = "Estrategia"; Nome = "RoboExecucaoWDO" }
)

$Pasta    = Split-Path -Parent $MyInvocation.MyCommand.Path
$Config   = Join-Path $Pasta "config_atualizacao.txt"
$Pendente = Join-Path $Pasta "trava_pendente.txt"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

function Ok($t)    { Write-Host "  [OK] $t" -ForegroundColor Green }
function Aviso($t) { Write-Host "  [!]  $t" -ForegroundColor Yellow }
function Pausa($t = "Pressione ENTER para continuar...") { Read-Host "  $t" | Out-Null }

function Ler-Config {
    $cfg = @{ ABRIR_PROFIT = "1"; PROFIT = "" }
    if (Test-Path $Config) {
        foreach ($l in Get-Content $Config) {
            if ($l -match "^\s*([A-Z_]+)\s*=\s*(.*?)\s*$") { $cfg[$matches[1]] = $matches[2] }
        }
    }
    return $cfg
}
function Salvar-Config($cfg) {
    $linhas = @(
        "# O repositorio de atualizacao e fixo no atualizar.ps1 (nao e lido daqui)",
        "# 1 = abrir o Profit depois de conferir atualizacao, 0 = nao abrir",
        "ABRIR_PROFIT=$($cfg.ABRIR_PROFIT)",
        "# Caminho do atalho ou .exe do Profit (preenchido automaticamente)",
        "PROFIT=$($cfg.PROFIT)"
    )
    Set-Content -Path $Config -Value $linhas -Encoding ASCII
}
function Versao($txt) {
    $v = ([string]$txt -split "`n")[0].Trim().TrimStart([char]0xFEFF).Trim().TrimStart('v', 'V')
    if ($v -match '^\d+$') { $v += ".0" }
    try { return [version]$v } catch {
        Aviso "Numero de versao invalido: '$v' (use o formato 1.5.0)"
        return [version]"0.0.0"
    }
}
function Hash($arq) {
    if (-not (Test-Path -LiteralPath $arq)) { return "" }
    return (Get-FileHash -LiteralPath $arq -Algorithm SHA256).Hash
}
# manifesto.txt: uma linha por arquivo, "<sha256>  <nome>" (formato do sha256sum)
function Ler-Manifesto($arq) {
    $m = @{}
    foreach ($l in Get-Content -LiteralPath $arq) {
        $l = $l.TrimStart([char]0xFEFF)
        if ($l -match '^\s*([0-9a-fA-F]{64})\s+\*?(.+?)\s*$') { $m[$matches[2]] = $matches[1].ToUpper() }
    }
    return $m
}
function Achar-Profit($cfg) {
    if ($cfg.PROFIT -and (Test-Path $cfg.PROFIT)) { return $cfg.PROFIT }
    $locais = @(
        "$env:APPDATA\Microsoft\Windows\Start Menu\Programs",
        "$env:ProgramData\Microsoft\Windows\Start Menu\Programs",
        [Environment]::GetFolderPath("Desktop"),
        "$env:PUBLIC\Desktop"
    )
    foreach ($l in $locais) {
        if (-not $l -or -not (Test-Path $l)) { continue }
        $a = Get-ChildItem $l -Recurse -Filter *.lnk -ErrorAction SilentlyContinue |
             Where-Object { $_.BaseName -match "Profit|BTG" } | Select-Object -First 1
        if ($a) { return $a.FullName }
    }
    return $null
}
function Colar-Robos($lista, $cfg) {
    $alterados = $Robos | Where-Object { $lista -contains $_.Arq }
    if (-not $alterados) { return $false }
    Write-Host ""
    Write-Host "  Os robos abaixo mudaram e precisam ser colados de novo no Profit:" -ForegroundColor Yellow
    if ($cfg.ABRIR_PROFIT -eq "1") {
        $p = Achar-Profit $cfg
        if ($p) { Start-Process $p; Write-Host "  Abrindo o Profit... faca login e continue aqui." }
    }
    foreach ($r in $alterados) {
        Set-Clipboard -Value (Get-Content -Raw -Encoding UTF8 (Join-Path $Pasta $r.Arq))
        Write-Host ""
        Write-Host "  >> Codigo de '$($r.Nome)' COPIADO." -ForegroundColor Green
        Write-Host "     Profit > Ferramentas > Editor de Estrategias"
        Write-Host "     Abra '$($r.Nome)' ($($r.Tipo)), selecione tudo (Ctrl+A),"
        Write-Host "     cole (Ctrl+V), clique em Compilar e salve."
        Pausa "Quando terminar, pressione ENTER..."
    }
    Ok "Troque o robo na Automacao so FORA DO PREGAO."
    Aviso "Nao reinicie a automacao no mesmo dia depois de perdas: a contagem da trava do codigo recomeca do zero."
    return $true
}

Clear-Host
Write-Host ""
Write-Host "  ROBO WDO - verificando atualizacoes..." -ForegroundColor Cyan
Write-Host ""
$cfg = Ler-Config

# ---------- 0. Termina uma atualizacao anterior que trouxe configurador novo ----------
if (Test-Path $Pendente) {
    Write-Host "  Aplicando os limites da trava com o configurador novo (atualizacao anterior)..."
    $colar = @(Get-Content $Pendente | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith("#") })
    $cfgTrava = Join-Path $Pasta "configurar_trava.ps1"
    foreach ($r in $Robos) {
        $arq = Join-Path $Pasta $r.Arq
        if (-not (Test-Path $arq)) { continue }
        $antes = Hash $arq
        if (Test-Path $cfgTrava) { & $cfgTrava -Aplicar $arq }
        if ((Hash $arq) -ne $antes -and $colar -notcontains $r.Arq) { $colar += $r.Arq }
    }
    Remove-Item $Pendente -Force -ErrorAction SilentlyContinue
    if (Colar-Robos $colar $cfg) {
        Ok "Atualizacao concluida."
        Pausa "Pressione ENTER para fechar..."
        exit
    }
    Ok "Limites reaplicados (os robos nao mudaram)."
}

# ---------- 1. Verifica a versao no repositorio fixo ----------
if (-not $RepoFixo) {
    Aviso "Atualizacao automatica desligada: o repositorio nao foi definido no atualizar.ps1"
    Aviso "(linha `$RepoFixo). Peca a versao nova a quem distribui o robo."
} else {
    $base = "https://raw.githubusercontent.com/$RepoFixo/$BranchFixo"
    $nocache = "?t=" + [DateTimeOffset]::Now.ToUnixTimeSeconds()
    $tmp = Join-Path $env:TEMP "RoboWDO_upd"
    try {
        $remotoTxt = [string](Invoke-WebRequest "$base/versao.txt$nocache" -UseBasicParsing -TimeoutSec 15).Content
        $localArq  = Join-Path $Pasta "versao.txt"
        $localTxt  = if (Test-Path $localArq) { Get-Content -Raw $localArq } else { "0.0.0" }
        $vRemota = Versao $remotoTxt; $vLocal = Versao $localTxt
        Write-Host "  Versao instalada: $vLocal   |   Versao no GitHub: $vRemota"

        if ($vRemota -gt $vLocal) {
            Write-Host ""
            Write-Host "  Nova versao disponivel!" -ForegroundColor Green
            $notas = ($remotoTxt -split "`n" | Select-Object -Skip 1) -join "`n"
            if ($notas.Trim()) { Write-Host "  Novidades:"; Write-Host $notas -ForegroundColor Gray }

            # ---------- 2. Baixa tudo para a pasta temporaria e confere os hashes ----------
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
            New-Item -ItemType Directory -Force -Path $tmp | Out-Null
            $falhas = @()
            $manArq = Join-Path $tmp "manifesto.txt"
            $manifesto = @{}
            try {
                Invoke-WebRequest "$base/manifesto.txt$nocache" -UseBasicParsing -OutFile $manArq -TimeoutSec 30
                $manifesto = Ler-Manifesto $manArq
            } catch { $falhas += "manifesto.txt (nao baixou)" }

            $baixar = @($Permitidos | Where-Object { $manifesto.ContainsKey($_) })
            foreach ($o in $Obrigatorios) {
                if (-not $manifesto.ContainsKey($o) -and $falhas -notcontains "manifesto.txt (nao baixou)") { $falhas += "$o (fora do manifesto)" }
            }
            foreach ($n in $manifesto.Keys) {
                if ($Permitidos -notcontains $n) { Aviso "Ignorado (nao permitido): $n" }
            }
            if ($falhas.Count -eq 0) {
                foreach ($a in $baixar) {
                    $dst = Join-Path $tmp $a
                    try {
                        Invoke-WebRequest "$base/$([uri]::EscapeDataString($a))$nocache" -UseBasicParsing -OutFile $dst -TimeoutSec 60
                    } catch { Aviso "Nao baixei $a"; $falhas += "$a (download)"; continue }
                    if ((Hash $dst) -ne $manifesto[$a]) { Aviso "SHA256 nao confere: $a"; $falhas += "$a (SHA256)" }
                }
            }

            if ($falhas.Count -gt 0) {
                Aviso "Atualizacao cancelada, NADA foi alterado. Problemas: $($falhas -join ', ')"
                Aviso "Vou tentar de novo na proxima abertura."
            } else {
                Ok "Todos os arquivos conferem com o manifesto (SHA256)."
                # ---------- 3. Trava: aplica com o configurador JA INSTALADO ----------
                $cfgTravaLocal = Join-Path $Pasta "configurar_trava.ps1"
                foreach ($r in $Robos) {
                    $t = Join-Path $tmp $r.Arq
                    if ((Test-Path $t) -and (Test-Path $cfgTravaLocal)) { & $cfgTravaLocal -Aplicar $t }
                }
                $mudaram = @($baixar | Where-Object { (Hash (Join-Path $tmp $_)) -ne (Hash (Join-Path $Pasta $_)) })

                $aplicar = $true
                if ($mudaram.Count -gt 0) {
                    Write-Host ""
                    Write-Host "  Arquivos que vao mudar: $($mudaram -join ', ')"
                    $r = Read-Host "  Aplicar a atualizacao agora? (S/N)"
                    if ($r -notmatch "^[sS]") { $aplicar = $false; Aviso "Atualizacao adiada. Nada foi alterado." }
                }
                if ($aplicar) {
                    $copiados = @()
                    foreach ($a in $mudaram) {
                        try {
                            Copy-Item -LiteralPath (Join-Path $tmp $a) -Destination $Pasta -Force -ErrorAction Stop
                            $copiados += $a; Ok "Atualizado: $a"
                        } catch { Aviso "Nao consegui copiar $a : $($_.Exception.Message)"; $falhas += $a }
                    }
                    if ($falhas.Count -gt 0) {
                        Aviso "Algumas copias falharam ($($falhas -join ', ')). A versao NAO foi marcada; tente de novo."
                    } else {
                        Set-Content -Path (Join-Path $Pasta "versao.txt") -Value $remotoTxt -Encoding UTF8 -NoNewline
                        $robosMudaram = @($copiados | Where-Object { $_ -like "*.ntsl" })
                        if ($copiados -contains "configurar_trava.ps1") {
                            # o configurador novo so roda na proxima abertura
                            Set-Content -Path $Pendente -Value (@("# robos a colar depois de reaplicar a trava") + $robosMudaram) -Encoding ASCII
                            Write-Host ""
                            Aviso "O configurador da trava mudou. Por seguranca, ele so roda na proxima abertura."
                            Aviso "Feche esta janela e abra o atalho 'Iniciar Robo WDO' de novo para terminar"
                            Aviso "(os limites serao reaplicados e os robos copiados para colar no Profit)."
                            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
                            Pausa "Pressione ENTER para fechar..."
                            exit
                        }
                        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
                        if (Colar-Robos $robosMudaram $cfg) {
                            Ok "Atualizacao concluida."
                            Pausa "Pressione ENTER para fechar..."
                            exit
                        }
                        Ok "Atualizacao concluida (os robos do Profit nao mudaram)."
                    }
                }
            }
            Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        } else {
            Ok "Voce ja esta na versao mais recente."
        }
    } catch {
        Aviso "Nao consegui verificar atualizacoes: $($_.Exception.Message)"
        Aviso "Confira a internet. Nada foi alterado."
        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($cfg.ABRIR_PROFIT -eq "1") {
    $p = Achar-Profit $cfg
    if ($p) {
        if ($cfg.PROFIT -ne $p) { $cfg.PROFIT = $p; Salvar-Config $cfg }
        Write-Host "  Abrindo o Profit..."
        Start-Process $p
        Start-Sleep -Seconds 2
    } else {
        Aviso "Nao encontrei o atalho do Profit. Coloque o caminho em PROFIT= no config_atualizacao.txt"
        Pausa
    }
}
