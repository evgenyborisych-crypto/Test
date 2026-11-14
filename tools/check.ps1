# Check modules of the infobase configuration.
# Runs 1cv8.exe DESIGNER /CheckModules and prints the log.
#
# Usage:
#   .\tools\check.ps1
#   .\tools\check.ps1 -BasePath "D:\Bases\Other"

[CmdletBinding()]
param(
    [string]$BasePath,
    [string]$ServerBase,
    [string]$V8Path,
    [string]$User,
    [string]$Password,
    [switch]$ExtendedModulesCheck
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "settings.ps1")

if ($BasePath)   { $Settings.BasePath   = $BasePath }
if ($ServerBase) { $Settings.ServerBase = $ServerBase }
if ($V8Path)     { $Settings.V8Path     = $V8Path }
if ($User)       { $Settings.User       = $User }
if ($Password)   { $Settings.Password   = $Password }

if (-not (Test-Path $Settings.V8Path)) {
    throw "1cv8.exe not found: $($Settings.V8Path). Fix V8Path in tools\settings.ps1"
}
if (-not $Settings.ServerBase -and -not (Test-Path $Settings.BasePath)) {
    throw "Infobase not found: $($Settings.BasePath). Fix BasePath in tools\settings.ps1"
}

$logPath = New-LogPath $Settings "check.log"

$v8Args = @("DESIGNER")
$v8Args += Get-ConnectionArgs $Settings
$v8Args += @(
    "/CheckModules",
    "-ThinClient",
    "-WebClient",
    "-Server",
    "-ExternalConnection"
)
if ($ExtendedModulesCheck) { $v8Args += "-ExtendedModulesCheck" }
$v8Args += @("/DisableStartupMessages", "/Out$logPath")

Write-Host "Checking modules..." -ForegroundColor Cyan

# 1cv8.exe is a GUI application: "& $exe" does not wait and leaves $LASTEXITCODE empty,
# so the exit code has to come from Start-Process.
$process = Start-Process -FilePath $Settings.V8Path -ArgumentList $v8Args -Wait -PassThru -WindowStyle Hidden
$code = $process.ExitCode

Show-Log $logPath

if ($code -ne 0) {
    throw "Check failed (exit code $code). Log: $logPath"
}
Write-Host "OK" -ForegroundColor Green
