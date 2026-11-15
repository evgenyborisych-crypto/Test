<#
.SYNOPSIS
    Проверяет, готов ли репозиторий к коммиту, и раскладывает изменения по смыслу.

.DESCRIPTION
    Собирает в одном отчёте то, что перед коммитом приходится смотреть глазами:

    1. Изменённые файлы, разложенные по категориям: наш код, метаданные,
       шум выгрузки, инфраструктура, непонятное.
    2. Для XML - эвристика "это шум выгрузки": только пустые элементы удалены,
       только версии в ConfigDumpInfo, только стандартные реквизиты добавлены.
    3. Для .bsl - покрытие добавленных строк маркерами доработок.
       Удалённые строки тоже считаются: по AGENTS.md код не стирают,
       а комментируют с маркером.
    4. Запрещённые конструкции в добавленных строках (Сообщить, СоздатьОбъект,
       Выполнить, Вычислить, Предупреждение).
    5. Кодировка изменённых .bsl, если рядом лежит навык 1c-files.

    Скрипт ничего не меняет и не коммитит: только отчёт и код возврата.
    Код возврата 1 - есть замечания, 0 - чисто.

.PARAMETER Root
    Корень репозитория, по умолчанию определяется по tools\settings.ps1.

.PARAMETER Base
    С чем сравнивать, по умолчанию HEAD. Для незакоммиченных правок
    это и нужно: git diff HEAD.

.PARAMETER ShowDiff
    Напечатать проблемные строки целиком.

.EXAMPLE
    .\Show-CommitReadiness.ps1

.EXAMPLE
    .\Show-CommitReadiness.ps1 -ShowDiff
