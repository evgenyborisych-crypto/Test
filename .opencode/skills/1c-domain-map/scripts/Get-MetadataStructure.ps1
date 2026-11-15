<#
.SYNOPSIS
    Печатает структуру объекта метаданных 1С из XML-выгрузки.

.DESCRIPTION
    Читает src\<ВидОбъекта>\<Имя>.xml и выводит то, что нужно знать перед
    правкой кода: имя и синоним, реквизиты с типами, табличные части с их
    реквизитами, измерения и ресурсы регистров, формы и наличие модулей.

    Ничего не выдумывает: всё берётся из XML. Типы расшифровываются из
    v8:Type (xs:string, cfg:CatalogRef.Имя и т.д.) в привычную запись
    (Строка(100), СправочникСсылка.Имя).

    Вид объекта определяется по папке выгрузки, поэтому -Kind нужен только
    если имя встречается в нескольких папках.

    Если реквизит помечен в свойстве "Комментарий", комментарий печатается
    в квадратных скобках: в этой конфигурации так иногда помечают доработки.

.PARAMETER Name
    Имя объекта метаданных, например ПриказПоСлушателям.

.PARAMETER Kind
    Папка выгрузки: Documents, Catalogs, InformationRegisters и т.д.
    Если не указан, объект ищется по всем папкам.

.PARAMETER Root
    Папка выгрузки, по умолчанию src\ репозитория.

.PARAMETER Brief
    Без служебных свойств и комментариев: только структура. Удобно для карты
    предметной области.

.EXAMPLE
    .\Get-MetadataStructure.ps1 -Name ПриказПоСлушателям

.EXAMPLE
    .\Get-MetadataStructure.ps1 -Name СлушателиКурсов -Kind Catalogs -Brief

.EXAMPLE
    .\Get-MetadataStructure.ps1 -Name ГруппаСтудента -Kind InformationRegisters -Brief
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Name,

    [string]$Kind,

    [string]$Root,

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

$KIND_WORDS = @{
    "Catalogs"                    = "Справочник"
    "Documents"                   = "Документ"
    "DocumentJournals"            = "ЖурналДокументов"
    "Enums"                       = "Перечисление"
    "Constants"                   = "Константа"
    "InformationRegisters"        = "РегистрСведений"
    "AccumulationRegisters"       = "РегистрНакопления"
    "AccountingRegisters"         = "РегистрБухгалтерии"
    "CalculationRegisters"        = "РегистрРасчета"
    "DataProcessors"              = "Обработка"
    "Reports"                     = "Отчет"
    "ChartsOfAccounts"            = "ПланСчетов"
    "ChartsOfCharacteristicTypes" = "ПланВидовХарактеристик"
    "BusinessProcesses"           = "БизнесПроцесс"
    "Tasks"                       = "Задача"
    "CommonModules"               = "ОбщийМодуль"
    "ExchangePlans"               = "ПланОбмена"
}

# Имя типа платформы -> как оно выглядит в коде 1С.
$TYPE_PREFIXES = @{
    "Catalog"                    = "Справочник"
    "Document"                   = "Документ"
    "Enum"                       = "Перечисление"
    "ExchangePlan"               = "ПланОбмена"
    "ChartOfAccounts"            = "ПланСчетов"
    "ChartOfCharacteristicTypes" = "ПланВидовХарактеристик"
    "BusinessProcess"            = "БизнесПроцесс"
    "Task"                       = "Задача"
    "DataProcessor"              = "Обработка"
    "Report"                     = "Отчет"
    "Constant"                   = "Константа"
}

$GROUP_TITLES = @{
    "Attribute"                   = "Реквизиты"
    "TabularSection"              = "Табличные части"
    "Dimension"                   = "Измерения"
    "Resource"                    = "Ресурсы"
    "Form"                        = "Формы"
    "Template"                    = "Макеты"
    "Command"                     = "Команды"
    "EnumValue"                   = "Значения перечисления"
    "Column"                      = "Графы"
    "AccountingFlag"              = "Признак учета"
    "ExtDimensionAccountingFlag"  = "Признак учета субконто"
}

$GROUP_ORDER = @(
    "Attribute", "TabularSection", "Dimension", "Resource",
    "EnumValue", "Column", "AccountingFlag", "ExtDimensionAccountingFlag",
    "Form", "Template", "Command"
)

