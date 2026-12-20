$Destino = Join-Path ([Environment]::GetFolderPath("MyDocuments")) "RoboWDO"
$desk = [Environment]::GetFolderPath("Desktop")
Write-Host ""
Write-Host "  Isto remove a pasta $Destino e os atalhos da Area de Trabalho."
Write-Host "  Os robos salvos DENTRO do Profit nao sao apagados (remova pelo Editor de Estrategias)."
$r = Read-Host "  Confirmar? (S/N)"
if ($r -notmatch "^[sS]") { exit }
Remove-Item (Join-Path $desk "Robo WDO.lnk"), (Join-Path $desk "Analisar CSV WDO.lnk"), (Join-Path $desk "Iniciar Robo WDO.lnk"), (Join-Path $desk "Configurar Trava WDO.lnk") -ErrorAction SilentlyContinue
Set-Location $env:TEMP
Remove-Item $Destino -Recurse -Force -ErrorAction SilentlyContinue
if (Test-Path $Destino) {
    Write-Host "  [!] Nao consegui apagar tudo em $Destino." -ForegroundColor Yellow
    Write-Host "      Feche as janelas do Explorer/terminal abertas nessa pasta e apague-a manualmente." -ForegroundColor Yellow
} else {
    Write-Host "  Removido." -ForegroundColor Green
}
Read-Host "  ENTER para fechar" | Out-Null
