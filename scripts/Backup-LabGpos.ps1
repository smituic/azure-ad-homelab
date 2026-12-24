<#
.SYNOPSIS
Backs up every Group Policy Object in the domain and saves an HTML report of each one.

.DESCRIPTION
For each GPO (optionally filtered by -Name) the script runs Backup-GPO and Get-GPOReport
(HTML) into a new timestamped folder:

  <BackupRoot>\<yyyy-MM-dd_HHmmss>\Backups\   GPO backups, restorable with Restore-GPO
  <BackupRoot>\<yyyy-MM-dd_HHmmss>\Reports\   one HTML report per GPO
  <BackupRoot>\<yyyy-MM-dd_HHmmss>\backup-summary.csv

Every run gets its own folder, so re-running never overwrites or mixes earlier backups.
Outputs one object per GPO (GpoName, GpoId, BackupId, BackupPath, ReportPath, Action, Message).
Action is BackedUp, WouldBackUp (-WhatIf) or Failed. One failing GPO does not stop the others.
Supports -WhatIf: nothing is created or written.

.PARAMETER BackupRoot
Parent folder for the dated backup folders. Defaults to a GpoBackups folder in the current folder.

.PARAMETER Name
Only back up GPOs whose display name matches this wildcard. Default is * (all GPOs).

.EXAMPLE
.\Backup-LabGpos.ps1 -WhatIf
Shows which GPOs would be backed up. Creates nothing.

.EXAMPLE
.\Backup-LabGpos.ps1 -BackupRoot C:\GpoBackups -Verbose
Backs up all GPOs into a new dated folder under C:\GpoBackups.

.NOTES
Needs the GroupPolicy module (the Group Policy Management feature). If it is missing on the
server, install it with: Install-WindowsFeature GPMC
Backups do not include links to OUs. Restore-GPO restores the settings, not where the GPO is linked.
#>
#Requires -Modules GroupPolicy
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$BackupRoot = (Join-Path -Path $PWD -ChildPath 'GpoBackups'),

    [string]$Name = '*'
)

$stamp  = Get-Date -Format 'yyyy-MM-dd_HHmmss'
$runDir = Join-Path -Path $BackupRoot -ChildPath $stamp
# Never reuse a folder: if this timestamp already exists, add _1, _2...
$suffix = 1
while (Test-Path -LiteralPath $runDir) {
    $runDir = Join-Path -Path $BackupRoot -ChildPath ('{0}_{1}' -f $stamp, $suffix)
    $suffix++
}
$backupDir = Join-Path -Path $runDir -ChildPath 'Backups'
$reportDir = Join-Path -Path $runDir -ChildPath 'Reports'

# ---- Find the GPOs ----
try {
    $gpos = @(Get-GPO -All -ErrorAction Stop | Where-Object { $_.DisplayName -like $Name })
}
catch {
    Write-Error "Could not list GPOs: $($_.Exception.Message)" -ErrorAction Stop
}

if ($gpos.Count -lt 1) {
    Write-Warning "No GPOs matched the name filter '$Name'. Nothing to back up."
    return
}
Write-Verbose "Found $($gpos.Count) GPO(s) matching '$Name'"

# ---- Create this run's folders ----
$foldersReady = $false
if ($PSCmdlet.ShouldProcess($runDir, 'Create backup folders')) {
    try {
        New-Item -ItemType Directory -Path $backupDir -Force -Confirm:$false -ErrorAction Stop | Out-Null
        New-Item -ItemType Directory -Path $reportDir -Force -Confirm:$false -ErrorAction Stop | Out-Null
        $foldersReady = $true
        Write-Verbose "Backing up into $runDir"
    }
    catch {
        Write-Error "Could not create $runDir : $($_.Exception.Message)" -ErrorAction Stop
    }
}

# ---- One result object per GPO ----
$results = @(foreach ($gpo in $gpos) {
    $safeName   = ($gpo.DisplayName -replace '[\\/:*?"<>|]', '_').Trim()
    $shortId    = $gpo.Id.ToString().Substring(0, 8)
    $reportFile = Join-Path -Path $reportDir -ChildPath ('{0}_{1}.html' -f $safeName, $shortId)

    if ($PSCmdlet.ShouldProcess($gpo.DisplayName, 'Back up GPO and save HTML report')) {
        try {
            $backup = Backup-GPO -Guid $gpo.Id -Path $backupDir -ErrorAction Stop
            Get-GPOReport -Guid $gpo.Id -ReportType Html -Path $reportFile -ErrorAction Stop | Out-Null
            Write-Verbose "Backed up '$($gpo.DisplayName)'"
            [PSCustomObject]@{
                GpoName    = $gpo.DisplayName
                GpoId      = $gpo.Id
                BackupId   = $backup.Id
                BackupPath = $backupDir
                ReportPath = $reportFile
                Action     = 'BackedUp'
                Message    = 'Backup and HTML report saved'
            }
        }
        catch {
            Write-Warning "Failed to back up '$($gpo.DisplayName)': $($_.Exception.Message)"
            [PSCustomObject]@{
                GpoName    = $gpo.DisplayName
                GpoId      = $gpo.Id
                BackupId   = ''
                BackupPath = $backupDir
                ReportPath = $reportFile
                Action     = 'Failed'
                Message    = $_.Exception.Message
            }
        }
    }
    else {
        [PSCustomObject]@{
            GpoName    = $gpo.DisplayName
            GpoId      = $gpo.Id
            BackupId   = ''
            BackupPath = $backupDir
            ReportPath = $reportFile
            Action     = 'WouldBackUp'
            Message    = 'WhatIf: nothing was written'
        }
    }
})

# ---- Summary file (only when folders were actually created) ----
if ($foldersReady) {
    $summaryPath = Join-Path -Path $runDir -ChildPath 'backup-summary.csv'
    $results | Export-Csv -Path $summaryPath -NoTypeInformation -Confirm:$false
    Write-Verbose "Summary written to $summaryPath"
}

$results