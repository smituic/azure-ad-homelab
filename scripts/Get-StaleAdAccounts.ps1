<#
.SYNOPSIS
Reports Active Directory user accounts that have been inactive for N days or more.

.DESCRIPTION
Uses Search-ADAccount -AccountInactive to find user accounts whose last logon is older than
-DaysInactive days, turns each one into an object (Name, SamAccountName, Enabled,
LastLogonDate, DaysInactive, Basis, DistinguishedName), and writes them to a CSV report.

Accounts that have NEVER logged on have no last-logon date. They are left out by default.
With -IncludeNeverLoggedOn they are added, and their age is counted from the day the account
was created (so a brand-new account is not reported as stale).

Read-only: nothing in AD is changed. The only thing written is the report CSV.

.PARAMETER DaysInactive
Report accounts inactive for at least this many days. Allowed range 14 to 3650, default 90.
The minimum is 14 because of the lastLogonTimestamp replication lag (see NOTES).

.PARAMETER ReportPath
Where to write the report CSV. Defaults to stale-accounts-report.csv in the current folder.

.PARAMETER SearchBase
Optional distinguished name of an OU to limit the search to, for example OU=Sales,DC=homelab,DC=local.

.PARAMETER IncludeNeverLoggedOn
Also report accounts that have never logged on and were created at least -DaysInactive days ago.

.EXAMPLE
.\Get-StaleAdAccounts.ps1 -Verbose
Accounts inactive for 90 days or more, report written to the current folder.

.EXAMPLE
.\Get-StaleAdAccounts.ps1 -DaysInactive 30 -IncludeNeverLoggedOn -ReportPath .\stale.csv
Accounts inactive for 30 days or more, including never-logged-on accounts.

.NOTES
lastLogonTimestamp lag: the property behind LastLogonDate is only updated at logon when its
current value is more than about 14 days old (a random 0 to 5 days is taken off that, so
roughly 9 to 14 days). It is replicated to every domain controller, but it can be up to ~14 days
behind the real last logon. A threshold under 14 days would report active users as stale, so the
minimum is 14.
Built-in accounts such as krbtgt and Guest never log on and are disabled. With
-IncludeNeverLoggedOn they show up; check the Enabled column before acting on any result.
#>
#Requires -Modules ActiveDirectory
[CmdletBinding()]
param(
    [ValidateRange(14, 3650)]
    [int]$DaysInactive = 90,

    [string]$ReportPath = (Join-Path -Path $PWD -ChildPath 'stale-accounts-report.csv'),

    [string]$SearchBase,

    [switch]$IncludeNeverLoggedOn
)

$now    = Get-Date
$cutoff = $now.AddDays(-$DaysInactive)
$seen   = @{}
$results = New-Object System.Collections.Generic.List[object]

# ---- Part 1: accounts with a last-logon date older than the threshold ----
$searchParams = @{
    AccountInactive = $true
    TimeSpan        = (New-TimeSpan -Days $DaysInactive)
    UsersOnly       = $true
    ErrorAction     = 'Stop'
}
if ($SearchBase) { $searchParams['SearchBase'] = $SearchBase }

Write-Verbose "Searching for user accounts inactive for $DaysInactive days or more"
try {
    $inactive = @(Search-ADAccount @searchParams)
}
catch {
    Write-Error "Search-ADAccount failed: $($_.Exception.Message)" -ErrorAction Stop
}

$noDate = 0
foreach ($acct in $inactive) {
    if (-not $acct.LastLogonDate) {
        # Never logged on: no date to measure from. Handled by -IncludeNeverLoggedOn below.
        $noDate++
        continue
    }
    $seen[$acct.SamAccountName] = $true
    $results.Add([PSCustomObject]@{
        Name              = $acct.Name
        SamAccountName    = $acct.SamAccountName
        Enabled           = $acct.Enabled
        LastLogonDate     = $acct.LastLogonDate
        DaysInactive      = ($now - $acct.LastLogonDate).Days
        Basis             = 'LastLogon'
        DistinguishedName = $acct.DistinguishedName
    })
}
Write-Verbose "Part 1: $($results.Count) accounts with an old last logon ($noDate never-logged-on accounts set aside)"

# ---- Part 2 (optional): never logged on, created before the cutoff ----
if ($IncludeNeverLoggedOn) {
    $getParams = @{
        Filter      = 'lastLogonTimestamp -notlike "*"'
        Properties  = 'WhenCreated', 'LastLogonDate'
        ErrorAction = 'Stop'
    }
    if ($SearchBase) { $getParams['SearchBase'] = $SearchBase }

    try {
        $never = @(Get-ADUser @getParams | Where-Object { $_.WhenCreated -lt $cutoff })
    }
    catch {
        Write-Error "Get-ADUser failed: $($_.Exception.Message)" -ErrorAction Stop
    }

    $added = 0
    foreach ($acct in $never) {
        if ($seen.ContainsKey($acct.SamAccountName)) { continue }
        $seen[$acct.SamAccountName] = $true
        $added++
        $results.Add([PSCustomObject]@{
            Name              = $acct.Name
            SamAccountName    = $acct.SamAccountName
            Enabled           = $acct.Enabled
            LastLogonDate     = $null
            DaysInactive      = ($now - $acct.WhenCreated).Days
            Basis             = 'Created (never logged on)'
            DistinguishedName = $acct.DistinguishedName
        })
    }
    Write-Verbose "Part 2: $added never-logged-on accounts created $DaysInactive or more days ago"
}

# ---- Report ----
$report = @($results | Sort-Object -Property DaysInactive -Descending)

if ($report.Count -eq 0) {
    Write-Warning "No accounts have been inactive for $DaysInactive days or more. No report was written."
    return
}

$report | Export-Csv -Path $ReportPath -NoTypeInformation
Write-Verbose "Report with $($report.Count) accounts written to $ReportPath"

$report