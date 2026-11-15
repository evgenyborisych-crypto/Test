<#
.SYNOPSIS
    Ищет, где в модулях используется объект метаданных.

.DESCRIPTION
    Отвечает на вопрос "кто работает с этим объектом": находит обращения к
    менеджеру, типы ссылок, имена в текстах запросов, имена в метаданных
    других объектов и раскладывает находки по категориям.

    Вид объекта определяется по папке выгрузки, поэтому префиксы не нужно
    угадывать: для Справочники.СлушателиКурсов скрипт сам знает, что искать
    "Справочники.СлушателиКурсов", "СправочникСсылка.СлушателиКурсов",
    "Справочник.СлушателиКурсов" в запросах и т.д.

    По умолчанию смотрит только src\**\*.bsl: этого достаточно, чтобы понять
    код. С -IncludeMetadata дополнительно ищет имя в XML объектов.

.PARAMETER Name
    Имя объекта метаданных, например СлушателиКурсов.

.PARAMETER Kind
    Папка выгрузки: Catalogs, Documents, InformationRegisters и т.д.
    Если не указан, объект ищется по всем папкам.

.PARAMETER Root
    Папка выгрузки, по умолчанию src\ репозитория.

.PARAMETER Top
    Сколько файлов показать в списке "где больше всего", по умолчанию 15.

.PARAMETER ShowLines
    Показать первые вхождения с номерами строк (до 5 на файл).

.PARAMETER IncludeMetadata
    Искать ещё и в XML: кто ссылается на объект реквизитом.

.EXAMPLE
    .\Find-ObjectUsage.ps1 -Name СлушателиКурсов

.EXAMPLE
    .\Find-ObjectUsage.ps1 -Name ПриказПоСлушателям -ShowLines -Top 10

.EXAMPLE
    .\Find-ObjectUsage.ps1 -Name ЦиклыДПО -IncludeMetadata
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Name,

    [string]$Kind,

    [string]$Root,

    [int]$Top = 15,

    [switch]$ShowLines,

    [switch]$IncludeMetadata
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

# Вид объекта -> как он выглядит в коде и в тексте запроса.
$CODE_FORMS = @{
    "Catalogs"             = @{ Manager = "Справочники";   Ref = "СправочникСсылка";      Query = "Справочник" }
    "Documents"            = @{ Manager = "Документы";     Ref = "ДокументСсылка";         Query = "Документ" }
    "InformationRegisters" = @{ Manager = "РегистрыСведений"; Ref = "РегистрСведенийСсылка"; Query = "РегистрСведений" }
    "AccumulationRegisters" = @{ Manager = "РегистрыНакопления"; Ref = "РегистрНакопленияСсылка"; Query = "РегистрНакопления" }
    "Enums"                = @{ Manager = "Перечисления";  Ref = "ПеречислениеСсылка";     Query = "Перечисление" }
    "DataProcessors"       = @{ Manager = "Обработки";     Ref = "ОбработкаСсылка";        Query = "Обработка" }
    "Reports"              = @{ Manager = "Отчеты";        Ref = "ОтчетСсылка";            Query = "Отчет" }
    "BusinessProcesses"    = @{ Manager = "БизнесПроцессы"; Ref = "БизнесПроцессСсылка";   Query = "БизнесПроцесс" }
    "Tasks"                = @{ Manager = "Задачи";        Ref = "ЗадачаСсылка";           Query = "Задача" }
    "ChartsOfCharacteristicTypes" = @{ Manager = "ПланыВидовХарактеристик"; Ref = "ПланВидовХарактеристикСсылка"; Query = "ПланВидовХарактеристик" }
}

if (-not $Root) {
    $repo = Find-RepoRoot -Start $PSScriptRoot
    if (-not $repo) { throw "Не найден корень репозитория (tools\settings.ps1). Укажите -Root." }
    $Root = Join-Path $repo "src"
}

if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
    throw "Папка исходников не найдена: $Root"
}

# Вид объекта: по -Kind или по тому, где нашёлся файл.
$kindFolder = $Kind
if (-not $kindFolder) {
    $found = @(Get-ChildItem -LiteralPath $Root -Directory | Where-Object {
        Test-Path -LiteralPath (Join-Path $_.FullName "$Name.xml")
    })
    if ($found.Count -eq 0) {
        throw "Объект '$Name' не найден в выгрузке ($Root). Проверьте имя и -Kind."
    }
    if ($found.Count -gt 1) {
        $where = ($found | ForEach-Object { $_.Name }) -join ", "
        throw "Имя '$Name' встречается в нескольких папках ($where). Укажите -Kind."
    }
    $kindFolder = $found[0].Name
}

$forms = $CODE_FORMS[$kindFolder]
if (-not $forms) {
    Write-Host "Вид '$kindFolder' не описан в скрипте, ищу только по имени объекта."
    $forms = @{ Manager = $null; Ref = $null; Query = $null }
}

