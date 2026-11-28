<#
    Show-RestorePlan.ps1
    Opens a page in your browser for looking through what was exported and
    choosing what Restore.ps1 puts back. Your choices are saved to
    restore-plan.json in the data folder; commit it so the new PC uses them.

        powershell -ExecutionPolicy Bypass -File .\Show-RestorePlan.ps1
        powershell -ExecutionPolicy Bypass -File .\Show-RestorePlan.ps1 -Port 8800 -NoBrowser

    The page is served on http://localhost only, and every request has to carry
    a token that changes each run, so other sites in the browser can't use it.
    Stop it with the Quit button on the page or Ctrl+C here.

    Works in Windows PowerShell 5.1 (a fresh install) and PowerShell 7.
#>

[CmdletBinding(PositionalBinding = $false)]
param(
    [int]$Port = 8765,
    # Data folder (default: $env:HOPOVER_DATA, else .\data).
    [string]$DataDir,
    # Defaults: migrationRoot and devRoot from the Options.
    [string]$MigrationRoot,
    [string]$DevRoot,
    [switch]$NoBrowser
)

$ErrorActionPreference = 'Stop'
$scriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$scriptDir = $scriptDir.TrimEnd('\')
. (Join-Path $scriptDir 'lib\Common.ps1')
. (Join-Path $scriptDir 'lib\Server.ps1')
. (Join-Path $scriptDir 'lib\Plan.ps1')
$DataDir  = Resolve-DataDir $DataDir
$Config   = Get-Options $DataDir
if (-not $MigrationRoot) { $MigrationRoot = Expand-ConfigPath $Config.migrationRoot }
if (-not $MigrationRoot) { $MigrationRoot = '(migrationRoot not set in the Options)' }
if (-not $DevRoot) { $DevRoot = Expand-ConfigPath $Config.devRoot }
$PlanPath = Join-Path $DataDir 'restore-plan.json'
$PagePath = Join-Path $scriptDir 'ui\index.html'
$Token    = [guid]::NewGuid().ToString('N')

if (-not (Test-Path -LiteralPath $PagePath)) { throw "Missing $PagePath." }

# What Restore.ps1 would put back, grouped the way the plan file skips it (lib\Plan.ps1).
$Source = @{ DataDir = $DataDir; MigrationRoot = $MigrationRoot; DevRoot = $DevRoot; PlanPath = $PlanPath; Config = $Config }

# ---------------------------------------------------------------------------
# HTTP (lib\Server.ps1)
# ---------------------------------------------------------------------------
$script:Running = $true

function Invoke-Request($Ctx) {
    $req = $Ctx.Request
    $path = $req.Url.AbsolutePath

    if ($path -eq '/' -and $req.HttpMethod -eq 'GET') { Send-Page $Ctx $PagePath $Token 'plan'; return }
    if (-not $path.StartsWith('/api/')) { Send-Text $Ctx 404 'text/plain' 'Not found'; return }
    if (-not (Test-RequestToken $Ctx $Token)) { Send-Text $Ctx 403 'text/plain' 'Forbidden'; return }

    # The catalog, file views, saving the plan, groups and the dry run (lib\Plan.ps1).
    $text = if ($req.HttpMethod -eq 'POST') { Read-Body $Ctx } else { '' }
    if (Invoke-PlanRequest $Ctx $req.HttpMethod $path $text $Source) { return }

    switch ($path) {
        '/api/quit' {
            if ($req.HttpMethod -ne 'POST') { Send-Text $Ctx 405 'text/plain' 'POST only'; return }
            Send-Json $Ctx @{ ok = $true }
            $script:Running = $false
        }
        default { Send-Text $Ctx 404 'text/plain' 'Not found' }
    }
}

# ---------------------------------------------------------------------------
# Run
# ---------------------------------------------------------------------------
$server = Start-LocalListener $Port
$url = "http://localhost:$($server.Port)/"
Write-Host "Restore plan: $url" -ForegroundColor Cyan
Write-Host 'Stop with the Quit button on the page, or Ctrl+C here.'
if (-not $NoBrowser) { Start-Process $url }
Invoke-LocalServer $server.Listener { param($ctx) Invoke-Request $ctx } { $script:Running }
