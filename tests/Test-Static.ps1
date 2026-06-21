$ErrorActionPreference = 'Stop'

$ProjectRoot = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
$ScriptPath = Join-Path $ProjectRoot 'Invoke-EmsisoftEmergencyKitGui.ps1'
$PS5 = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'

if (-not (Test-Path -LiteralPath $PS5)) {
    throw "Missing Windows PowerShell 5 executable: $PS5"
}

if ($PSVersionTable.PSVersion.Major -ne 5) {
    throw "Test must run in Windows PowerShell 5; current=$($PSVersionTable.PSVersion)"
}

if (-not (Test-Path -LiteralPath $ScriptPath)) {
    throw "Missing launcher script: $ScriptPath"
}

$text = [IO.File]::ReadAllText($ScriptPath)
$errors = $null
[void][System.Management.Automation.PSParser]::Tokenize($text, [ref]$errors)
if ($errors) {
    $errors | Format-List * | Out-String | Write-Host
    throw "PowerShell parser errors found in $ScriptPath"
}

$required = @(
    'https://dl.emsisoft.com/EmsisoftEmergencyKit.exe',
    'O=Emsisoft Limited',
    'C:\EEK',
    'a2emergencykit.exe',
    'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe',
    '-NoProfile',
    '-Verb RunAs',
    'Clear-GuiRoot',
    'Wait-ForGuiExit',
    'Get-AuthenticodeSignature'
)

foreach ($needle in $required) {
    if ($text -notlike ('*' + $needle + '*')) {
        throw "Missing required invariant text: $needle"
    }
}

if ($text -like '*C:\EmsisoftCmd*') {
    throw 'GUI launcher must not touch C:\EmsisoftCmd.'
}

if ($text -notmatch 'Start-Process\s+-FilePath\s+\$gui\.FullName') {
    throw 'GUI launch Start-Process call was not found.'
}

Write-Host 'STATIC_TEST_PASS'
