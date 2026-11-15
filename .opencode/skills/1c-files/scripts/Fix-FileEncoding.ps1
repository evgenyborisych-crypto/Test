<#
.SYNOPSIS
    Приводит файлы выгрузки 1С к UTF-8 с BOM и CRLF.

.DESCRIPTION
    Без -Apply только показывает, что будет сделано. С -Apply перезаписывает
    файл: снимает возможный двойной BOM, одиночные CR и LF, пишет
    UTF-8 (BOM) + CRLF. Содержимое, кроме переводов строк и BOM, не меняется.

    Файлы, которые уже в порядке, не перезаписываются - иначе git покажет
    ложные изменения.

.EXAMPLE
    .\Fix-FileEncoding.ps1 -Path ..\..\..\..\src\DataProcessors\МояОбработка\Forms\Форма\Ext\Form\Module.bsl -Apply
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Path,

    [string[]]$Include = @("*.bsl"),

    [switch]$Apply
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

$strict = New-Object System.Text.UTF8Encoding($false, $true)
$target = New-Object System.Text.UTF8Encoding($true)

$changed = 0
$skipped = 0

foreach ($file in $files) {

    $bytes = [System.IO.File]::ReadAllBytes($file.FullName)

    if ($bytes.Length -eq 0) {
        $skipped++
        continue
    }

    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)

    try {
        $text = $strict.GetString($bytes)
    }
    catch {
        Write-Host "Пропуск (не UTF-8, вероятно бинарник): $($file.FullName)" -ForegroundColor Yellow
        $skipped++
        continue
    }

    # GetString возвращает BOM как первый символ U+FEFF: убираем его,
    # иначе при записи с BOM на выходе получится два BOM.
    $text = $text.TrimStart([char]0xFEFF)

    $crlfCount = ([regex]::Matches($text, "`r`n")).Count
    $lfCount = ([regex]::Matches($text, "`n")).Count
    $isXml = $file.Extension -eq ".xml"

    $normalized = $text
    if ($crlfCount -eq 0 -and $lfCount -gt 0) {
        # Файл целиком с LF (так пишут сторонние редакторы): меняем все переводы строк.
        $normalized = $text -replace "`r`n", "`n"
        $normalized = $normalized -replace "`r", "`n"
        $normalized = $normalized -replace "`n", "`r`n"
    }
    elseif (-not $isXml) {
        # В .bsl любой одиночный LF - это перевод строки, исправляем.
        $normalized = $text -replace "`r`n", "`n"
        $normalized = $normalized -replace "`r", "`n"
        $normalized = $normalized -replace "`n", "`r`n"
    }
    # В XML с CRLF одиночные LF не трогаем: внутри текста элемента это часть
    # значения, замена на CRLF изменила бы данные и дала diff при выгрузке.

    if ($hasBom -and $normalized -ceq $text) {
        $skipped++
        continue
    }

    if ($Apply) {
        [System.IO.File]::WriteAllText($file.FullName, $normalized, $target)
        Write-Host "Исправлен: $($file.FullName)"
    }
    else {
        Write-Host "Будет исправлен: $($file.FullName)"
    }
    $changed++
}

Write-Host ""
if ($Apply) {
    Write-Host "Исправлено: $changed, без изменений: $skipped"
}
else {
    Write-Host "Требуют правки: $changed, без изменений: $skipped"
    if ($changed -gt 0) {
        Write-Host "Повторите с -Apply, чтобы записать."
    }
}
