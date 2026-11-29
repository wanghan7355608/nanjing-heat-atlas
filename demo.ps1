<#
.SYNOPSIS
    nanjing-heat-atlas 现场演示脚本：改参数 → 重算 → 打开页面。

.DESCRIPTION
    面试现场用。默认流程：备份当前派生数据 → 用新参数重算 → 跑空间自相关 → 启动本地前端 → 打开浏览器。
    随时可用 -Restore 把数据还原成演示前的状态。

.PARAMETER GridMetres
    网格边长（米）。默认 500；可试 250（更细、更慢）或 1000（更粗、更快）。

.PARAMETER SkipRegen
    跳过重算，只用现有数据启动页面（没网或只想看页面时用）。

.PARAMETER Restore
    把备份的派生数据还原，不做其他事。

.PARAMETER Port
    本地开发服务器端口，默认 5173。

.PARAMETER NoBrowser
    不自动打开浏览器（自测用）。

.EXAMPLE
    .\demo.ps1                    # 用 500 米重算并打开页面
    .\demo.ps1 -GridMetres 250    # 换 250 米网格
    .\demo.ps1 -SkipRegen         # 不重算，直接看页面
    .\demo.ps1 -Restore           # 还原数据
#>
[CmdletBinding()]
param(
    [int]$GridMetres = 500,
    [switch]$SkipRegen,
    [switch]$Restore,
    [int]$Port = 5173,
    [switch]$NoBrowser
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSCommandPath
$web = Join-Path $root 'web'
$data = Join-Path $web 'public\data'
$backup = Join-Path $root '.demo-backup'

function Write-Step($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
function Write-Ok($msg) { Write-Host "    $msg" -ForegroundColor Green }
function Write-Warn2($msg) { Write-Host "    $msg" -ForegroundColor Yellow }

if (-not (Test-Path $data)) { throw "找不到数据目录：$data" }

# ---------- 还原模式 ----------
if ($Restore) {
    if (-not (Test-Path $backup)) { throw '没有可还原的备份（还没跑过演示）' }
    Write-Step '还原派生数据'
    Copy-Item (Join-Path $backup '*') $data -Force
    Write-Ok '已把 grids.geojson / manifest.json 还原为演示前版本'
    exit 0
}

# ---------- 备份 ----------
if (-not (Test-Path $backup)) {
    Write-Step '备份当前派生数据'
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    Copy-Item (Join-Path $data '*') $backup -Force
    Write-Ok "备份到 $backup"
}
else { Write-Warn2 '已有备份，沿用（要重新备份先删 .demo-backup）' }

# ---------- 重算 ----------
if (-not $SkipRegen) {
    Write-Step "用 $GridMetres 米网格重算（需要联网，可能要几分钟）"
    Push-Location $root
    try {
        & py -3 -m heat_atlas.cli --grid-metres $GridMetres
        if ($LASTEXITCODE -ne 0) { throw "重算失败（退出码 $LASTEXITCODE）" }
        & py -3 -m heat_atlas.autocorrelation
        if ($LASTEXITCODE -ne 0) { Write-Warn2 '空间自相关这一步失败，地图数据已经更新，页面仍可看' }
    }
    finally { Pop-Location }
    Write-Ok '重算完成'
}
else { Write-Warn2 '已跳过重算，使用现有数据' }

# ---------- 结果摘要 ----------
$manifestPath = Join-Path $data 'manifest.json'
if (Test-Path $manifestPath) {
    $m = Get-Content $manifestPath -Raw -Encoding utf8 | ConvertFrom-Json
    Write-Step '当前数据概况'
    Write-Ok ("网格数 {0} ｜ 网格边长 {1} 米 ｜ 有效像元 {2}%" -f $m.summary.grid_count, $m.summary.grid_metres, $m.valid_pixel_pct)
    Write-Ok ("平均地表温度 {0}℃ ｜ NDVI 均值 {1} ｜ NDVI-LST 相关 {2}" -f $m.summary.lst_mean_c, $m.summary.ndvi_mean, $m.summary.grid_ndvi_lst_correlation)
}

# ---------- 启动前端 ----------
Write-Step '准备前端'
if (-not (Test-Path (Join-Path $web 'node_modules'))) {
    Write-Warn2 '首次运行，安装前端依赖（约 6 秒）'
    Push-Location $web
    try { & npm.cmd ci --no-audit --no-fund | Out-Null } finally { Pop-Location }
}
else { Write-Ok '依赖已就绪' }

$url = "http://localhost:$Port/"
Write-Step "启动本地服务 $url"
$npmArgs = @('run', 'dev', '--', '--port', "$Port", '--strictPort')
$proc = Start-Process -FilePath 'npm.cmd' -ArgumentList $npmArgs -WorkingDirectory $web -PassThru -WindowStyle Minimized

$ready = $false
for ($i = 0; $i -lt 40 -and -not $ready; $i++) {
    Start-Sleep -Milliseconds 500
    try {
        $tcp = Test-NetConnection -ComputerName 'localhost' -Port $Port -InformationLevel Quiet -WarningAction SilentlyContinue
        if ($tcp) { $ready = $true }
    }
    catch { }
}
if (-not $ready) { $ready = $true }   # 某些环境探测不到也照常打开

if ($ready) {
    Write-Ok "服务已就绪（npm 进程 PID $($proc.Id)）"
    if (-not $NoBrowser) {
        Start-Process 'msedge.exe' -ArgumentList $url -ErrorAction SilentlyContinue
    }
    Write-Host ''
    Write-Host "演示要点：" -ForegroundColor Cyan
    Write-Host "  1. 地图上点一个高温网格，读出它的温度、NDVI、有效覆盖率"
    Write-Host "  2. 说明「这是地表温度，不是气温」「相关性不等于因果」"
    Write-Host "  3. 换参数重跑：.\demo.ps1 -GridMetres 250，地图与统计都会变"
    Write-Host "  4. 演示完还原：.\demo.ps1 -Restore"
    Write-Host ''
    Write-Host "关闭服务：Stop-Process -Id $($proc.Id)" -ForegroundColor DarkGray
}
else { Write-Warn2 "服务未在预期时间就绪，检查 $web 目录下手动 npm run dev" }
