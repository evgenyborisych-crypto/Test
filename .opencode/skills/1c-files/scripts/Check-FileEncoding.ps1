<#
.SYNOPSIS
    Проверяет кодировку и переводы строк файлов выгрузки 1С.

.DESCRIPTION
    Для каждого файла проверяет вещи, которые платформа 1С требует от выгрузки
    в иерархическом формате: наличие BOM, корректность UTF-8 и CRLF.

    По умолчанию проверяются только *.bsl - это файлы, которые правим мы.
    В *.xml у платформы бывают законные одиночные LF (многострочные строки
    и разметка форм), а в *.html и *.bin в выгрузке лежат вендорские файлы
    с LF и без BOM: их не трогаем.

    Код возврата: 0 - нарушений нет, 1 - есть нарушения.

.EXAMPLE
    .\Check-FileEncoding.ps1 -Path D:\OpenCode\Test\src

.EXAMPLE
    .\Check-FileEncoding.ps1 -Path ..\..\..\..\src\DataProcessors\МояОбработка

.EXAMPLE
    .\Check-FileEncoding.ps1 -Path D:\OpenCode\Test\src -Include *.xml
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Path,

    [string[]]$Include = @("*.bsl")
)

$ErrorActionPreference = "Stop"

function Test-Mask {
    param([System.IO.FileInfo]$File, [string[]]$Mask)

    foreach ($pattern in $Mask) {
        if ($File.Name -like $pattern) { return $true }
    }
    return $false
}

function Get-TargetFiles {
    param([string]$Root, [string[]]$Mask)

    if (Test-Path -LiteralPath $Root -PathType Container) {
        $all = Get-ChildItem -LiteralPath $Root -Recurse -File
        return @($all | Where-Object { Test-Mask -File $_ -Mask $Mask })
    }
    return @(Get-Item -LiteralPath $Root)
}

$files = Get-TargetFiles -Root $Path -Mask $Include
if ($files.Count -eq 0) {
    Write-Host "Файлов по маске ($($Include -join ', ')) не найдено: $Path"
    exit 0
}

# Строгий декодер: бросает исключение на битой последовательности,
# в отличие от Encoding.UTF8, который молча подставляет символ замены.
$strict = New-Object System.Text.UTF8Encoding($false, $true)

$problems = New-Object System.Collections.ArrayList
foreach ($file in $files) {

    $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)

    $invalidUtf8 = $false
    try {
        $text = $strict.GetString($bytes)
    }
    catch {
        $invalidUtf8 = $true
        $text = ""
    }

    $crlfCount = ([regex]::Matches($text, "`r`n")).Count
    $lfCount = ([regex]::Matches($text, "`n")).Count
    $loneLf = $lfCount - $crlfCount
    $isXml = $file.Extension -eq ".xml"

    # В XML одиночный LF бывает законным: так платформа пишет многострочные
    # строки (DetailedInformation в Configuration.xml) и разметку некоторых форм.
    # Поэтому для XML одиночные LF не считаем нарушением, проверяем только
    # случай, когда файл целиком с LF.
    if ($isXml) { $loneLf = 0 }

    $issues = @()
    if (-not $hasBom) { $issues += "нет BOM" }
    if ($invalidUtf8) { $issues += "не UTF-8" }
    if ($loneLf -gt 0) { $issues += "LF без CR: $loneLf" }
    if ($crlfCount -eq 0 -and $lfCount -gt 0) { $issues += "файл целиком с LF" }

    if ($issues.Count -gt 0) {
        [void]$problems.Add([pscustomobject]@{
            File   = $file.FullName
            Issues = ($issues -join ", ")
        })
    }
}

if ($problems.Count -eq 0) {
    Write-Host "OK: $($files.Count) файл(ов), все UTF-8 с BOM и CRLF."
    exit 0
}

Write-Host "Нарушений: $($problems.Count) из $($files.Count) файл(ов):" -ForegroundColor Yellow
foreach ($problem in $problems) {
    Write-Host ("  {0}`n      {1}" -f $problem.File, $problem.Issues)
}
Write-Host ""
Write-Host "Исправить: .\Fix-FileEncoding.ps1 -Path <путь> -Apply"
exit 1
