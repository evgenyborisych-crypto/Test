<#
.SYNOPSIS
    Читает лог проверки модулей (out\check.log) в читаемом виде.

.DESCRIPTION
    Лог /CheckModules состоит из блоков: строка {Модуль(строка,колонка)}:
    текст ошибки и следом одна или несколько строк исходного кода.

    Скрипт разбирает блоки, показывает сводку по модулям и может отфильтровать
    только нужные. Читает файл сам, через UTF-8, поэтому кириллица не зависит
    от кодовой страницы консоли: именно из-за неё встроенный Show-Log из
    tools\settings.ps1 печатает мусор.

.EXAMPLE
    .\Read-CheckLog.ps1 -Brief
    Сводка: сколько блоков и в каких модулях.

.EXAMPLE
    .\Read-CheckLog.ps1 -Module "МояОбработка"
    Только ошибки, где в пути модуля есть "МояОбработка".

.EXAMPLE
    .\Read-CheckLog.ps1 -LogPath D:\OpenCode\Test\out\load.log -All
    Любой другой лог платформы, начиная со строк "{...}".
#>
[CmdletBinding()]
param(
    [string]$LogPath,

    [string]$Module,

    [switch]$Brief,

    [int]$MaxBlocks = 0
)

$ErrorActionPreference = "Stop"

function Find-RepoRoot {
    param([string]$Start)

    $dir = $Start
    while ($dir) {
        if (Test-Path -LiteralPath (Join-Path $dir "tools\settings.ps1")) {
            return $dir
        }
        $parent = Split-Path $dir -Parent
        if (-not $parent -or $parent -eq $dir) { break }
        $dir = $parent
    }
    return $null
}

if (-not $LogPath) {
    $root = Find-RepoRoot -Start $PSScriptRoot
    if (-not $root) {
        throw "Не найден корень репозитория (tools\settings.ps1). Укажите -LogPath."
    }
    $LogPath = Join-Path $root "out\check.log"
}

if (-not (Test-Path -LiteralPath $LogPath)) {
    throw "Лог не найден: $LogPath. Сначала запустите tools\check.ps1."
}

$text = [System.IO.File]::ReadAllText($LogPath, [System.Text.Encoding]::UTF8)
$lines = $text -split "`r?`n"

$blocks = New-Object System.Collections.ArrayList
$current = $null

foreach ($line in $lines) {

    if ($line -match '^\{(?<loc>[^}]+)\}:\s*(?<msg>.*)$') {
        if ($current) { [void]$blocks.Add($current) }
        $current = [pscustomobject]@{
            Location = $Matches['loc']
            Message  = $Matches['msg']
            Source   = @()
        }
        continue
    }

    if (-not $current) { continue }

    if ($line.Trim().Length -eq 0) {
        [void]$blocks.Add($current)
        $current = $null
        continue
    }

    $current.Source += $line
}
if ($current) { [void]$blocks.Add($current) }

# Путь модуля без координат: "ОбщийМодуль.X.Модуль(96,53)" -> "ОбщийМодуль.X.Модуль"
foreach ($block in $blocks) {
    $block | Add-Member -NotePropertyName ModuleName -NotePropertyValue ($block.Location -replace '\(\d+,\d+\)\s*$', '')
}

$selected = @($blocks)
if ($Module) {
    $selected = @($selected | Where-Object { $_.ModuleName -match $Module })
}

if ($MaxBlocks -gt 0 -and $selected.Count -gt $MaxBlocks) {
    $selected = @($selected | Select-Object -First $MaxBlocks)
}

Write-Host "Лог: $LogPath"
if ($blocks.Count -eq 0) {
    Write-Host "Ошибок нет." -ForegroundColor Green
    exit 0
}

Write-Host "Блоков в логе: $($blocks.Count)"
if ($Module) {
    Write-Host "Подходит под -Module '$Module': $($selected.Count)"
}

$groups = $selected | Group-Object ModuleName | Sort-Object Count -Descending
Write-Host ""
Write-Host "По модулям:"
foreach ($group in $groups) {
    Write-Host ("  {0,4}  {1}" -f $group.Count, $group.Name)
}

if ($Brief) { exit 0 }

Write-Host ""
Write-Host "Блоки:"
foreach ($block in $selected) {
    Write-Host ("  {0}" -f $block.Location) -ForegroundColor Yellow
    Write-Host ("    {0}" -f $block.Message)
    foreach ($sourceLine in $block.Source) {
        Write-Host ("    {0}" -f $sourceLine.Trim())
    }
    Write-Host ""
}