# Категория -> список шаблонов поиска.
$patterns = [ordered]@{}
if ($forms.Manager) {
    $patterns["обращение к менеджеру ($($forms.Manager).$Name)"] = $forms.Manager + "." + $Name
    $patterns["тип ссылки ($($forms.Ref).$Name)"] = $forms.Ref + "." + $Name
    $patterns["текст запроса ($($forms.Query).$Name)"] = $forms.Query + "." + $Name
}
$patterns["имя без префикса ($Name)"] = $Name

Write-Host "Объект: $kindFolder.$Name"
Write-Host "Папка:  $Root"
Write-Host ""

$files = @(Get-ChildItem -LiteralPath $Root -Recurse -File -Filter "*.bsl")
Write-Host "Модулей .bsl: $($files.Count)"

# Один проход по файлам, чтобы не читать 3 000 модулей на каждый шаблон.
$categoryHits = [ordered]@{}
foreach ($key in $patterns.Keys) { $categoryHits[$key] = 0 }

$fileHits = New-Object System.Collections.ArrayList
$metadataHits = New-Object System.Collections.ArrayList

foreach ($file in $files) {
    $text = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
    if (-not $text.Contains($Name)) { continue }

    $lines = $null
    $count = 0
    $examples = New-Object System.Collections.ArrayList
    $shownLines = @{}

    foreach ($key in $patterns.Keys) {
        $pattern = $patterns[$key]
        # Границы слова: чтобы "Группы" не находилось внутри "ГруппыСтудента".
        $regex = [regex]::Escape($pattern) + '(?![A-Za-zА-Яа-яЁё0-9_])'
        $matches = [regex]::Matches($text, $regex)
        if ($matches.Count -eq 0) { continue }

        $categoryHits[$key] += $matches.Count
        $count += $matches.Count

        if ($ShowLines) {
            if ($null -eq $lines) { $lines = $text -split "`r`n|`n" }
            foreach ($m in $matches) {
                $lineNo = ($text.Substring(0, $m.Index) -split "`r`n|`n").Count
                # Строка уже показана по другому шаблону: не дублируем.
                if ($shownLines.ContainsKey($lineNo)) { continue }
                if ($shownLines.Count -ge 5) { break }
                $shownLines[$lineNo] = $true
                $preview = $lines[$lineNo - 1].Trim()
                if ($preview.Length -gt 110) { $preview = $preview.Substring(0, 110) + "..." }
                [void]$examples.Add("      $lineNo : $preview")
            }
        }
    }

    if ($count -gt 0) {
        [void]$fileHits.Add([pscustomobject]@{
            Path     = $file.FullName.Replace($Root + "\", "")
            Count    = $count
            Examples = $examples
        })
    }
}

$total = ($categoryHits.Values | Measure-Object -Sum).Sum

Write-Host ""
Write-Host "Вхождений: $total в файлах: $($fileHits.Count)"
if ($total -eq 0) {
    Write-Host "Объект в коде не используется: возможно, он нужен только для хранения данных."
    return
}

Write-Host ""
Write-Host "По категориям:"
foreach ($key in $categoryHits.Keys) {
    if ($categoryHits[$key] -gt 0) {
        Write-Host ("  {0,6}  {1}" -f $categoryHits[$key], $key)
    }
}

Write-Host ""
Write-Host "Где больше всего (топ $Top):"
$fileHits | Sort-Object -Property Count -Descending | Select-Object -First $Top | ForEach-Object {
    Write-Host ("  {0,6}  {1}" -f $_.Count, $_.Path)
    if ($ShowLines) { $_.Examples | ForEach-Object { Write-Host $_ } }
}

if ($IncludeMetadata) {
    Write-Host ""
    Write-Host "Ссылки в метаданных:"
    $xmlFiles = @(Get-ChildItem -LiteralPath $Root -Recurse -File -Filter "*.xml")
    $refPattern = if ($forms.Ref) { $forms.Ref + "." + $Name } else { $Name }
    foreach ($file in $xmlFiles) {
        $text = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
        if (-not $text.Contains($refPattern)) { continue }
        $hits = [regex]::Matches($text, [regex]::Escape($refPattern)).Count

        # Имя реквизита, в котором встретилась ссылка: берём ближайшее <Name> перед вхождением.
        $first = [regex]::Match($text, [regex]::Escape($refPattern)).Index
        $before = $text.Substring(0, $first)
        $nameMatch = [regex]::Matches($before, "<Name>([^<]*)</Name>")
        $attr = if ($nameMatch.Count -gt 0) { $nameMatch[$nameMatch.Count - 1].Groups[1].Value } else { "?" }

        [void]$metadataHits.Add(("  {0,4}  {1}  (реквизит: {2})" -f $hits, $file.FullName.Replace($Root + "\", ""), $attr))
    }
    if ($metadataHits.Count -eq 0) {
        Write-Host "  нет"
    }
    else {
        $metadataHits | ForEach-Object { Write-Host $_ }
    }
}
