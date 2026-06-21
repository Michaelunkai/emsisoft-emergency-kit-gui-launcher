param(
    [switch]$NoElevate,
    [switch]$NoCleanup
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'Continue'

$PS5 = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
$DownloadUrl = 'https://dl.emsisoft.com/EmsisoftEmergencyKit.exe'
$GuiRoot = 'C:\EEK'
$Desktop = [Environment]::GetFolderPath('Desktop')
if ([string]::IsNullOrWhiteSpace($Desktop)) { $Desktop = $env:USERPROFILE }
$LogRoot = Join-Path $Desktop 'EmsisoftScanLogs'
$Stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$WorkRoot = Join-Path $env:TEMP ('EmsisoftEmergencyKitGui_' + [guid]::NewGuid().ToString('N'))
$Installer = Join-Path $WorkRoot 'EmsisoftEmergencyKit.exe'
$Marker = Join-Path $GuiRoot '.codex-owned-emergency-kit-gui'
$RunLog = Join-Path $LogRoot ('Emsisoft-gui-' + $Stamp + '.log')

function Write-Log([string]$Message) {
    $line = ('{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message)
    Write-Host $line
    Add-Content -LiteralPath $RunLog -Value $line -Encoding UTF8
}

function Assert-PS5Runtime {
    if (-not (Test-Path -LiteralPath $PS5)) { throw "Windows PowerShell 5 executable missing: $PS5" }
    if ($PSVersionTable.PSVersion.Major -ne 5) { throw "This script must run under Windows PowerShell 5; current=$($PSVersionTable.PSVersion)" }
}

function Test-IsAdmin {
    return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-PS5NoProfileSelfRelaunch {
    if ($env:EMSI_GUI_SCAN_PS5_NOPROFILE -eq '1') { return }
    if (-not (Test-Path -LiteralPath $PS5)) { throw "Windows PowerShell 5 executable missing: $PS5" }
    $oldMarker = $env:EMSI_GUI_SCAN_PS5_NOPROFILE
    $env:EMSI_GUI_SCAN_PS5_NOPROFILE = '1'
    $forwardArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath)
    if ($NoElevate) { $forwardArgs += '-NoElevate' }
    if ($NoCleanup) { $forwardArgs += '-NoCleanup' }
    try {
        & $PS5 @forwardArgs
        $code = if ($null -ne $global:LASTEXITCODE) { [int]$global:LASTEXITCODE } else { 0 }
    } finally {
        if ([string]::IsNullOrEmpty($oldMarker)) {
            Remove-Item Env:\EMSI_GUI_SCAN_PS5_NOPROFILE -ErrorAction SilentlyContinue
        } else {
            $env:EMSI_GUI_SCAN_PS5_NOPROFILE = $oldMarker
        }
    }
    exit $code
}

function Assert-EmsisoftSignature([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { throw "Missing file for signature check: $Path" }
    $sig = Get-AuthenticodeSignature -LiteralPath $Path
    if ($sig.Status -ne 'Valid' -or -not $sig.SignerCertificate -or $sig.SignerCertificate.Subject -notmatch 'O=Emsisoft Limited') {
        throw "Invalid Emsisoft signature: $Path status=$($sig.Status) subject=$($sig.SignerCertificate.Subject)"
    }
    Write-Log ("Verified Emsisoft signature: {0} subject={1}" -f $Path, $sig.SignerCertificate.Subject)
}

function Get-GuiRootProcess {
    if (-not (Test-Path -LiteralPath $GuiRoot)) { return @() }
    $prefix = ([IO.Path]::GetFullPath($GuiRoot).TrimEnd('\') + '\')
    return @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) })
}

function Assert-GuiRootRemovable {
    if (-not (Test-Path -LiteralPath $GuiRoot)) { return }
    $full = [IO.Path]::GetFullPath($GuiRoot).TrimEnd('\')
    if ($full -ne 'C:\EEK') { throw "Refusing unexpected Emergency Kit root: $full" }
    $live = @(Get-GuiRootProcess)
    if ($live.Count -gt 0) {
        throw ("Emergency Kit root is already in use by: {0}" -f (($live | ForEach-Object { $_.ProcessName + ':' + $_.Id }) -join ', '))
    }
    if (Test-Path -LiteralPath $Marker) { return }
    $gui = Get-ChildItem -LiteralPath $GuiRoot -Recurse -Filter 'a2emergencykit.exe' -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $gui) { throw "Existing C:\EEK is not a verified Emsisoft Emergency Kit folder; refusing to remove it." }
    Assert-EmsisoftSignature $gui.FullName
}

function Clear-GuiRoot {
    if (-not (Test-Path -LiteralPath $GuiRoot)) { return }
    Assert-GuiRootRemovable
    for ($attempt = 1; $attempt -le 8; $attempt++) {
        $live = @(Get-GuiRootProcess)
        if ($live.Count -gt 0 -and $attempt -ge 5) {
            $live | Stop-Process -Force -ErrorAction SilentlyContinue
        }
        Get-ChildItem -LiteralPath $GuiRoot -Recurse -Force -ErrorAction SilentlyContinue |
            ForEach-Object { try { $_.Attributes = 'Normal' } catch {} }
        try { (Get-Item -LiteralPath $GuiRoot -Force).Attributes = 'Normal' } catch {}
        Remove-Item -LiteralPath $GuiRoot -Recurse -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds (250 * $attempt)
        if (-not (Test-Path -LiteralPath $GuiRoot)) {
            Write-Log ("Verified GUI cleanup removed: {0}" -f $GuiRoot)
            return
        }
    }
    throw "Emergency Kit GUI cleanup failed; folder still exists: $GuiRoot"
}

function Wait-ForPath([string]$Path, [int]$TimeoutSeconds) {
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        if (Test-Path -LiteralPath $Path) { return $true }
        Start-Sleep -Milliseconds 500
    }
    return $false
}

function Find-GuiExecutable {
    if (-not (Test-Path -LiteralPath $GuiRoot)) { return $null }
    return Get-ChildItem -LiteralPath $GuiRoot -Recurse -Filter 'a2emergencykit.exe' -File -ErrorAction SilentlyContinue | Select-Object -First 1
}

function Find-CommandlineScanner {
    if (-not (Test-Path -LiteralPath $GuiRoot)) { return $null }
    return Get-ChildItem -LiteralPath $GuiRoot -Recurse -Filter 'a2cmd.exe' -File -ErrorAction SilentlyContinue | Select-Object -First 1
}

function ConvertTo-ProcessArgumentString([string[]]$ArgumentList) {
    $quoted = foreach ($arg in $ArgumentList) {
        if ($arg -notmatch '[\s"]') {
            $arg
        } else {
            '"' + (($arg -replace '\\(?=")', '\\') -replace '"', '\"') + '"'
        }
    }
    return ($quoted -join ' ')
}

function Invoke-LoggedProcess([string]$FilePath, [string[]]$ArgumentList, [string]$Label) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = ConvertTo-ProcessArgumentString $ArgumentList
    $psi.WorkingDirectory = Split-Path -Parent $FilePath
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = New-Object Diagnostics.Process
    $p.StartInfo = $psi
    Write-Log ("Starting {0}: {1} {2}" -f $Label, $FilePath, ($ArgumentList -join ' '))
    [void]$p.Start()
    while (-not $p.HasExited) {
        while (-not $p.StandardOutput.EndOfStream) { Write-Log ("[{0}] {1}" -f $Label, $p.StandardOutput.ReadLine()) }
        while (-not $p.StandardError.EndOfStream) { Write-Log ("[{0} err] {1}" -f $Label, $p.StandardError.ReadLine()) }
        Start-Sleep -Milliseconds 250
    }
    while (-not $p.StandardOutput.EndOfStream) { Write-Log ("[{0}] {1}" -f $Label, $p.StandardOutput.ReadLine()) }
    while (-not $p.StandardError.EndOfStream) { Write-Log ("[{0} err] {1}" -f $Label, $p.StandardError.ReadLine()) }
    Write-Log ("{0} finished exit={1}" -f $Label, $p.ExitCode)
    return [int]$p.ExitCode
}

