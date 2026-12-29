# Stands in for Docker's client: the questions Hopover asks it, and nothing that changes a volume.
#
# HOPOVER_STUB_DOCKER_LOG names a file that gets a line for each call: its process ID and arguments.
# HOPOVER_STUB_DOCKER_HANGS names the command ('info', 'volume') that gets no answer for a minute,
# as from a Docker Desktop that is open with its engine stuck. The minute only bounds a failing test.
# No param(), which would take Docker's own flags (-v) for parameters.

if ($env:HOPOVER_STUB_DOCKER_LOG) { [IO.File]::AppendAllText($env:HOPOVER_STUB_DOCKER_LOG, "$PID $($args -join ' ')`n") }
$state = "$env:HOPOVER_STUB_DOCKER_LOG.owner"
$mode = $env:HOPOVER_STUB_DOCKER_HANGS
if ($mode -eq 'transfer' -and $args[0] -eq 'info' -and [IO.File]::ReadAllText($env:HOPOVER_STUB_DOCKER_LOG).Contains(' run ')) { exit 1 }
if ($env:HOPOVER_STUB_DOCKER_HANGS -and $env:HOPOVER_STUB_DOCKER_HANGS -eq $args[0]) { Start-Sleep -Seconds 60 }

switch ($args[0]) {
    'info' { '29.10.1' }
    'volume' {
        switch ($args[1]) {
            'create' {
                if ($mode -eq 'create') {
                    Start-Sleep -Seconds 10
                    [IO.File]::AppendAllText($env:HOPOVER_STUB_DOCKER_LOG, "late create`n")
                    exit 1
                }
                if ($args -notcontains '--label') { exit 1 }
                [IO.File]::WriteAllText($state, ($args[3] -replace '^hopover_restore=', ''))
            }
            'inspect' { if (Test-Path -LiteralPath $state) { [IO.File]::ReadAllText($state) } else { exit 1 } }
            'rm' { if (Test-Path -LiteralPath $state) { Remove-Item -LiteralPath $state } }
            default {
                if ($mode -eq 'transfer') { 'data' }
                else { 'empty'; 'cache'; ('a' * 64); 'data'; 'missing' }
            }
        }
    }
    'run' {
        if ($mode -eq 'transfer') { Start-Sleep -Seconds 15; exit 1 }
        if ($mode -eq 'working') { Start-Sleep -Seconds 5; exit 0 }
        # A tar that wrote part of its output before failing.
        $mount = $args | Where-Object { $_ -like '*:/backup' }
        $file = $args | Where-Object { $_ -like '/backup/*' }
        if (-not $mount -or -not $file) { exit 1 }
        $target = Join-Path ($mount -replace ':/backup$', '') ($file -replace '^/backup/', '')
        [IO.File]::WriteAllText($target, 'partial')
        exit 1
    }
    'system' {
        if ($args[1] -ne 'df' -or $args -notcontains '-v') { exit 1 }
        'data 12.34GB'
        if ($env:HOPOVER_STUB_DOCKER_SLOW) { Start-Sleep -Seconds 7 }
        'empty 0B'
        'cache 200.7kB'
        'unlisted 20GB'
    }
    default { exit 1 }
}
exit 0