#>
[CmdletBinding()]
param(
    [string]$Root,

    [string]$Base = "HEAD",

    [switch]$ShowDiff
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

function Invoke-Git {
    param([string[]]$Arguments, [switch]$AllowFail)

    $output = & git -C $Root @Arguments 2>&1
    if ($LASTEXITCODE -ne 0 -and -not $AllowFail) {
        throw "git $($Arguments -join ' ') завершился с кодом $LASTEXITCODE`n$output"
    }
    return @($output)
}

# Маркер доработки: // ++ БИТ Аронович Е. 2026-11-13 #MGPU-25
# В живом коде встречаются варианты без точки после "Е" и без пробела после //,
# поэтому шаблон терпимый: чужой стиль не считаем ошибкой.
$MARKER_REGEX = '//\s*(?<sign>\+\+|--|\+-)\s*БИТ\s+Аронович\s+Е\.?\s+(?<date>\d{4}-\d{2}-\d{2})(?:\s*#(?<tag>[^\s]+))?'

# Конструкции, запрещённые AGENTS.md 5.1. Проверяем по добавленным строкам.
$FORBIDDEN = @(
    @{ Pattern = '\bСообщить\s*\(';                       Rule = 'Сообщить() вместо ОбщегоНазначения.СообщитьПользователю' },
    @{ Pattern = '\bСоздатьОбъект\s*\(';                  Rule = 'СоздатьОбъект() запрещён' },
    @{ Pattern = '(?<![А-Яа-яA-Za-z])Выполнить\s*\(';     Rule = 'Выполнить() запрещён' },
    @{ Pattern = '(?<![А-Яа-яA-Za-z])Вычислить\s*\(';     Rule = 'Вычислить() запрещён' },
    @{ Pattern = '\bПредупреждение\s*\(';                 Rule = 'Предупреждение() запрещено' }
)

function Get-Category {
    param([string]$Path)

    if ($Path -eq "src/ConfigDumpInfo.xml") { return "шум: версии выгрузки" }
    if ($Path -like "*.bsl") { return "код" }
    if ($Path -like "src/*.xml" -or $Path -like "src/*/*.xml") { return "метаданные" }
    if ($Path -like "src/*") { return "метаданные" }
    if ($Path -like "AGENTS.md" -or $Path -like "docs/*" -or $Path -like "tools/*") { return "инфраструктура" }
    if ($Path -like ".opencode/*") { return "инфраструктура" }
    return "прочее"
}

# Разбор diff: возвращает добавленные и удалённые строки по номерам в новой/старой версии.
function Get-DiffLines {
    param([string]$Path, [switch]$Untracked)

    if ($Untracked) {
        # git diff не показывает неотслеживаемые файлы: считаем, что добавлен весь файл.
        $fullPath = Join-Path $Root ($Path -replace '/', '\')
        $added = New-Object System.Collections.ArrayList
        if (Test-Path -LiteralPath $fullPath) {
            $all = [System.IO.File]::ReadAllLines($fullPath, [System.Text.Encoding]::UTF8)
            for ($i = 0; $i -lt $all.Count; $i++) {
                [void]$added.Add([pscustomobject]@{ Number = $i + 1; Text = $all[$i] })
            }
        }
        return [pscustomobject]@{ Added = $added; Removed = @() }
    }

    $diff = & git -C $Root diff --unified=0 --no-color $Base -- $Path 2>&1
    $added = New-Object System.Collections.ArrayList
    $removed = New-Object System.Collections.ArrayList

    $newLine = 0
    $oldLine = 0
    $inHunk = $false

    foreach ($line in $diff) {
        if ($line -match '^@@ -(?<from>\d+)(,\d+)? \+(?<to>\d+)(,\d+)? @@') {
            $oldLine = [int]$Matches['from']
            $newLine = [int]$Matches['to']
            $inHunk = $true
            continue
        }
        if (-not $inHunk) { continue }
        if ($line -like "\ No newline at end of file") { continue }

        if ($line.StartsWith("+++") -or $line.StartsWith("---")) { continue }

        if ($line.StartsWith("+")) {
            [void]$added.Add([pscustomobject]@{ Number = $newLine; Text = $line.Substring(1) })
            $newLine++
        }
        elseif ($line.StartsWith("-")) {
            [void]$removed.Add([pscustomobject]@{ Number = $oldLine; Text = $line.Substring(1) })
            $oldLine++
        }
        else {
            $newLine++
            $oldLine++
        }
    }

    return [pscustomobject]@{ Added = $added; Removed = $removed }
}

# Эвристика для XML: похоже ли изменение на шум выгрузки.
function Test-DumpNoise {
    param([string]$Path)

    $diff = & git -C $Root diff --unified=0 --no-color $Base -- $Path 2>&1
    $added = @()
    $removed = @()

    foreach ($line in $diff) {
        if ($line.StartsWith("+++") -or $line.StartsWith("---")) { continue }
        if ($line.StartsWith("@@")) { continue }
        if ($line.StartsWith("+")) { $added += $line.Substring(1).Trim() }
        elseif ($line.StartsWith("-")) { $removed += $line.Substring(1).Trim() }
    }

    if ($added.Count -eq 0 -and $removed.Count -eq 0) { return $null }

    # Удалены только пустые элементы: <appearance/>, <dcsset:dataParameters/>, <printSettings>...
    $emptyTagPattern = '^<[A-Za-zА-Яа-я0-9_:\-]+/>$|^<[A-Za-zА-Яа-я0-9_:\-]+>\s*</[A-Za-zА-Яа-я0-9_:\-]+>$|^</?printSettings>$'
    if ($added.Count -eq 0 -and @($removed | Where-Object { $_ -notmatch $emptyTagPattern }).Count -eq 0) {
        return "удалены только пустые элементы"
    }

    # Только коды предопределённых обнулились.
    if (@($removed | Where-Object { $_ -notmatch '<Code>.*</Code>' }).Count -eq 0 -and
        @($added | Where-Object { $_ -notmatch '<Code/>|<Code></Code>' }).Count -eq 0) {
        return "обнулены коды предопределённых элементов"
    }

    # Добавлены только стандартные реквизиты (платформа новее, чем выгрузка).
    # xr:Item с MDObjectRef - это ссылка в Content подсистемы, а не реквизит,
    # поэтому такие строки шумом не считаются.
    $notStandard = @($added | Where-Object {
        $_ -notmatch '<xr:StandardAttribute|<xr:TypeId>|<xr:ValueId>' -and
        -not ($_ -match '^\s*</?xr:' -and $_ -notmatch '<xr:Item|xr:MDObjectRef')
    })
    if ($notStandard.Count -eq 0) {
        return "добавлены стандартные реквизиты платформы"
    }

    return $null
}

if (-not $Root) {
    $repo = Find-RepoRoot -Start $PSScriptRoot
    if (-not $repo) { throw "Не найден корень репозитория (tools\settings.ps1). Укажите -Root." }
    $Root = $repo
}
$Root = (Resolve-Path -LiteralPath $Root).Path

$status = Invoke-Git -Arguments @("status", "--porcelain", "--untracked-files=all")
$status = @($status | Where-Object { $_ -and $_.Trim() })

if ($status.Count -eq 0) {
    Write-Host "Изменений нет: коммитить нечего."
    Write-Host "Если правки уже в индексе и вы хотите проверить последний коммит: -Base HEAD~1"
    exit 0
}

$files = foreach ($line in $status) {
    $code = $line.Substring(0, 2)
    $path = $line.Substring(3).Trim()
    if ($path -like '* -> *') { $path = ($path -split ' -> ')[1].Trim('"') }
    [pscustomobject]@{ Code = $code; Path = ($path -replace '\\', '/'); Category = (Get-Category -Path ($path -replace '\\', '/')) }
}

Write-Host "Сравнение с: $Base"
Write-Host "Изменённых файлов: $($files.Count)"
Write-Host ""

$groups = $files | Group-Object Category | Sort-Object Name
foreach ($group in $groups) {
    Write-Host "[$($group.Name)] $($group.Count)"
    foreach ($file in $group.Group) {
        $line = "  {0}  {1}" -f $file.Code, $file.Path
        if ($file.Category -like "шум*" -or ($file.Path -like "*.xml" -and $file.Category -ne "инфраструктура")) {
            $noise = Test-DumpNoise -Path $file.Path
            if ($noise) { $line += "   <- похоже на шум: $noise" }
        }
        Write-Host $line
    }
    Write-Host ""
}

# --- 1. Маркеры в добавленных строках .bsl ---
$bslFiles = @($files | Where-Object { $_.Path -like "*.bsl" -and $_.Code -notlike "D*" })
$markerProblems = New-Object System.Collections.ArrayList
$tags = @{}
$removedCount = 0

foreach ($file in $bslFiles) {
    $diff = Get-DiffLines -Path $file.Path -Untracked:($file.Code -eq "??")
    $removedCount += @($diff.Removed | Where-Object { $_.Text.Trim() }).Count

    $fullPath = Join-Path $Root ($file.Path -replace '/', '\')
    if (-not (Test-Path -LiteralPath $fullPath)) { continue }
    $lines = [System.IO.File]::ReadAllLines($fullPath, [System.Text.Encoding]::UTF8)

    # Диапазоны, закрытые маркерами. Стек на файл: ++ открывает, -- закрывает.
    $covered = New-Object 'bool[]' ($lines.Count + 2)
    $stack = New-Object System.Collections.ArrayList

    for ($i = 0; $i -lt $lines.Count; $i++) {
        $m = [regex]::Match($lines[$i], $MARKER_REGEX)
        if ($m.Success) {
            $sign = $m.Groups['sign'].Value
            if ($sign -eq "++") {
                [void]$stack.Add($i)
                if ($m.Groups['tag'].Success) { $tags[$m.Groups['tag'].Value] = $true }
            }
            elseif ($sign -eq "--") {
                if ($stack.Count -gt 0) {
                    $open = $stack[$stack.Count - 1]
                    $stack.RemoveAt($stack.Count - 1)
                    for ($j = $open; $j -le $i; $j++) { $covered[$j] = $true }
                }
                else {
                    [void]$markerProblems.Add("$($file.Path):$($i + 1)  закрывающий -- без открывающего ++")
                }
                if ($m.Groups['tag'].Success) {
                    [void]$markerProblems.Add("$($file.Path):$($i + 1)  в закрывающем -- указан тег (по AGENTS.md не пишется)")
                }
            }
            else {
                # +- одиночный: покрывает ровно свою строку
                $covered[$i] = $true
                if ($m.Groups['tag'].Success) { $tags[$m.Groups['tag'].Value] = $true }
            }
        }
    }

    foreach ($open in $stack) {
        [void]$markerProblems.Add("$($file.Path):$($open + 1)  открывающий ++ не закрыт --")
    }

    foreach ($added in $diff.Added) {
        $idx = $added.Number - 1
        if ($idx -lt 0 -or $idx -ge $lines.Count) { continue }
        $text = $added.Text.Trim()
        if (-not $text) { continue }
        if ($covered[$idx]) { continue }
        # Маркер добавлен в этой же правке - он сам себе покрытие.
        if ([regex]::IsMatch($text, $MARKER_REGEX)) { continue }

        [void]$markerProblems.Add("$($file.Path):$($added.Number)  строка без маркера: $text")
    }
}

Write-Host "--- Маркеры доработок ---"
if ($markerProblems.Count -eq 0) {
    Write-Host "OK: все добавленные строки .bsl внутри маркерных блоков, маркеры парные."
}
else {
    Write-Host "Замечаний: $($markerProblems.Count)"
    $shown = if ($ShowDiff) { $markerProblems.Count } else { [Math]::Min(15, $markerProblems.Count) }
    for ($i = 0; $i -lt $shown; $i++) { Write-Host "  $($markerProblems[$i])" }
    if ($shown -lt $markerProblems.Count) { Write-Host "  ... ещё $($markerProblems.Count - $shown), запустите с -ShowDiff" }
}
if ($tags.Count -gt 0) { Write-Host "Теги в правках: $(($tags.Keys | Sort-Object) -join ', ')" }
if ($removedCount -gt 0) {
    Write-Host "Удалено строк .bsl: $removedCount - по AGENTS.md код не стирают, а комментируют с маркером (проверьте глазами)."
}
Write-Host ""

# --- 2. Запрещённые конструкции ---
$forbiddenHits = New-Object System.Collections.ArrayList
foreach ($file in $bslFiles) {
    $diff = Get-DiffLines -Path $file.Path -Untracked:($file.Code -eq "??")
    foreach ($added in $diff.Added) {
        $text = $added.Text
        if ($text.TrimStart().StartsWith("//")) { continue }
        foreach ($rule in $FORBIDDEN) {
            if ([regex]::IsMatch($text, $rule.Pattern)) {
                [void]$forbiddenHits.Add("$($file.Path):$($added.Number)  $($rule.Rule): $($text.Trim())")
            }
        }
    }
}

Write-Host "--- Запрещённые конструкции в добавленных строках ---"
if ($forbiddenHits.Count -eq 0) {
    Write-Host "OK: Сообщить, СоздатьОбъект, Выполнить, Вычислить, Предупреждение не добавлены."
}
else {
    Write-Host "Найдено: $($forbiddenHits.Count)"
    $forbiddenHits | Select-Object -First 10 | ForEach-Object { Write-Host "  $_" }
}
Write-Host ""

# --- 3. Кодировка изменённых .bsl через навык 1c-files ---
$encodingScript = Join-Path $PSScriptRoot "..\..\1c-files\scripts\Check-FileEncoding.ps1"
$encodingScript = [System.IO.Path]::GetFullPath($encodingScript)
Write-Host "--- Кодировка изменённых .bsl ---"
if (-not (Test-Path -LiteralPath $encodingScript)) {
    Write-Host "Скрипт 1c-files\scripts\Check-FileEncoding.ps1 не найден, пропускаю."
}
else {
    $bad = New-Object System.Collections.ArrayList
    foreach ($file in $bslFiles) {
        $fullPath = Join-Path $Root ($file.Path -replace '/', '\')
        if (-not (Test-Path -LiteralPath $fullPath)) { continue }
        $result = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $encodingScript -Path $fullPath 2>&1
        if ($LASTEXITCODE -ne 0) { [void]$bad.Add("$($file.Path): $(($result | Where-Object { $_ }) -join '; ')") }
    }
    if ($bad.Count -eq 0) { Write-Host "OK: UTF-8 с BOM и CRLF." }
    else { $bad | ForEach-Object { Write-Host "  $_" } }
}
Write-Host ""

$problems = $markerProblems.Count + $forbiddenHits.Count
Write-Host "--- Итого ---"
if ($problems -eq 0) {
    Write-Host "Замечаний нет. Можно коммитить."
    exit 0
}
Write-Host "Замечаний: $problems. Исправьте или объясните их в сообщении коммита."
exit 1
