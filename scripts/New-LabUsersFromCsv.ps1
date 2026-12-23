<#
.SYNOPSIS
Creates Active Directory users from a CSV file. Safe to re-run.

.DESCRIPTION
Reads a CSV with the columns FirstName, LastName, Department and, for each row:
  - builds a username: first letter of first name + last name, lowercase, no spaces
  - adds a number (jsmith1, jsmith2...) if a DIFFERENT person already has that username
  - checks that OU=<Department>,<DomainDn> exists, else skips the row with a warning
  - skips the row if the same person already exists (same first name, last name, department)
  - creates the user with the password entered once at the start; the user must change it at first logon
Outputs one object per row (Username, OU, Action, Message) and writes the same rows to a report CSV.
Action is one of: Created, SkippedExists, SkippedNoOU, Failed, WouldCreate (-WhatIf only).
Supports -WhatIf: nothing is created, but the report is still written.

.PARAMETER CsvPath
Path to the input CSV file (columns: FirstName, LastName, Department).

.PARAMETER ReportPath
Where to write the report CSV. Defaults to user-report.csv in the current folder.

.PARAMETER DomainDn
Distinguished name of the domain. Defaults to DC=homelab,DC=local.

.PARAMETER UpnSuffix
Suffix for the user principal name. Defaults to homelab.local.

.EXAMPLE
.\New-LabUsersFromCsv.ps1 -CsvPath .\users.csv -WhatIf
Shows what would be created. Changes nothing in AD.

.EXAMPLE
.\New-LabUsersFromCsv.ps1 -CsvPath .\users.csv -Verbose
Creates the users and shows progress. Run it again and every row shows SkippedExists.

.NOTES
Needs the ActiveDirectory module and rights to create users (run on the DC as admin).
Limits:
  - "Same person" is FirstName + LastName + Department. Real systems match on a unique ID such as employeeID.
  - Department values containing DN special characters (comma, plus, quote...) are not escaped.
  - SamAccountName is limited to 20 characters; a longer name fails and is reported as Failed.
#>
#Requires -Modules ActiveDirectory
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory = $true)]
    [ValidateScript({
        if (Test-Path -LiteralPath $_ -PathType Leaf) { $true }
        else { throw "CsvPath '$_' does not exist or is not a file." }
    })]
    [string]$CsvPath,

    [string]$ReportPath = (Join-Path -Path $PWD -ChildPath 'user-report.csv'),

    [string]$DomainDn = 'DC=homelab,DC=local',

    [string]$UpnSuffix = 'homelab.local'
)

function New-LabUsername {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$FirstName,
        [Parameter(Mandatory = $true)][string]$LastName
    )
    $first = $FirstName.Replace(' ', '')
    $last  = $LastName.Replace(' ', '')
    return ($first.Substring(0, 1) + $last).ToLower()
}

# Finds the username this person should have.
# Free name -> take it. Taken by the SAME person -> Exists. Taken by someone else -> try name1, name2...
function Resolve-LabUsername {
    [CmdletBinding()]
    param(
        [string]$FirstName,
        [string]$LastName,
        [string]$Department,
        [hashtable]$Known
    )
    $base = New-LabUsername -FirstName $FirstName -LastName $LastName
    $n = 0
    while ($true) {
        if ($n -eq 0) { $candidate = $base } else { $candidate = "$base$n" }

        if (-not $Known.ContainsKey($candidate)) {
            return [PSCustomObject]@{ Username = $candidate; Exists = $false }
        }

        $p = $Known[$candidate]
        if ($p.FirstName -eq $FirstName -and $p.LastName -eq $LastName -and $p.Department -eq $Department) {
            return [PSCustomObject]@{ Username = $candidate; Exists = $true }
        }
        $n++
    }
}

function New-LabResult {
    [CmdletBinding()]
    param(
        [string]$Username,
        [string]$OU,
        [string]$Action,
        [string]$Message
    )
    [PSCustomObject]@{
        Username = $Username
        OU       = $OU
        Action   = $Action
        Message  = $Message
    }
}

# ---- Read and validate the CSV (fail early) ----
Write-Verbose "Reading $CsvPath"
$rows = @(Import-Csv -Path $CsvPath)

if ($rows.Count -lt 1) {
    Write-Error "No data rows found in $CsvPath" -ErrorAction Stop
}

