# Get-StaleAdAccounts.ps1

Reports Active Directory user accounts that have been inactive for N days or more, and saves the result as a CSV. Read-only: it never changes AD.

Built for the `homelab.local` domain in this repo. Tested on Windows Server 2022 with Windows PowerShell 5.1.

## What it does

1. Runs `Search-ADAccount -AccountInactive -TimeSpan <N days> -UsersOnly`.
2. Turns each account into an object: `Name`, `SamAccountName`, `Enabled`, `LastLogonDate`, `DaysInactive`, `Basis`, `DistinguishedName`.
3. Sorts by `DaysInactive` (oldest first), writes the CSV and outputs the same objects.

Accounts that have **never logged on** have no last-logon date, so they are left out by default. With `-IncludeNeverLoggedOn` they are added and their age is counted from the day the account was created, so a brand-new account is never reported as stale.

If nothing matches, the script prints a warning and writes no file.

## Requirements

- The `ActiveDirectory` PowerShell module (run on a domain controller or a machine with RSAT).
- Windows PowerShell 5.1 or later.

## Usage

```powershell
# Accounts inactive for 90 days or more (the default)
.\Get-StaleAdAccounts.ps1 -Verbose

# 30 days, include never-logged-on accounts, custom report path
.\Get-StaleAdAccounts.ps1 -DaysInactive 30 -IncludeNeverLoggedOn -ReportPath .\stale.csv
```

| Parameter               | Description                                                                | Default                                           |
| ----------------------- | -------------------------------------------------------------------------- | ------------------------------------------------- |
| `-DaysInactive`         | Inactive for at least this many days (14 to 3650)                          | 90                                                |
| `-ReportPath`           | Where to write the CSV                                                     | `stale-accounts-report.csv` in the current folder |
| `-SearchBase`           | Limit the search to one OU (distinguished name)                            | whole domain                                      |
| `-IncludeNeverLoggedOn` | Also report accounts that never logged on and are older than the threshold | off                                               |

## Why the minimum is 14 days (the lastLogonTimestamp lag)

`LastLogonDate` comes from the `lastLogonTimestamp` attribute. To avoid replicating on every logon, AD only updates it when its current value is more than about 14 days old (a random 0 to 5 days is taken off, so roughly 9 to 14 days). It can therefore be up to ~14 days behind the user's real last logon. A threshold under 14 days could report an active user as stale, so `-DaysInactive` is limited to 14 or more.

## Sample run

```
VERBOSE: Searching for user accounts inactive for 14 days or more
VERBOSE: Part 1: 4 accounts with an old last logon (8 never-logged-on accounts set aside)
VERBOSE: Part 2: 2 never-logged-on accounts created 14 or more days ago
VERBOSE: Report with 6 accounts written to C:\Users\labadmin\Documents\stale-accounts-report.csv

Name         SamAccountName Enabled LastLogonDate        DaysInactive Basis
----         -------------- ------- -------------        ------------ -----
Guest        Guest            False                               112 Created (never logged on)
krbtgt       krbtgt           False                               112 Created (never logged on)
Smit Patel   spate             True 9/4/2026 7:19:15 PM           110 LastLogon
Jyot Patel   jpate             True 9/8/2026 11:49:58 PM          106 LastLogon
Subham Patel supate            True 9/8/2026 11:35:08 PM          106 LastLogon
Anil Patel   apate             True 9/9/2026 12:11:13 AM          106 LastLogon
```

![Default run](screenshots/stale-accounts-1-default.png)
![With never-logged-on accounts](screenshots/stale-accounts-2-include-never.png)

## Known limits

- Built-in accounts such as `krbtgt` and `Guest` never log on and are disabled. With `-IncludeNeverLoggedOn` they appear in the report. Check the `Enabled` column before acting on any result.
- `lastLogonTimestamp` is an approximation (see above). For exact times you would query `lastLogon` on every domain controller.
- The script only reports. Disabling or deleting accounts is a separate decision.
