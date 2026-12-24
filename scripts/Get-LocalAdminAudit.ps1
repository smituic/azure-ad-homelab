<#
.SYNOPSIS
Lists who is in the local Administrators group on one or more Windows machines.

.DESCRIPTION
Connects to each computer with PowerShell remoting (Invoke-Command), reads the
members of its Administrators group, and returns one object per member. Also
writes the same rows to a CSV report.

Member machines (workstations, member servers) are read with Get-LocalGroupMember.
A domain controller has no local Administrators group: its "Administrators" group
is the domain's Builtin\Administrators group. The script detects a DC from the
machine's DomainRole (4 or 5) and reads that group with Get-ADGroupMember instead.

Machines are queried one at a time. A machine that cannot be reached, or whose
query fails, produces one row with Status 'Unreachable' or 'Failed' and the script
carries on with the next machine.

The script only reads. It changes nothing on the targets (so there is no -WhatIf).

.PARAMETER ComputerName
One or more computer names. Use hostnames, not IP addresses (Kerberos needs the
name). Default: DC-01, CLIENT01.

.PARAMETER ReportPath
Where to write the CSV report. Default: local-admin-audit.csv in the current folder.

.PARAMETER Credential
Optional. Only needed to connect as a different account than the one you are
running as. If omitted, your current Windows identity is used.

.EXAMPLE
.\Get-LocalAdminAudit.ps1
Audits DC-01 and CLIENT01 with the current account.

.EXAMPLE
.\Get-LocalAdminAudit.ps1 -ComputerName CLIENT01 -Verbose
Audits one machine and prints progress messages.

.EXAMPLE
.\Get-LocalAdminAudit.ps1 -ComputerName CLIENT01 -Credential (Get-Credential)
Audits CLIENT01 as a different account.

.NOTES
- Needs WinRM enabled on each target (Enable-PSRemoting -Force on Windows clients).
- The account used must be an administrator on each target.
- The ActiveDirectory module is only needed on domain controllers (the script block
  runs there); it is not needed on the machine you run the script from.
- Known limit: Get-LocalGroupMember in Windows PowerShell 5.1 can fail on a machine
  whose Administrators group contains an unresolvable (orphaned) SID. That machine
  is reported as 'Failed' with the error text.
- Output: ComputerName, Member, ObjectClass, Source, Status, Message.
#>
[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()]
    [string[]]$ComputerName = @('DC-01', 'CLIENT01'),

    [string]$ReportPath = (Join-Path $PWD 'local-admin-audit.csv'),

    [System.Management.Automation.PSCredential]
    [System.Management.Automation.Credential()]
    $Credential
)

# Runs ON the target machine. Returns plain objects: Member, ObjectClass, Source.
$collect = {
    $ErrorActionPreference = 'Stop'
    $role = (Get-CimInstance -ClassName Win32_ComputerSystem).DomainRole

    if ($role -ge 4) {
        # Domain controller: the domain's Builtin\Administrators group.
        $domain  = (Get-ADDomain).NetBIOSName
        $culture = [System.Globalization.CultureInfo]::InvariantCulture.TextInfo
        foreach ($m in Get-ADGroupMember -Identity 'Administrators') {
            [PSCustomObject]@{
                Member      = "$domain\$($m.SamAccountName)"
                ObjectClass = $culture.ToTitleCase([string]$m.objectClass)
                Source      = 'DomainBuiltinAdministrators'
            }
        }
    }
    else {
        foreach ($m in Get-LocalGroupMember -Group 'Administrators') {
            [PSCustomObject]@{
                Member      = $m.Name
                ObjectClass = [string]$m.ObjectClass
                Source      = [string]$m.PrincipalSource
            }
        }
    }
}

function New-AuditRow {
    param($Computer, $Member, $ObjectClass, $Source, $Status, $Message)
    [PSCustomObject]@{
        ComputerName = $Computer
        Member       = $Member
        ObjectClass  = $ObjectClass
        Source       = $Source
        Status       = $Status
        Message      = $Message
    }
}

# Parameters shared by every Invoke-Command call. Credential is added only if given.
$invokeParams = @{
    ScriptBlock = $collect
    ErrorAction = 'Stop'
}
if ($PSBoundParameters.ContainsKey('Credential')) {
    $invokeParams['Credential'] = $Credential
}

$targets = @($ComputerName | Select-Object -Unique)

$results = @(foreach ($computer in $targets) {
    Write-Verbose "Querying $computer"
    try {
        $members = @(Invoke-Command -ComputerName $computer @invokeParams)

        if ($members.Count -eq 0) {
            New-AuditRow $computer $null $null $null 'NoMembers' 'Group returned no members.'
            continue
        }
        foreach ($m in $members) {
            New-AuditRow $computer $m.Member $m.ObjectClass $m.Source 'Ok' $null
        }
    }
    catch {
        if ($_.Exception -is [System.Management.Automation.Remoting.PSRemotingTransportException]) {
            $status = 'Unreachable'
        }
        else {
            $status = 'Failed'
        }
        Write-Verbose "$computer : $status"
        New-AuditRow $computer $null $null $null $status $_.Exception.Message
    }
})

$problems = @($results | Where-Object { $_.Status -in 'Unreachable', 'Failed' })
if ($problems.Count -gt 0) {
    Write-Warning ("{0} machine(s) could not be audited: {1}" -f
        $problems.Count, (($problems.ComputerName | Select-Object -Unique) -join ', '))
}

$results | Export-Csv -Path $ReportPath -NoTypeInformation
Write-Verbose "Report written to $ReportPath"

$results