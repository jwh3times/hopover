# Stands in for Docker's client: the questions Hopover asks it, and nothing that changes a volume.
#
# HOPOVER_STUB_DOCKER_LOG names a file that gets a line for each call: its process ID and arguments.
# HOPOVER_STUB_DOCKER_HANGS names the command ('info', 'volume') that gets no answer for a minute,
# as from a Docker Desktop that is open with its engine stuck. The minute only bounds a failing test.
# No param(), which would take Docker's own flags (-v) for parameters.

if ($env:HOPOVER_STUB_DOCKER_LOG) { [IO.File]::AppendAllText($env:HOPOVER_STUB_DOCKER_LOG, "$PID $($args -join ' ')`n") }
if ($env:HOPOVER_STUB_DOCKER_HANGS -and $env:HOPOVER_STUB_DOCKER_HANGS -eq $args[0]) { Start-Sleep -Seconds 60 }

switch ($args[0]) {
    'info' { '29.10.1' }
    'volume' { 'empty'; 'cache'; ('a' * 64); 'data'; 'missing' }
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
