<#
    Test-HopoverSh.ps1
    Pastes the one line, bash hopover.sh, inside throwaway Docker containers, one per distro, as a
    desktop's normal user would (#31): a user whose sudo asks for a password, in a terminal. In each
    one linux/tests/check-hopover-sh.sh checks that hopover.sh installs python3, curl and 7-Zip,
    asks for the sudo password once and keeps it alive, opens the page with xdg-open, that the page
    finds the Backup in Downloads and restores it (installing git with sudo, without asking again),
    and that closing the terminal ends it all. Needs Docker Desktop and the network.

        powershell -File linux\tests\Test-HopoverSh.ps1
        powershell -File linux\tests\Test-HopoverSh.ps1 -Images ubuntu:22.04,debian:latest

    The Backup is a small fixture made here with the Backup module (lib\Backup.ps1): git in its app
    list and a git config. Logs go to -OutDir (default: %TEMP%\hopover-sh-tests).
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [string[]]$Images = @('ubuntu:latest', 'fedora:latest', 'archlinux:latest'),
    [string]$OutDir = (Join-Path $env:TEMP 'hopover-sh-tests')
)

$ErrorActionPreference = 'Continue'
$tool = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $tool 'lib\Common.ps1')
. (Join-Path $tool 'lib\Backup.ps1')
$Images = Split-List $Images
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

docker info --format '{{.ServerVersion}}' 2>$null | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Docker is not running. Start Docker Desktop first.' }

# The fixture Backup: git (a distro package everywhere) and a git config, made fresh each run.
$fixture = Join-Path $OutDir 'fixture'
$staging = Join-Path $fixture 'staging'
$backupDir = Join-Path $fixture 'backup'
Remove-Item -LiteralPath $fixture -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path (Join-Path $staging 'data\settings\dev'), (Join-Path $staging 'extras'), $backupDir -Force | Out-Null
$winget = @{ Sources = @(@{ Packages = @(@{ PackageIdentifier = 'Git.Git' }) }) }
[IO.File]::WriteAllText((Join-Path $staging 'data\winget-packages.json'), (ConvertTo-Json $winget -Depth 5), $Utf8)
[IO.File]::WriteAllText((Join-Path $staging 'data\settings\dev\gitconfig'), "[user]`n`tname = Fixture User`n", $Utf8)
[IO.File]::WriteAllText((Join-Path $staging 'extras\manifest.json'), '{ "Items": [] }', $Utf8)
$plain = 'fixture password'
$password = (New-Object System.Net.NetworkCredential('', $plain)).SecurePassword
$made = New-Backup -Source $staging -Destination $backupDir -Name 'Fixture PC' -Password $password -Captured @('catalog', 'settings')
Write-Host "Fixture Backup: $($made.Path)" -ForegroundColor Cyan

$results = @()
foreach ($img in $Images) {
    $tag = ($img -replace '[^A-Za-z0-9]+', '-').Trim('-')
    $log = Join-Path $OutDir "$tag.log"
    Write-Host "== $img" -ForegroundColor Cyan
    $t0 = Get-Date
    $env:HOPOVER_TEST_PASSWORD = $plain
    try {
        & docker run --rm -e HOPOVER_TEST_PASSWORD -e TERM=dumb -v "${tool}:/tool:ro" -v "${backupDir}:/backup:ro" $img bash /tool/linux/tests/check-hopover-sh.sh *> $log
        $code = $LASTEXITCODE
    } finally { Remove-Item Env:\HOPOVER_TEST_PASSWORD -ErrorAction SilentlyContinue }
    $secs = [math]::Round(((Get-Date) - $t0).TotalSeconds)
    $passed = @(Select-String -LiteralPath $log -Pattern '^PASS: ').Count
    $failed = @(Select-String -LiteralPath $log -Pattern '^FAIL: ' | ForEach-Object { $_.Line })
    Write-Host "  exit $code in $secs s; $passed passed, $($failed.Count) failed"
    foreach ($f in $failed) { Write-Host "  $f" -ForegroundColor Red }
    $results += [pscustomobject]@{ Image = $img; Exit = $code; Seconds = $secs; Passed = $passed; Failed = $failed.Count; Log = $log }
}
$results | Format-Table Image, Exit, Seconds, Passed, Failed -AutoSize | Out-String | Write-Host
Write-Host "Logs: $OutDir"
if (@($results | Where-Object { $_.Exit -ne 0 }).Count) { exit 1 }
