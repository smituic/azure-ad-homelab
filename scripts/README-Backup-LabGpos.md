# Backup-LabGpos.ps1

Backs up every Group Policy Object in the domain and saves an HTML report of each one, into a new timestamped folder. Supports `-WhatIf`.

Built for the `homelab.local` domain in this repo. Tested on Windows Server 2022 with Windows PowerShell 5.1.

## What it does

For each GPO (optionally filtered by `-Name`) the script runs `Backup-GPO` and `Get-GPOReport -ReportType Html`:

```
<BackupRoot>\<yyyy-MM-dd_HHmmss>\
    Backups\               GPO backups, restorable with Restore-GPO
    Reports\               one HTML report per GPO
    backup-summary.csv     one row per GPO
```

- **Every run gets its own folder.** If the timestamp already exists, `_1`, `_2` and so on is added, so earlier backups are never overwritten or mixed.
- **One object per GPO** is output: `GpoName`, `GpoId`, `BackupId`, `BackupPath`, `ReportPath`, `Action`, `Message`.
- `Action` is `BackedUp`, `WouldBackUp` (under `-WhatIf`) or `Failed`. One failing GPO does not stop the others.
- **`-WhatIf`** creates no folders and writes no files.
- Characters that are not allowed in file names (`\ / : * ? " < > |`) are replaced with `_` in report file names, and a short piece of the GPO ID is added so names stay unique.

## Requirements

- The `GroupPolicy` module (the Group Policy Management feature). If it is missing: `Install-WindowsFeature GPMC`.
- Run as an account that can read GPOs (a domain admin in the lab).
- Windows PowerShell 5.1 or later.

## Usage

```powershell
# Dry run: shows which GPOs would be backed up, writes nothing
.\Backup-LabGpos.ps1 -WhatIf

# Back up every GPO under C:\GpoBackups
.\Backup-LabGpos.ps1 -BackupRoot C:\GpoBackups -Verbose

# Only GPOs whose name starts with Default
.\Backup-LabGpos.ps1 -Name 'Default*'
```

| Parameter     | Description                           | Default                            |
| ------------- | ------------------------------------- | ---------------------------------- |
| `-BackupRoot` | Parent folder for the dated folders   | `GpoBackups` in the current folder |
| `-Name`       | Wildcard filter on GPO display name   | `*` (all)                          |
| `-WhatIf`     | Show what would happen, write nothing | off                                |

## Restoring a GPO

```powershell
Restore-GPO -Name "Default Domain Policy" -Path "<BackupRoot>\<timestamp>\Backups"
```

Restoring brings back the settings of the backed-up GPO. It does not restore which OUs the GPO is linked to.

<!-- TODO: add your screenshots -->

![WhatIf run](screenshots/backup-gpos-1-whatif.png)
![Real run](screenshots/backup-gpos-2-run.png)
![Folder with HTML reports](screenshots/backup-gpos-3-folder.png)

## Known limits

- Backups do not include GPO links (see above), WMI filters' links or security-group membership outside the GPO.
- There is no retention: old dated folders are never deleted.
- The backups and reports sit on the same machine as the DC unless `-BackupRoot` points elsewhere. Copy them off-box if they matter.
