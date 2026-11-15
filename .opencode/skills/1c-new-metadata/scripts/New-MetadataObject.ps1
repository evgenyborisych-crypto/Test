<#
.SYNOPSIS
    Генерирует файл метаданных 1С по шаблону и регистрирует объект в Configuration.xml.

.DESCRIPTION
    Поддерживаются два вида объектов, которые чаще всего нужны в задачах:
    InformationRegister и DataProcessor.

    Что делает:
    1. Берёт шаблон из templates\<Kind>.xml.template.
    2. Подставляет имя, синоним и свежие GUID (каждый токен {{G1}}...{{Gn}}
       получает свой GUID, повторы одного токена - один и тот же GUID).
    3. Проверяет, что получился корректный XML.
    4. Пишет файл в UTF-8 с BOM и CRLF (как требует выгрузка 1С).
    5. Вставляет строку <Kind>Имя</Kind> в Configuration.xml в алфавитное место
       внутри блока своего типа.

    Форму и модуль объекта скрипт не создаёт: их собирают в Конфигураторе.

.EXAMPLE
    .\New-MetadataObject.ps1 -Kind InformationRegister -Name "бит_МойРегистр" -Synonym "Мой регистр"

.EXAMPLE
    .\New-MetadataObject.ps1 -Kind DataProcessor -Name "бит_МояОбработка" -Synonym "Моя обработка" -NoRegister
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("InformationRegister", "DataProcessor")]
    [string]$Kind,

    [Parameter(Mandatory = $true)]
    [string]$Name,

    [string]$Synonym,

    [string]$Root,

    [switch]$NoRegister,

    [switch]$Force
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

function Write-Utf8Bom {
    param([string]$Path, [string]$Text)

    $normalized = $Text -replace "`r`n", "`n"
    $normalized = $normalized -replace "`r", "`n"
    $normalized = $normalized -replace "`n", "`r`n"
    [System.IO.File]::WriteAllText($Path, $normalized, (New-Object System.Text.UTF8Encoding($true)))
}

function Register-ChildObject {
    param([string]$ConfigurationPath, [string]$Kind, [string]$Name)

    if (-not (Test-Path -LiteralPath $ConfigurationPath)) {
        throw "Configuration.xml не найден: $ConfigurationPath"
    }

    $text = [System.IO.File]::ReadAllText($ConfigurationPath, [System.Text.Encoding]::UTF8)
    $lines = New-Object System.Collections.ArrayList
    foreach ($line in ($text -split "`r`n")) { [void]$lines.Add($line) }

    $linePattern = "^\s*<$Kind>(?<n>[^<]*)</$Kind>\s*$"
    $siblings = @()
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $m = [regex]::Match($lines[$i], $linePattern)
        if ($m.Success) {
            $siblings += [pscustomobject]@{ Index = $i; Name = $m.Groups['n'].Value }
        }
    }

    foreach ($sibling in $siblings) {
        if ($sibling.Name -eq $Name) {
            return "уже зарегистрирован в Configuration.xml (строка $($sibling.Index + 1))"
        }
    }

    if ($siblings.Count -eq 0) {
        throw "В Configuration.xml нет ни одного <$Kind>. Добавьте строку <$Kind>$Name</$Kind> в ChildObjects вручную."
    }

    $indent = [regex]::Match($lines[$siblings[0].Index], "^(\s*)").Groups[1].Value
    $newLine = "$indent<$Kind>$Name</$Kind>"

    # Вставляем перед первым соседом, который по алфавиту больше нового имени;
    # если такого нет - сразу после последнего соседа своего типа.
    $insertIndex = -1
    foreach ($sibling in $siblings) {
        $cmp = [string]::Compare($sibling.Name, $Name, [StringComparison]::InvariantCultureIgnoreCase)
        if ($cmp -gt 0) {
            $insertIndex = $sibling.Index
            break
        }
    }
    if ($insertIndex -lt 0) {
        $insertIndex = $siblings[$siblings.Count - 1].Index + 1
    }

    $before = $siblings | Where-Object { $_.Index -lt $insertIndex } | Select-Object -Last 1
    $after = $siblings | Where-Object { $_.Index -ge $insertIndex } | Select-Object -First 1

    $lines.Insert($insertIndex, $newLine)
    Write-Utf8Bom -Path $ConfigurationPath -Text ($lines -join "`r`n")

    $position = "первым в блоке <$Kind>"
    if ($before) {
        $position = "после '$($before.Name)'"
        if ($after) { $position += ", перед '$($after.Name)'" }
    }
    return "добавлен в Configuration.xml, строка $($insertIndex + 1), $position"
}

