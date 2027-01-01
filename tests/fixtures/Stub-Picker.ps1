[CmdletBinding(PositionalBinding = $false)]
param([string]$Kind)

$ErrorActionPreference = 'Stop'
$folder = $env:HOPOVER_PICK_START
$opened = Join-Path $folder 'opened'
[IO.File]::WriteAllText("$opened.tmp", "$PID")
[IO.File]::Move("$opened.tmp", $opened)
$deadline = (Get-Date).AddSeconds(20)
while (-not (Test-Path -LiteralPath (Join-Path $folder 'release'))) {
    if ((Get-Date) -gt $deadline) { throw 'The server never released the picker.' }
    Start-Sleep -Milliseconds 50
}
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
if ($Kind -eq 'folder') { [Console]::Out.Write($folder) }
elseif (Test-Path -LiteralPath (Join-Path $folder 'renamed.7z')) {
    [Console]::Out.Write((Join-Path $folder 'renamed.7z'))
}