function Wait-ForGuiExit {
    Write-Log 'Waiting for Emergency Kit GUI to exit before cleanup.'
    $seenAny = $false
    $quietSince = $null
    while ($true) {
        $live = @(Get-GuiRootProcess)
        if ($live.Count -gt 0) {
            $seenAny = $true
            $quietSince = $null
            Write-Progress -Activity 'Emsisoft Emergency Kit GUI is running' -Status (($live | ForEach-Object { $_.ProcessName + ':' + $_.Id }) -join ', ') -PercentComplete 50
            Start-Sleep -Seconds 2
            continue
        }
        if (-not $seenAny) { Start-Sleep -Seconds 1; return }
        if (-not $quietSince) { $quietSince = Get-Date }
        if (((Get-Date) - $quietSince).TotalSeconds -ge 5) { break }
        Start-Sleep -Milliseconds 500
    }
    Write-Progress -Activity 'Emsisoft Emergency Kit GUI is running' -Completed
    Write-Log 'Emergency Kit GUI exited.'
}

Invoke-PS5NoProfileSelfRelaunch
Assert-PS5Runtime
if (-not $NoElevate -and -not (Test-IsAdmin)) {
    $elevateArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath)
    if ($NoCleanup) { $elevateArgs += '-NoCleanup' }
    Start-Process -FilePath $PS5 -ArgumentList $elevateArgs -Verb RunAs
    exit
}

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    New-Item -ItemType Directory -Path $WorkRoot -Force | Out-Null
    New-Item -ItemType Directory -Path $LogRoot -Force | Out-Null
    Write-Log "Log: $RunLog"
    Write-Log "Downloading official Emsisoft Emergency Kit GUI: $DownloadUrl"
    (New-Object Net.WebClient).DownloadFile($DownloadUrl, $Installer)
    Assert-EmsisoftSignature $Installer

    Clear-GuiRoot
    Write-Log 'Extracting and launching the Emsisoft Emergency Kit GUI.'
    $extract = Start-Process -FilePath $Installer -ArgumentList '/s' -PassThru
    [void]$extract.WaitForExit()
    Write-Log ("Emergency Kit launcher finished exit={0}" -f $extract.ExitCode)
    if ($extract.ExitCode -ne 0) { throw "Emergency Kit extraction/launch failed exit=$($extract.ExitCode)" }
    if (-not (Wait-ForPath -Path $GuiRoot -TimeoutSeconds 180)) { throw "Emergency Kit root was not created: $GuiRoot" }

    $gui = Find-GuiExecutable
    if (-not $gui) { throw "a2emergencykit.exe missing after extraction" }
    Assert-EmsisoftSignature $gui.FullName
    New-Item -ItemType File -Path $Marker -Force | Out-Null

    $cmd = Find-CommandlineScanner
    if ($cmd) {
        Assert-EmsisoftSignature $cmd.FullName
        $updateExit = Invoke-LoggedProcess -FilePath $cmd.FullName -ArgumentList @('/u') -Label 'update'
        if ($updateExit -ne 0) { Write-Log ("Emergency Kit commandline update returned exit={0}; GUI may still offer update controls." -f $updateExit) }
    }

    $live = @(Get-GuiRootProcess | Where-Object { $_.ProcessName -ieq 'a2emergencykit' })
    if ($live.Count -eq 0) {
        Write-Log ("Launching verified GUI executable: {0}" -f $gui.FullName)
        [void](Start-Process -FilePath $gui.FullName -WorkingDirectory (Split-Path -Parent $gui.FullName) -PassThru)
    } else {
        Write-Log ("Verified GUI is already running: {0}" -f (($live | ForEach-Object { $_.Id }) -join ', '))
    }

    Wait-ForGuiExit
} finally {
    if (-not $NoCleanup) {
        if (Test-Path -LiteralPath $GuiRoot) { Clear-GuiRoot }
        $desktopLinks = @(Get-ChildItem -LiteralPath $Desktop -Filter '*Emsisoft*Emergency*Kit*.lnk' -File -ErrorAction SilentlyContinue)
        foreach ($link in $desktopLinks) { Remove-Item -LiteralPath $link.FullName -Force -ErrorAction SilentlyContinue }
    }
    if (Test-Path -LiteralPath $WorkRoot) { Remove-Item -LiteralPath $WorkRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