if ($Name -notmatch '^[A-Za-zА-Яа-яЁё_][A-Za-zА-Яа-яЁё0-9_]*$') {
    throw "Недопустимое имя объекта: '$Name'. Разрешены буквы, цифры и подчёркивание, не с цифры."
}

if (-not $Root) {
    $repo = Find-RepoRoot -Start $PSScriptRoot
    if (-not $repo) { throw "Не найден корень репозитория (tools\settings.ps1). Укажите -Root." }
    $Root = Join-Path $repo "src"
}

if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
    throw "Папка исходников не найдена: $Root"
}

$configurationPath = Join-Path $Root "Configuration.xml"
if (-not (Test-Path -LiteralPath $configurationPath)) {
    throw "В папке исходников нет Configuration.xml: $Root"
}

$templatePath = Join-Path (Join-Path $PSScriptRoot "..\templates") "$Kind.xml.template"
$templatePath = [System.IO.Path]::GetFullPath($templatePath)
if (-not (Test-Path -LiteralPath $templatePath)) {
    throw "Шаблон не найден: $templatePath"
}

if (-not $Synonym) { $Synonym = $Name }

$folderName = if ($Kind -eq "InformationRegister") { "InformationRegisters" } else { "DataProcessors" }
$targetFolder = Join-Path $Root $folderName
if (-not (Test-Path -LiteralPath $targetFolder)) {
    New-Item -ItemType Directory -Path $targetFolder | Out-Null
}
$targetPath = Join-Path $targetFolder "$Name.xml"

if ((Test-Path -LiteralPath $targetPath) -and -not $Force) {
    throw "Файл уже существует: $targetPath. Используйте -Force, если нужно перезаписать."
}

$content = [System.IO.File]::ReadAllText($templatePath, [System.Text.Encoding]::UTF8)

$content = $content.Replace("{{NAME}}", $Name)
$content = $content.Replace("{{SYNONYM}}", $Synonym)

# Каждый уникальный токен {{Gn}} заменяем своим GUID: один токен - один GUID.
$tokens = @([regex]::Matches($content, "\{\{G\d+\}\}") | ForEach-Object { $_.Value } | Select-Object -Unique)
foreach ($token in $tokens) {
    $content = $content.Replace($token, [guid]::NewGuid().ToString())
}

try {
    [void][xml]$content
}
catch {
    throw "Сгенерированный XML не разбирается: $($_.Exception.Message)"
}

Write-Utf8Bom -Path $targetPath -Text $content
Write-Host "Создан: $targetPath"
Write-Host "Подставлено GUID: $($tokens.Count), XML корректен."

if ($NoRegister) {
    Write-Host ""
    Write-Host "Регистрация пропущена (-NoRegister). Добавьте в Configuration.xml в ChildObjects:"
    Write-Host "  <$Kind>$Name</$Kind>"
}
else {
    $result = Register-ChildObject -ConfigurationPath $configurationPath -Kind $Kind -Name $Name
    Write-Host $result
}

Write-Host ""
Write-Host "Дальше:"
Write-Host "  1. tools\load.ps1                  - конфигурация загружается без -UpdateDb"
Write-Host "  2. Открыть объект в Конфигураторе и дособрать: реквизиты, форму, модуль"
Write-Host "  3. tools\load.ps1 -UpdateDb        - применить к базе"
Write-Host "  4. tools\dump.ps1                  - выгрузить, чтобы форма и модуль попали в src"
