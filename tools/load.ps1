# Load XML sources into the infobase configuration.
# Runs 1cv8.exe DESIGNER /LoadConfigFromFiles, optionally followed by /UpdateDBCfg.
#
# Usage:
#   .\tools\load.ps1              # load into the main configuration only
#   .\tools\load.ps1 -UpdateDb    # load and apply to the database configuration
#   .\tools\load.ps1 -Extension "MyExtension" -UpdateDb
#
# Always run .\tools\check.ps1 first.

[CmdletBinding()]
param(
    [string]$BasePath,
    [string]$ServerBase,
    [string]$V8Path,
    [string]$SrcPath,
    [string]$User,
    [string]$Password,
    [string]$Extension,
    [switch]$UpdateDb
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "settings.ps1")

if ($BasePath)   { $Settings.BasePath   = $BasePath }
if ($ServerBase) { $Settings.ServerBase = $ServerBase }
if ($V8Path)     { $Settings.V8Path     = $V8Path }
if ($SrcPath)    { $Settings.SrcPath    = $SrcPath }
if ($User)       { $Settings.User       = $User }
if ($Password)   { $Settings.Password   = $Password }
if ($Extension)  { $Settings.Extension  = $Extension }

if (-not (Test-Path $Settings.V8Path)) {
    throw "1cv8.exe not found: $($Settings.V8Path). Fix V8Path in tools\settings.ps1"
}
if (-not (Test-Path $Settings.SrcPath)) {
    throw "Sources not found: $($Settings.SrcPath). Run tools\dump.ps1 first"
}
if (-not $Settings.ServerBase -and -not (Test-Path $Settings.BasePath)) {
    throw "Infobase not found: $($Settings.BasePath). Fix BasePath in tools\settings.ps1"
}

$logPath = New-LogPath $Settings "load.log"

$v8Args = @("DESIGNER")
$v8Args += Get-ConnectionArgs $Settings
$v8Args += @(
    "/LoadConfigFromFiles$($Settings.SrcPath)",
    "-Format", "Hierarchical",
    "-UpdateConfigDumpInfo"
)
if ($Settings.Extension) { $v8Args += @("-Extension", $Settings.Extension) }

if ($UpdateDb) {
    if ($Settings.Extension) {
        $v8Args += @("/UpdateCfg", "-Extension", $Settings.Extension, "-Dynamic+")
    }
    else {
        $v8Args += @("/UpdateDBCfg", "-Dynamic+")
    }
}
$v8Args += @("/DisableStartupMessages", "/Out$logPath")

Write-Host "Loading configuration from $($Settings.SrcPath) ..." -ForegroundColor Yellow

# 1cv8.exe is a GUI application: "& $exe" does not wait and leaves $LASTEXITCODE empty,
# so the exit code has to come from Start-Process.
$process = Start-Process -FilePath $Settings.V8Path -ArgumentList $v8Args -Wait -PassThru -WindowStyle Hidden
$code = $process.ExitCode

Show-Log $logPath

if ($code -ne 0) {
    throw "Load failed (exit code $code). Log: $logPath"
}
Write-Host "OK" -ForegroundColor Green
