# New-LabUsersFromCsv.ps1

Creates Active Directory users in bulk from a CSV file. Safe to re-run, supports `-WhatIf`, and writes a report of what happened to every row.

Built for the `homelab.local` domain in this repo. Tested on Windows Server 2022 with Windows PowerShell 5.1.

## What it does

For each row in the CSV (`FirstName,LastName,Department`):

1. Builds a username: first letter of the first name + last name, lowercase, spaces removed (`Maria Lopez` -> `mlopez`).
2. Checks that `OU=<Department>,DC=homelab,DC=local` exists. If not, the row is skipped with a warning.
3. Checks whether the same person already exists (same first name, last name and department). If so, the row is skipped, so the script can be run again safely.
4. If a **different** person already has that username, adds a number (`jsmith`, `jsmith1`, `jsmith2`...).
5. Creates the account with the password entered once at the start. The user must change it at first logon.
6. Outputs one object per row and writes the same rows to `user-report.csv`.

The password is read once with `Read-Host -AsSecureString` and is never written to disk or printed.

## Requirements

- Run on a domain controller (or a machine with RSAT) as a user who can create accounts.
- The `ActiveDirectory` PowerShell module.
- Windows PowerShell 5.1 or later.

## Usage

```powershell
# Dry run: shows what would be created, changes nothing
.\New-LabUsersFromCsv.ps1 -CsvPath .\users.sample.csv -WhatIf

# Real run
.\New-LabUsersFromCsv.ps1 -CsvPath .\users.sample.csv -Verbose
```

| Parameter     | Description                                            | Default                                 |
| ------------- | ------------------------------------------------------ | --------------------------------------- |
| `-CsvPath`    | Input CSV with columns FirstName, LastName, Department | required                                |
| `-ReportPath` | Where to write the report CSV                          | `user-report.csv` in the current folder |
| `-DomainDn`   | Domain distinguished name                              | `DC=homelab,DC=local`                   |
| `-UpnSuffix`  | UPN suffix for new users                               | `homelab.local`                         |
| `-WhatIf`     | Show what would happen, create nothing                 | off                                     |

## Result values

| Action          | Meaning                                                          |
| --------------- | ---------------------------------------------------------------- |
| `Created`       | The user was created                                             |
| `WouldCreate`   | `-WhatIf` run: the user would be created                         |
| `SkippedExists` | The same person already exists                                   |
| `SkippedNoOU`   | The department is empty or has no matching OU                    |
| `Failed`        | The row was invalid or AD refused the change; `Message` says why |

## Sample run

Input: [`users.sample.csv`](users.sample.csv) (two people named John Smith, a department with no OU, and a row with an empty department).

### 1. Dry run with `-WhatIf`: nothing is created

![WhatIf run](screenshots/new-labusers-1-whatif.png)

### 2. Real run: six users created, two rows skipped

![Real run](screenshots/new-labusers-2-create.png)

```
Username  OU                             Action      Message
--------  --                             ------      -------
jsmith    OU=IT,DC=homelab,DC=local      Created     User created
jsmith1   OU=Sales,DC=homelab,DC=local   Created     User created
pnair     OU=IT,DC=homelab,DC=local      Created     User created
mlopez    OU=Finance,DC=homelab,DC=local Created     User created
mdelacruz OU=Sales,DC=homelab,DC=local   Created     User created
awong     OU=Finance,DC=homelab,DC=local Created     User created
                                         SkippedNoOU Department 'Marketing' is empty or has no OU
                                         SkippedNoOU Department '' is empty or has no OU
```

The second John Smith is in a different department, so he is treated as a different person and gets `jsmith1`.

### 3. Second run: nothing new is created

![Second run](screenshots/new-labusers-3-rerun.png)

```
Username  OU                             Action        Message
--------  --                             ------        -------
jsmith    OU=IT,DC=homelab,DC=local      SkippedExists User already exists
jsmith1   OU=Sales,DC=homelab,DC=local   SkippedExists User already exists
pnair     OU=IT,DC=homelab,DC=local      SkippedExists User already exists
mlopez    OU=Finance,DC=homelab,DC=local SkippedExists User already exists
mdelacruz OU=Sales,DC=homelab,DC=local   SkippedExists User already exists
awong     OU=Finance,DC=homelab,DC=local SkippedExists User already exists
                                         SkippedNoOU   Department 'Marketing' is empty or has no OU
                                         SkippedNoOU   Department '' is empty or has no OU
```

## Design notes

- **Idempotent.** The script reads existing users from AD first. A taken username that belongs to the same person is a skip; one that belongs to someone else gets the next number.
- **`-WhatIf` is honest.** Account creation is behind `ShouldProcess`, so a dry run never calls `New-ADUser`. Usernames are still reserved in memory during a dry run, so the dry run shows the same names the real run would use. The report is still written.
- **Fail early on bad input.** A missing column or an empty file stops the script with a clear message before anything is touched. A bad row only skips that row.
- **One object per row.** Results are `[PSCustomObject]`s on the pipeline, not formatted text, so they can be filtered or exported.

## Known limits

- "Same person" means same first name, last name and department. Real provisioning systems match on a unique ID such as `employeeID`. Accounts created by hand with no department set are never recognized as the same person.
- Department values containing DN special characters (comma, plus, quote) are not escaped.
- `SamAccountName` is limited to 20 characters. A longer generated name fails and is reported as `Failed`.
- The username rule (first initial + last name) can produce names that look alike for different people; the numbering keeps them unique but not memorable.
