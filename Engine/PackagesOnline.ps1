#requires -Version 5.1
# OPTIONAL online check for ONE package. Only runs when the user clicks "Check online" and confirms.
# It sends nothing but the package name (to pypi.org or registry.npmjs.org) and installs nothing.
# Kept apart from Packages.ps1 so the inventory itself never touches the network. ASCII-only.

function Get-PackageOnlineUrl([string]$Ecosystem, [string]$Name) {
    if ($Name -notmatch '^@?[A-Za-z0-9][A-Za-z0-9._/-]{0,213}$' -or $Name.Contains('..')) { throw 'This package name has unusual characters, so it was not looked up.' }
    switch ($Ecosystem) {
        'Python' { return ('https://pypi.org/pypi/' + [Uri]::EscapeDataString($Name) + '/json') }
        'Node'   { return ('https://registry.npmjs.org/' + $Name.Replace('/', '%2F') + '/latest') }
        default  { throw ('Online check is only available for Python and Node packages, not ' + $Ecosystem + '.') }
    }
}

# Fetch is injectable: { param($Url) ... } returns the parsed JSON object. Default uses the web.
function Get-LatestPackageVersion([string]$Ecosystem, [string]$Name, [scriptblock]$Fetch) {
    $url = Get-PackageOnlineUrl $Ecosystem $Name
    if (-not $Fetch) {
        $Fetch = {
            param($Url)
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            Invoke-RestMethod -Uri $Url -TimeoutSec 10 -UseBasicParsing -Headers @{ Accept = 'application/json' }
        }
    }
    $j = & $Fetch $url
    if ($Ecosystem -eq 'Python') { if ($j.PSObject.Properties['info'] -and $j.info.PSObject.Properties['version']) { return [string]$j.info.version } }
    elseif ($j.PSObject.Properties['version']) { return [string]$j.version }
    throw 'The answer did not contain a version.'
}
