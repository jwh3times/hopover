# The read-only Docker commands used during a Windows scan.
# Like Stub-Netsh, take literal CLI arguments. CmdletBinding would consume Docker's -v.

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
