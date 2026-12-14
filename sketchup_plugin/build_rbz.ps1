# Empacota e publica o MAVIC Executivo (mesmo resultado do build_rbz.py).
# Uso:  .\sketchup_plugin\build_rbz.ps1 -Changelog "O que mudou" [-Obrigatoria]
# Gera api\_privado\MAVIC_Executivo.rbz (só sai pela rota com login) e plugin\version.json.
# Antes, aumente a VERSION em mavic_executivo.rb. Depois: commit + push.
param([string]$Changelog = "", [switch]$Obrigatoria)

$ErrorActionPreference = "Stop"
$Aqui = Split-Path -Parent $MyInvocation.MyCommand.Path
$Raiz = Split-Path -Parent $Aqui
$Rbz = Join-Path $Raiz "api\_privado\MAVIC_Executivo.rbz"
$JsonPath = Join-Path $Raiz "plugin\version.json"

$Nucleo = Get-Content (Join-Path $Aqui "mavic_executivo.rb") -Raw
if ($Nucleo -match "VERSION\s*=\s*'([^']+)'") { $Versao = $matches[1] } else { throw "VERSION não encontrada em mavic_executivo.rb" }
Write-Host "MAVIC Executivo v$Versao" -ForegroundColor Cyan

if (Test-Path $JsonPath) {
    $Atual = (Get-Content $JsonPath -Raw | ConvertFrom-Json).version
    if ($Atual -and ([version]$Versao -le [version]$Atual)) {
        throw "A versão publicada já é v$Atual. Aumente a VERSION em mavic_executivo.rb."
    }
}

foreach ($d in @((Split-Path $Rbz -Parent), (Split-Path $JsonPath -Parent))) {
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d | Out-Null }
}
if (Test-Path $Rbz) { Remove-Item $Rbz -Force }

# Zip com caminhos "/" (o Compress-Archive do PowerShell 5 grava "\" e quebra a instalação)
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$fs = [System.IO.File]::Open($Rbz, [System.IO.FileMode]::Create)
$zip = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
$base = $Aqui.TrimEnd('\') + '\'
$arquivos = @(Get-Item (Join-Path $Aqui "mavic_executivo.rb")) + @(Get-ChildItem (Join-Path $Aqui "mavic_executivo") -Recurse -File)
foreach ($a in $arquivos) {
    $rel = $a.FullName.Substring($base.Length).Replace('\', '/')
    [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $a.FullName, $rel, [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
}
$zip.Dispose(); $fs.Dispose()

$Hash = (Get-FileHash -Path $Rbz -Algorithm SHA256).Hash.ToLower()
if ([string]::IsNullOrWhiteSpace($Changelog)) { $Changelog = "Melhorias e correções." }
$Json = [ordered]@{
    version      = $Versao
    download_url = "https://projetosmavic.vercel.app/api/plugin-download?plugin=executivo"
    sha256       = $Hash
    changelog    = $Changelog
    mandatory    = [bool]$Obrigatoria
    published_at = (Get-Date).ToString("yyyy-MM-dd")
} | ConvertTo-Json
# UTF-8 sem BOM (o BOM quebra a leitura do JSON no Ruby)
[System.IO.File]::WriteAllText($JsonPath, $Json, (New-Object System.Text.UTF8Encoding $false))

Write-Host "Pacote:  $Rbz" -ForegroundColor Green
Write-Host "Versão:  $JsonPath" -ForegroundColor Green
Write-Host "Agora: commit + push." -ForegroundColor Yellow