function Convert-TypeName {
    param([string]$Raw)

    switch ($Raw) {
        "xs:string"       { return "Строка" }
        "xs:decimal"      { return "Число" }
        "xs:dateTime"     { return "Дата" }
        "xs:boolean"      { return "Булево" }
        "xs:base64Binary" { return "ДвоичныеДанные" }
        "v8:ValueStorage" { return "ХранилищеЗначения" }
        "v8:UUID"         { return "УникальныйИдентификатор" }
        "v8:ValueListType"   { return "СписокЗначений" }
        "v8:ValueTable"      { return "ТаблицаЗначений" }
        "v8:ValueTree"       { return "ДеревоЗначений" }
        "v8:TypeDescription" { return "ОписаниеТипов" }
        "v8:StandardPeriod"  { return "СтандартныйПериод" }
        "v8:Null"         { return "Null" }
        "cfg:ConstantsSet" { return "НаборКонстант" }
        "cfg:ReportBuilder" { return "ПостроительОтчета" }
    }

    # cfg:CatalogRef.Имя -> СправочникСсылка.Имя
    if ($Raw -match '^cfg:(?<kind>[A-Za-z]+?)(?<suffix>Ref|Object|Selection|List|Manager|RecordKey|Record|RecordSet)?\.(?<name>.+)$') {
        $kindName = $Matches["kind"]
        $suffix = $Matches["suffix"]
        $objName = $Matches["name"]

        if ($TYPE_PREFIXES.ContainsKey($kindName)) { $base = $TYPE_PREFIXES[$kindName] }
        else { $base = $kindName }

        switch ($suffix) {
            "Ref"       { return "${base}Ссылка.$objName" }
            "Object"    { return "${base}Объект.$objName" }
            "Selection" { return "${base}Выборка.$objName" }
            "List"      { return "${base}Список.$objName" }
            "Record"    { return "${base}Запись.$objName" }
            "RecordKey" { return "${base}КлючЗаписи.$objName" }
            default     { return "$base.$objName" }
        }
    }

    return $Raw
}

function Convert-TypeNode {
    param([System.Xml.XmlElement]$TypeNode)

    $parts = @()
    $stringLength = $null
    $digits = $null
    $fraction = $null
    $dateFractions = $null

    foreach ($node in @($TypeNode.ChildNodes | Where-Object { $_.NodeType -eq "Element" })) {
        switch ($node.LocalName) {
            "StringQualifiers" {
                $len = $node.SelectSingleNode("*[local-name()='Length']")
                if ($len) { $stringLength = $len.InnerText }
            }
            "NumberQualifiers" {
                $d = $node.SelectSingleNode("*[local-name()='Digits']")
                $f = $node.SelectSingleNode("*[local-name()='FractionDigits']")
                if ($d) { $digits = $d.InnerText }
                if ($f) { $fraction = $f.InnerText }
            }
            "DateQualifiers" {
                $df = $node.SelectSingleNode("*[local-name()='DateFractions']")
                if ($df) { $dateFractions = $df.InnerText }
            }
            "Type"    { $parts += Convert-TypeName -Raw $node.InnerText }
            "TypeSet" { $parts += "ЛюбаяСсылка(" + $node.InnerText + ")" }
        }
    }

    if ($parts.Count -eq 1) {
        if ($parts[0] -eq "Строка" -and $stringLength) { return "Строка($stringLength)" }
        if ($parts[0] -eq "Число" -and $digits) { return "Число($digits,$fraction)" }
        if ($parts[0] -eq "Дата" -and $dateFractions -eq "DateTime") { return "Дата(ДатаВремя)" }
    }
    return (($parts | Where-Object { $_ }) -join ", ")
}

function Get-Prop {
    param([System.Xml.XmlElement]$Properties, [string]$PropName)

    if (-not $Properties) { return "" }
    $node = $Properties.SelectSingleNode("*[local-name()='$PropName']")
    if (-not $node) { return "" }
    return $node.InnerText.Trim()
}

function Get-Synonym {
    param([System.Xml.XmlElement]$Properties)

    if (-not $Properties) { return "" }
    $content = $Properties.SelectSingleNode("*[local-name()='Synonym']/*[local-name()='item']/*[local-name()='content']")
    if (-not $content) { return "" }
    return $content.InnerText.Trim()
}

function Get-TypeText {
    param([System.Xml.XmlElement]$Properties)

    if (-not $Properties) { return "" }
    $typeNode = $Properties.SelectSingleNode("*[local-name()='Type']")
    if (-not $typeNode) { return "" }
    return Convert-TypeNode -TypeNode $typeNode
}

