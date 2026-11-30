# A stand-in for restarting Windows, in the page API tests: Hopover.ps1 runs it (-RestartScript)
# where it would restart the PC. It leaves restarted.txt in the user's Hopover folder, and nothing
# else.

[CmdletBinding(PositionalBinding = $false)]
param()

$dir = Join-Path $env:LOCALAPPDATA 'Hopover'
New-Item -ItemType Directory -Path $dir -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $dir 'restarted.txt'), (Get-Date).ToUniversalTime().ToString('o'))
