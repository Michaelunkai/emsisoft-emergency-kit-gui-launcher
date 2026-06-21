# Emsisoft Emergency Kit GUI Launcher

Reusable Windows PowerShell 5 launcher for the official Emsisoft Emergency Kit GUI.

## Purpose

This project packages a verified GUI version of the Emsisoft anti-malware workflow. It downloads the official Emergency Kit installer, verifies the Emsisoft Authenticode publisher signature, extracts the portable GUI, launches the signed `a2emergencykit.exe`, waits for the GUI to close, and then removes the portable `C:\EEK` folder that it owns.

The command-line deep-scan script from the original Codex workspace remains separate. This project is specifically for the third-party antimalware GUI path.

## Run

Open Windows PowerShell 5 and run:

```powershell
C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Invoke-EmsisoftEmergencyKitGui.ps1
```

## Behavior

- Uses real Windows PowerShell 5: `C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe`.
- Relaunches itself with `-NoProfile` when needed.
- Self-elevates with UAC unless `-NoElevate` is supplied.
- Downloads `https://dl.emsisoft.com/EmsisoftEmergencyKit.exe`.
- Verifies `O=Emsisoft Limited` Authenticode signature before using the installer and extracted executables.
- Uses `C:\EEK` for the portable Emergency Kit GUI root.
- Launches the signed `a2emergencykit.exe` GUI.
- Waits until the GUI exits before cleanup.
- Removes only the verified owned Emergency Kit GUI folder after exit, unless `-NoCleanup` is supplied.
- Writes logs under `C:\Users\micha\Desktop\EmsisoftScanLogs`.

## Safety Notes

- The script does not touch `C:\EmsisoftCmd`, so it will not interrupt the separate command-line scanner workflow.
- If an existing `C:\EEK` folder is not recognizable as Emsisoft Emergency Kit, the script refuses to remove it.
- If `C:\EEK` is already in use by a live Emergency Kit process, the script fails instead of deleting active files.
- The GUI itself controls scan/remediation choices after it opens.

## Verification

Run the static verifier:

```powershell
C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-Static.ps1
```

The verifier checks PowerShell 5 parsing and important static invariants without downloading or launching the GUI.
