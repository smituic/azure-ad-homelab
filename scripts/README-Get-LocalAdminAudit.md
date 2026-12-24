# Get-LocalAdminAudit.ps1

Lists who is in the local Administrators group on one or more Windows machines, using PowerShell remoting. Read-only: it changes nothing on the targets.

Built for the `homelab.local` domain in this repo. Tested from a domain controller (Windows Server 2022, Windows PowerShell 5.1) against `DC-01` and `CLIENT01` (Windows 11).

## What it does

For each computer, the script connects with `Invoke-Command`, reads the Administrators group, and outputs one object per member:

| Property       | Meaning                                                                          |
| -------------- | -------------------------------------------------------------------------------- |
| `ComputerName` | The machine that was queried                                                     |
| `Member`       | The member, as `DOMAIN\name` or `MACHINE\name`                                   |
| `ObjectClass`  | `User` or `Group`                                                                |
| `Source`       | `Local`, `ActiveDirectory`, or `DomainBuiltinAdministrators` (domain controller) |
| `Status`       | `Ok`, `Unreachable`, `Failed` or `NoMembers`                                     |
| `Message`      | Error text when `Status` is not `Ok`                                             |

The same rows are written to a CSV report (`local-admin-audit.csv` by default).

- **Domain controllers are handled separately.** A DC has no local Administrators group. Its "Administrators" group is the domain's `Builtin\Administrators`, and `Get-LocalGroupMember` fails there ("Group Administrators was not found"). The script reads the machine's `DomainRole` (4 or 5 means DC) and uses `Get-ADGroupMember` instead. Both paths return the same properties.
- **One machine at a time.** A machine that cannot be reached gives one `Unreachable` row and the script moves on. `Invoke-Command` against a list of machines runs in parallel and returns results in no fixed order, so this script loops instead.
- **`-Credential` is optional.** It is only passed to `Invoke-Command` when you supply it; otherwise your current identity is used.
- Duplicate names in `-ComputerName` are queried once.

## Requirements

- WinRM enabled on each target. Windows 11 clients have it off by default: run `Enable-PSRemoting -Force` on the client once (as admin). Domain controllers and servers have it on.
- Use hostnames, not IP addresses (Kerberos needs the name). Note the DC here is `DC-01`, with a hyphen.
- An account that is an administrator on each target (a domain admin in the lab).
- Windows PowerShell 5.1 or later. The `ActiveDirectory` module is only needed on the domain controller being audited, not on the machine you run the script from.

## Usage

```powershell
# Audit DC-01 and CLIENT01
.\Get-LocalAdminAudit.ps1

# One machine, with progress messages
.\Get-LocalAdminAudit.ps1 -ComputerName CLIENT01 -Verbose

# Connect as a different account
.\Get-LocalAdminAudit.ps1 -ComputerName CLIENT01 -Credential (Get-Credential)
```

| Parameter       | Description                  | Default                                       |
| --------------- | ---------------------------- | --------------------------------------------- |
| `-ComputerName` | Computers to audit           | `DC-01`, `CLIENT01`                           |
| `-ReportPath`   | CSV report location          | `local-admin-audit.csv` in the current folder |
| `-Credential`   | Alternate account (optional) | current identity                              |

## Sample run

Default run (`DC-01` and `CLIENT01`):

```
ComputerName Member                    ObjectClass Source                      Status Message
------------ ------                    ----------- ------                      ------ -------
DC-01        HOMELAB\Domain Admins     Group       DomainBuiltinAdministrators Ok
DC-01        HOMELAB\Enterprise Admins Group       DomainBuiltinAdministrators Ok
DC-01        HOMELAB\labadmin          User        DomainBuiltinAdministrators Ok
CLIENT01     CLIENT01\labadmin         User        Local                       Ok
CLIENT01     HOMELAB\Domain Admins     Group       ActiveDirectory             Ok
```

With a machine that does not exist (`-ComputerName DC-01,NOPE01,CLIENT01`):

```
WARNING: 1 machine(s) could not be audited: NOPE01

ComputerName Member                    Status      Message
------------ ------                    ------      -------
DC-01        HOMELAB\Domain Admins     Ok
DC-01        HOMELAB\Enterprise Admins Ok
DC-01        HOMELAB\labadmin          Ok
NOPE01                                 Unreachable Connecting to remote server NOPE01 failed with the following error message : WinRM cannot process the request. ...
CLIENT01     CLIENT01\labadmin         Ok
CLIENT01     HOMELAB\Domain Admins     Ok
```

The full error text is kept in the `Message` column of the CSV.

![Default run](screenshots/local-admin-audit-1-default.png)
![Run with an unreachable machine](screenshots/local-admin-audit-2-unreachable.png)

## Known limits

- It reports who is in the group, not whether they should be. There is no allow-list or comparison to a baseline.
- Nested groups are not expanded: `HOMELAB\Domain Admins` appears as one row, not as its individual users.
- `Get-LocalGroupMember` in Windows PowerShell 5.1 can fail when the group contains an orphaned SID. That machine is reported as `Failed` with the error text.
- `ComputerName` in the output is the name you passed in, not the machine's canonical name.
