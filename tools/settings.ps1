# Shared settings for the 1C helper scripts.
# Edit the defaults below, or override them with script parameters.
# All paths are plain data, so Cyrillic paths are fine.

$RepoRoot = Split-Path $PSScriptRoot -Parent

$Settings = @{
    # 1C:Enterprise executable (any installed 8.3 build works).
    V8Path = "C:\Program Files (x86)\1cv8\8.3.27.1606\bin\1cv8.exe"

    # File infobase: folder containing 1Cv8.1CD.
    # For a client-server base leave this empty and set ServerBase instead.
    # NOTE: this file must stay UTF-8 with BOM, otherwise PowerShell 5.1
    # reads the Cyrillic path below as ANSI and the path breaks.
    BasePath = "D:\BASES\МГПУ\conf"

    # Client-server base, e.g. "srv-1c\MyBase". Used when BasePath is empty.
    ServerBase = ""

    # XML dump folder (repository sources).
    SrcPath = Join-Path $RepoRoot "src"

    # Logs folder.
    OutPath = Join-Path $RepoRoot "out"

    # Credentials, only if the base requires them.
    User = ""
    Password = ""

    # Extension name for dump/load of an extension (empty = main configuration).
    Extension = ""
}

function Get-ConnectionArgs {
    param($S)

    $result = @()
    if ($S.ServerBase) {
        $result += "/S$($S.ServerBase)"
    }
    else {
        $result += "/F$($S.BasePath)"
    }
    if ($S.User) { $result += "/N$($S.User)" }
    if ($S.Password) { $result += "/P$($S.Password)" }
    return $result
}

function New-LogPath {
    param($S, [string]$Name)

    New-Item -ItemType Directory -Force -Path $S.OutPath | Out-Null
    return (Join-Path $S.OutPath $Name)
}

function Show-Log {
    param([string]$Path)

    if (Test-Path $Path) {
        Get-Content $Path | ForEach-Object { Write-Host $_ }
    }
}