function Get-ItemInfo {
    param([System.Xml.XmlElement]$Node, [System.Xml.XmlElement]$OwnerProps)

    $p = $Node.SelectSingleNode("*[local-name()='Properties']")
    # Формы и макеты в выгрузке - просто <Form>Имя</Form>, без свойств.
    if ($p) { $name = Get-Prop -Properties $p -PropName "Name" }
    else { $name = $Node.InnerText.Trim() }
    $typeText = Get-TypeText -Properties $p

    $extras = @()
    $synonym = Get-Synonym -Properties $p
    if ($synonym -and $synonym -ne $name) { $extras += "синоним: $synonym" }

    if (-not $Brief) {
        $comment = (Get-Prop -Properties $p -PropName "Comment") -replace "\s+", " "
        if ($comment) { $extras += "комментарий: $comment" }

        $indexing = Get-Prop -Properties $p -PropName "Indexing"
        if ($indexing -and $indexing -ne "DontIndex") { $extras += "индексируется" }

        if ($Node.LocalName -eq "Dimension") {
            if ((Get-Prop -Properties $p -PropName "Master") -eq "true") { $extras += "ведущее" }
            if ((Get-Prop -Properties $p -PropName "MainFilter") -eq "true") { $extras += "основной отбор" }
        }

        # Основные и вспомогательные формы: значение - полная ссылка вида
        # Catalog.Группы.Form.ФормаСписка, поэтому сравниваем хвост после точки.
        if ($OwnerProps) {
            foreach ($propNode in @($OwnerProps.ChildNodes | Where-Object { $_.NodeType -eq "Element" })) {
                if ($propNode.LocalName -notmatch '^(Default|Auxiliary)[A-Za-z]*Form$') { continue }
                $value = $propNode.InnerText.Trim()
                if (-not $value) { continue }
                if ($value -eq $name -or $value.EndsWith(".$name")) {
                    $label = if ($propNode.LocalName -like "Default*") { "основная" } else { "вспомогательная" }
                    $extras += "$label ($($propNode.LocalName))"
                }
            }
        }
    }

    return [pscustomobject]@{
        Name   = $name
        Type   = $typeText
        Extras = $extras
        Node   = $Node
    }
}

function Show-Rows {
    param([object[]]$Rows, [string]$Indent)

    if ($Rows.Count -eq 0) { return }
    $width = ($Rows | ForEach-Object { $_.Name.Length } | Measure-Object -Maximum).Maximum

    foreach ($row in $Rows) {
        $line = "$Indent" + $row.Name.PadRight($width)
        if ($row.Type) { $line += ": " + $row.Type }
        if ($row.Extras.Count -gt 0) { $line += "  [" + ($row.Extras -join "; ") + "]" }
        Write-Output $line.TrimEnd()
    }
}

if (-not $Root) {
    $repo = Find-RepoRoot -Start $PSScriptRoot
    if (-not $repo) { throw "Не найден корень репозитория (tools\settings.ps1). Укажите -Root." }
    $Root = Join-Path $repo "src"
}

if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
    throw "Папка исходников не найдена: $Root"
}

$candidates = @()
if ($Kind) {
    $path = Join-Path (Join-Path $Root $Kind) "$Name.xml"
    if (Test-Path -LiteralPath $path) { $candidates += Get-Item -LiteralPath $path }
}
else {
    $candidates = @(Get-ChildItem -LiteralPath $Root -Directory | ForEach-Object {
        $p = Join-Path $_.FullName "$Name.xml"
        if (Test-Path -LiteralPath $p) { Get-Item -LiteralPath $p }
    })
}

if ($candidates.Count -eq 0) {
    throw "Объект '$Name' не найден в выгрузке ($Root). Проверьте имя и -Kind."
}
if ($candidates.Count -gt 1) {
    $where = ($candidates | ForEach-Object { $_.Directory.Name }) -join ", "
    throw "Имя '$Name' встречается в нескольких папках ($where). Укажите -Kind."
}

$file = $candidates[0]
$kindFolder = $file.Directory.Name
$kindWord = $KIND_WORDS[$kindFolder]
if (-not $kindWord) { $kindWord = $kindFolder }

$text = [System.IO.File]::ReadAllText($file.FullName, [System.Text.Encoding]::UTF8)
[xml]$doc = $text

# Переменная названа $rootElement, а не $root: параметр $Root объявлен как
# [string], а PowerShell не различает регистр, и XML молча стал бы строкой.
$rootElement = $doc.MetaDataObject
$obj = @($rootElement.ChildNodes | Where-Object { $_.NodeType -eq "Element" })[0]
$props = $obj.SelectSingleNode("*[local-name()='Properties']")

$fullName = "$kindWord.$Name"
Write-Output $fullName
Write-Output ("=" * $fullName.Length)

