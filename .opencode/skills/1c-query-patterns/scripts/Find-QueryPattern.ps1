<#
.SYNOPSIS
    Ищет конструкцию в запросах конфигурации: сколько раз встречается и в каких файлах.

.DESCRIPTION
    Правило работы с этой конфигурацией: прежде чем использовать незнакомую
    конструкцию в запросе, найди её в исходниках. Скрипт считает вхождения
    в .bsl-модулях и показывает примеры с номерами строк.

    -Near дополнительно требует, чтобы вторая строка была в том же окне
    (+/- WindowLines строк). Так проверяют сочетания, например
    "ПОМЕСТИТЬ" вместе с "ИНДЕКСИРОВАТЬ ПО".

.EXAMPLE
    .\Find-QueryPattern.ps1 -Pattern "ИНДЕКСИРОВАТЬ ПО" -Near "ПОМЕСТИТЬ" -Brief

.EXAMPLE
    .\Find-QueryPattern.ps1 -Pattern "СрезПоследних" -Near "ВЫБРАТЬ" -MaxFiles 3
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Pattern,

    [string]$Near,

    [string]$Root,

    [int]$MaxFiles = 5,

    [int]$WindowLines = 40,

    [switch]$Brief
)

$ErrorActionPreference = "Stop"

function Find-RepoRoot {
    param([string]$Start)

    $dir = $Start
    while ($dir) {
        if (Test-Path -LiteralPath (Join-Path $dir "tools\settings.ps1")) { return $dir }
        $parent = Split-Path $dir -Parent
        if (-not $parent -or $parent -eq $dir) { break }
        $dir = $parent
    }
    return $null
}

if (-not $Root) {
    $repo = Find-RepoRoot -Start $PSScriptRoot
    if (-not $repo) { throw "Не найден корень репозитория. Укажите -Root." }
    $Root = Join-Path $repo "src"
}

if (-not (Test-Path -LiteralPath $Root)) {
    throw "Папка с исходниками не найдена: $Root"
}

$patternRegex = [regex]::new([regex]::Escape($Pattern), [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
$nearRegex = $null
if ($Near) {
    $nearRegex = [regex]::new([regex]::Escape($Near), [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
}

$files = @(Get-ChildItem -LiteralPath $Root -Recurse -File -Filter *.bsl)

$totalHits = 0
$filesWithHits = 0
$samples = New-Object System.Collections.ArrayList

foreach ($file in $files) {

    $text = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
    if ($text.IndexOf($Pattern, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }

    $fileHits = 0

    foreach ($match in $patternRegex.Matches($text)) {

        $matchIndex = $match.Index

        if ($nearRegex) {
            $from = [Math]::Max(0, $matchIndex - $WindowLines * 80)
            $to = [Math]::Min($text.Length, $matchIndex + $WindowLines * 80)
            $window = $text.Substring($from, $to - $from)

            if (-not $nearRegex.IsMatch($window)) { continue }
        }

        $fileHits++
        $totalHits++

        if ($samples.Count -lt $MaxFiles) {
            $lineNumber = ([regex]::Matches($text.Substring(0, $matchIndex), "`n")).Count + 1
            $snippetStart = [Math]::Max(0, $matchIndex - 160)
            $snippetLength = [Math]::Min(320, $text.Length - $snippetStart)
            $snippet = $text.Substring($snippetStart, $snippetLength) -replace "\s+", " "

            [void]$samples.Add([pscustomobject]@{
                File    = $file.FullName.Replace((Split-Path $Root -Parent) + "\", "")
                Line    = $lineNumber
                Snippet = $snippet.Trim()
            })
        }
    }

    if ($fileHits -gt 0) { $filesWithHits++ }
}

Write-Host ("Шаблон: ""{0}""" -f $Pattern)
if ($Near) { Write-Host ("Рядом:  ""{0}"" (окно {1} строк)" -f $Near, $WindowLines) }
Write-Host ("Просканировано .bsl: {0}" -f $files.Count)
Write-Host ("Вхождений: {0} в файлах: {1}" -f $totalHits, $filesWithHits)

if ($totalHits -eq 0) {
    Write-Host "Конструкция в конфигурации не найдена: проверьте синтаксис по документации платформы, а не по аналогии." -ForegroundColor Yellow
    exit 1
}

if ($Brief) { exit 0 }

Write-Host ""
Write-Host "Примеры:"
foreach ($sample in $samples) {
    Write-Host ("  {0}:{1}" -f $sample.File, $sample.Line) -ForegroundColor Yellow
    Write-Host ("    {0}" -f $sample.Snippet)
    Write-Host ""
}
