# Dump the infobase configuration to XML sources (Configurator format).
# Runs 1cv8.exe DESIGNER /DumpConfigToFiles.
#
# Usage:
#   .\tools\dump.ps1
#   .\tools\dump.ps1 -Extension "MyExtension"
#   .\tools\dump.ps1 -SrcPath "D:\OpenCode\Test\src"

[CmdletBinding()]
param(
    [string]$BasePath,
    [string]$ServerBase,
    [string]$V8Path,
    [string]$SrcPath,
    [string]$User,
    [string]$Password,
    [string]$Extension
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
if (-not $Settings.ServerBase -and -not (Test-Path $Settings.BasePath)) {
    throw "Infobase not found: $($Settings.BasePath). Fix BasePath in tools\settings.ps1"
}

New-Item -ItemType Directory -Force -Path $Settings.SrcPath | Out-Null
$logPath = New-LogPath $Settings "dump.log"

$v8Args = @("DESIGNER")
$v8Args += Get-ConnectionArgs $Settings
$v8Args += @(
    "/DumpConfigToFiles$($Settings.SrcPath)",
    "-Format", "Hierarchical",
    "-UpdateConfigDumpInfo"
)
if ($Settings.Extension) { $v8Args += @("-Extension", $Settings.Extension) }
$v8Args += @("/DisableStartupMessages", "/Out$logPath")

Write-Host "Dumping configuration to $($Settings.SrcPath) ..." -ForegroundColor Cyan

# 1cv8.exe is a GUI application: "& $exe" does not wait and leaves $LASTEXITCODE empty,
# so the exit code has to come from Start-Process.
$process = Start-Process -FilePath $Settings.V8Path -ArgumentList $v8Args -Wait -PassThru -WindowStyle Hidden
$code = $process.ExitCode

Show-Log $logPath

if ($code -ne 0) {
    throw "Dump failed (exit code $code). Log: $logPath"
}
Write-Host "OK" -ForegroundColor Green