$headers = $rows[0].PSObject.Properties.Name
$missing = @('FirstName', 'LastName', 'Department') | Where-Object { $_ -notin $headers }
if ($missing) {
    Write-Error "Missing column(s) in ${CsvPath}: $($missing -join ', ')" -ErrorAction Stop
}

# ---- Password: asked once, kept as a SecureString, never written anywhere ----
$password = Read-Host -Prompt 'Initial password for new users' -AsSecureString

# ---- Read the current state of AD once ----
try {
    $ouList = @(Get-ADOrganizationalUnit -Filter * -SearchBase $DomainDn -SearchScope OneLevel -ErrorAction Stop |
        Select-Object -ExpandProperty DistinguishedName)
    $adUsers = @(Get-ADUser -Filter * -Properties GivenName, Surname, Department -ErrorAction Stop)
}
catch {
    Write-Error "Could not query Active Directory: $($_.Exception.Message)" -ErrorAction Stop
}

# username -> person. Also updated during the run, so rows later in the CSV see earlier ones.
$known = @{}
foreach ($u in $adUsers) {
    $known[$u.SamAccountName] = @{
        FirstName  = [string]$u.GivenName
        LastName   = [string]$u.Surname
        Department = [string]$u.Department
    }
}
Write-Verbose "Found $($ouList.Count) OUs and $($known.Count) users in AD"

# ---- Main loop: exactly one result object per row ----
$results = @(foreach ($row in $rows) {
    $first = ([string]$row.FirstName).Trim()
    $last  = ([string]$row.LastName).Trim()
    $dept  = ([string]$row.Department).Trim()

    if ([string]::IsNullOrWhiteSpace($first) -or [string]::IsNullOrWhiteSpace($last)) {
        Write-Warning 'Skipping a row: FirstName or LastName is empty.'
        New-LabResult -Username '' -OU '' -Action 'Failed' -Message 'FirstName or LastName is empty'
        continue
    }

    $ouDn = "OU=$dept,$DomainDn"
    if ([string]::IsNullOrWhiteSpace($dept) -or ($ouList -notcontains $ouDn)) {
        Write-Warning "Skipping $first ${last}: Department '$dept' is empty or has no OU."
        New-LabResult -Username '' -OU '' -Action 'SkippedNoOU' -Message "Department '$dept' is empty or has no OU"
        continue
    }

    $user = Resolve-LabUsername -FirstName $first -LastName $last -Department $dept -Known $known
    if ($user.Exists) {
        Write-Verbose "$($user.Username) already exists"
        New-LabResult -Username $user.Username -OU $ouDn -Action 'SkippedExists' -Message 'User already exists'
        continue
    }

    # Reserve the name for the rest of this run, even under -WhatIf,
    # so a later row with the same name gets the next number.
    $known[$user.Username] = @{ FirstName = $first; LastName = $last; Department = $dept }

    if ($PSCmdlet.ShouldProcess("$($user.Username) in $ouDn", 'Create user')) {
        try {
            $newUserParams = @{
                Name                  = "$first $last"
                DisplayName           = "$first $last"
                GivenName             = $first
                Surname               = $last
                SamAccountName        = $user.Username
                UserPrincipalName     = "$($user.Username)@$UpnSuffix"
                Department            = $dept
                Path                  = $ouDn
                AccountPassword       = $password
                ChangePasswordAtLogon = $true
                Enabled               = $true
            }
            # -Confirm:$false because ShouldProcess above already asked.
            New-ADUser @newUserParams -Confirm:$false -ErrorAction Stop
            Write-Verbose "Created $($user.Username)"
            New-LabResult -Username $user.Username -OU $ouDn -Action 'Created' -Message 'User created'
        }
        catch {
            $known.Remove($user.Username)
            Write-Warning "Failed to create $($user.Username): $($_.Exception.Message)"
            New-LabResult -Username $user.Username -OU $ouDn -Action 'Failed' -Message $_.Exception.Message
        }
    }
    else {
        New-LabResult -Username $user.Username -OU $ouDn -Action 'WouldCreate' -Message 'WhatIf: nothing was created'
    }
})

# ---- Report ----
# -WhatIf:$false so a dry run still writes the report.
$results | Export-Csv -Path $ReportPath -NoTypeInformation -WhatIf:$false
Write-Verbose "Report written to $ReportPath"

$results