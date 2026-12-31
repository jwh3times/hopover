# A stand-in for netsh's Wi-Fi commands, which Backup-Extras.ps1 and the Wi-Fi functions in
# lib\Common.ps1 take through -Netsh. The "PC's" saved networks are the profile files in the folder
# $env:HOPOVER_STUB_NETSH names, keys in clear text. It answers:
#
#     wlan export profile folder=<dir> [key=clear]   copies each profile there, its key protected
#                                                    unless key=clear, as netsh does, and logs
#                                                    "export" or "export key=clear", then exits
#                                                    with HOPOVER_STUB_NETSH_EXPORT (default 0)
#     wlan show profile name=<name>                  exit 0 when the PC has that network, else 1
#     wlan add profile filename=<file> user=<who>    adds the profile, and logs "add <name> <who>"
#                                                    to $env:HOPOVER_STUB_NETSH_LOG; exit 1 for a
#                                                    name in $env:HOPOVER_STUB_NETSH_FAIL
#
# Anything else exits 1. It takes netsh's own words, unbound, so it has no param() block and no
# [CmdletBinding()]: binding would turn "name=..." and the rest into parameters netsh doesn't have.

$store = $env:HOPOVER_STUB_NETSH
$named = @{}
foreach ($a in $args) { if ([string]$a -match '^([a-z]+)=(.*)$') { $named[$Matches[1]] = $Matches[2] } }
$words = @($args | Where-Object { [string]$_ -notmatch '=' }) -join ' '

function Get-ProfileName([string]$Path) {
    $x = New-Object System.Xml.XmlDocument
    $x.Load($Path)
    $x.DocumentElement['name'].InnerText
}

switch ($words) {
    'wlan export profile' {
        if ($env:HOPOVER_STUB_NETSH_LOG) { Add-Content -LiteralPath $env:HOPOVER_STUB_NETSH_LOG -Value "export$(if ($named['key']) { " key=$($named['key'])" })" }
        foreach ($f in @(Get-ChildItem -LiteralPath $store -Filter *.xml -File)) {
            $text = [IO.File]::ReadAllText($f.FullName)
            if ($named['key'] -ne 'clear') {
                $text = $text -replace '<protected>false</protected>(\s*)<keyMaterial>[^<]*</keyMaterial>', '<protected>true</protected>$1<keyMaterial>01000000D08C9DDF0115D1118C7A00C04FC297EB</keyMaterial>'
            }
            [IO.File]::WriteAllText((Join-Path $named['folder'] "Wi-Fi-$($f.Name)"), $text)
        }
        exit ([int]$env:HOPOVER_STUB_NETSH_EXPORT)
    }
    'wlan show profile' {
        foreach ($f in @(Get-ChildItem -LiteralPath $store -Filter *.xml -File)) { if ((Get-ProfileName $f.FullName) -eq $named['name']) { exit 0 } }
        exit 1
    }
    'wlan add profile' {
        $name = Get-ProfileName $named['filename']
        if (@($env:HOPOVER_STUB_NETSH_FAIL -split ',') -contains $name) { exit 1 }
        Copy-Item -LiteralPath $named['filename'] -Destination (Join-Path $store "added-$([guid]::NewGuid().ToString('N')).xml")
        Add-Content -LiteralPath $env:HOPOVER_STUB_NETSH_LOG -Value "add $name $($named['user'])"
        exit 0
    }
}
exit 1
