# The read-only Docker commands used during a Windows scan.
[CmdletBinding(PositionalBinding = $false)]
param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Arguments)

switch ($Arguments[0]) {
    'info' { '29.10.1' }
    'volume' { 'empty'; 'cache'; ('a' * 64); 'data'; 'missing' }
    'system' {
        # PowerShell binds Docker's -v to the common Verbose switch.
        if ($Arguments[1] -ne 'df' -or -not $PSBoundParameters['Verbose']) { exit 1 }
        'data 12.34GB'
        if ($env:HOPOVER_STUB_DOCKER_SLOW) { Start-Sleep -Seconds 7 }
        'empty 0B'
        'cache 200.7kB'
        'unlisted 20GB'
    }
    default { exit 1 }
}
exit 0