$synonym = Get-Synonym -Properties $props
$comment = (Get-Prop -Properties $props -PropName "Comment") -replace "\s+", " "

Write-Output "Файл:    $($file.FullName)"
Write-Output "UUID:    $($obj.GetAttribute("uuid"))"
if ($synonym) { Write-Output "Синоним: $synonym" }
if ($comment -and -not $Brief) { Write-Output "Комментарий: $comment" }

if (-not $Brief) {
    $propOrder = @(
        "NumberType", "NumberLength", "NumberPeriodicity", "Autonumbering",
        "InformationRegisterPeriodicity", "WriteMode", "Hierarchical", "HierarchyType",
        "CodeLength", "DescriptionLength", "Posting", "RealTimePosting",
        "DataLockControlMode", "UseStandardCommands"
    )
    $propLines = @()
    foreach ($propName in $propOrder) {
        $value = Get-Prop -Properties $props -PropName $propName
        if ($value) { $propLines += ("{0,-28}{1}" -f ($propName + ":"), $value) }
    }
    if ($propLines.Count -gt 0) {
        Write-Output ""
        $propLines | ForEach-Object { Write-Output $_ }
    }
}

$childrenNode = $obj.SelectSingleNode("*[local-name()='ChildObjects']")
$allChildren = @()
if ($childrenNode) {
    $allChildren = @($childrenNode.ChildNodes | Where-Object { $_.NodeType -eq "Element" })
}

foreach ($group in $GROUP_ORDER) {
    $items = @($allChildren | Where-Object { $_.LocalName -eq $group })
    if ($items.Count -eq 0) { continue }

    $title = $GROUP_TITLES[$group]
    if (-not $title) { $title = $group }
    Write-Output ""
    Write-Output "## $title ($($items.Count))"

    $rows = @($items | ForEach-Object { Get-ItemInfo -Node $_ -OwnerProps $props })
    Show-Rows -Rows $rows -Indent "  "

    if ($group -eq "TabularSection") {
        foreach ($row in $rows) {
            $subNode = $row.Node.SelectSingleNode("*[local-name()='ChildObjects']")
            if (-not $subNode) { continue }
            $subItems = @($subNode.ChildNodes | Where-Object { $_.NodeType -eq "Element" })
            if ($subItems.Count -eq 0) { continue }
            $subRows = @($subItems | ForEach-Object { Get-ItemInfo -Node $_ -OwnerProps $null })
            Write-Output ""
            Write-Output "  -- $($row.Name)"
            Show-Rows -Rows $subRows -Indent "       "
        }
    }
}

# Модули: наличие файлов говорит о том, где живёт логика.
# В иерархической выгрузке рядом с Objects\Имя.xml лежит одноимённая папка
# Objects\Имя, в ней Ext и Forms. Брать просто DirectoryName нельзя: тогда
# путь получится Documents\Ext\ObjectModule.bsl, то есть на уровень выше.
$objectFolder = Join-Path $file.DirectoryName $Name
$hasFolder = Test-Path -LiteralPath $objectFolder -PathType Container

$foundModules = @()
$modulePaths = @(
    @{ Path = "Ext\ObjectModule.bsl";       Title = "модуль объекта" },
    @{ Path = "Ext\ManagerModule.bsl";      Title = "модуль менеджера" },
    @{ Path = "Ext\RecordSetModule.bsl";    Title = "модуль набора записей" },
    @{ Path = "Ext\ValueManagerModule.bsl"; Title = "модуль менеджера значения" }
)

if ($hasFolder) {
    foreach ($m in $modulePaths) {
        $p = Join-Path $objectFolder $m.Path
        if (Test-Path -LiteralPath $p) {
            $foundModules += "  {0,-26} {1} ({2} B)" -f ($m.Title + ":"), $m.Path, (Get-Item -LiteralPath $p).Length
        }
    }

    $formsDir = Join-Path $objectFolder "Forms"
    if (Test-Path -LiteralPath $formsDir) {
        foreach ($formDir in (Get-ChildItem -LiteralPath $formsDir -Directory)) {
            $p = Join-Path $formDir.FullName "Ext\Form\Module.bsl"
            if (Test-Path -LiteralPath $p) {
                $foundModules += "  {0,-26} {1} ({2} B)" -f ("модуль формы $($formDir.Name):"), "Forms\$($formDir.Name)\Ext\Form\Module.bsl", (Get-Item -LiteralPath $p).Length
            }
        }
    }
}

if ($foundModules.Count -gt 0) {
    Write-Output ""
    Write-Output "## Модули"
    $foundModules | ForEach-Object { Write-Output $_ }
}
