# Active Directory User Onboarding Automation

> A Windows Server homelab that replaces manual Active Directory account creation with a repeatable, CSV-driven PowerShell workflow.

![Platform](https://img.shields.io/badge/Platform-Windows_Server_2022-0078D6?logo=windows)
![Directory](https://img.shields.io/badge/Directory-Active_Directory-1BA1E2)
![Scripting](https://img.shields.io/badge/Scripting-PowerShell-5391FE?logo=powershell&logoColor=white)
![Hypervisor](https://img.shields.io/badge/Hypervisor-VirtualBox-183A61?logo=virtualbox)

## Project summary

I built a Windows Server 2022 domain controller in VirtualBox, designed the Organizational Unit and security-group structure, configured access permissions, and automated user onboarding with PowerShell.

The script reads employee records from a CSV file and then:

- creates a standardized username using the employee's first initial and last name;
- validates the destination department OU;
- skips accounts that already exist, making re-runs safe;
- creates enabled accounts in the correct OU;
- requires users to change their temporary password at first sign-in; and
- saves a timestamped transcript and CSV result summary for auditing.

This project demonstrates hands-on experience with Windows Server, Active Directory Domain Services, DNS, identity and access management, PowerShell, structured data, validation, error handling, and operational logging.

## Lab architecture

| Component | Configuration |
| --- | --- |
| Hypervisor | Oracle VirtualBox |
| Server | Windows Server 2022, 2 vCPU, approximately 6 GB RAM, 50 GB disk |
| Server roles | Active Directory Domain Services and DNS |
| Domain | `lab.local` |
| Domain controller | `DC01` with Global Catalog enabled |
| Automation | Windows PowerShell 5.1 and the ActiveDirectory module |
| Input | `data/employees.csv` |
| Output | Timestamped transcript and CSV summary in `logs/` |

The VM uses host-only networking for the isolated lab and NAT when internet access is needed. A VirtualBox snapshot provides a known-good rollback point for repeated testing.

<p align="center">
  <img src="screenshots/01-vm-server-2022-config.png" width="700" alt="VirtualBox settings for the Windows Server 2022 virtual machine"><br>
  <em>Windows Server 2022 VM configuration.</em>
</p>

<p align="center">
  <img src="screenshots/02-vm-snapshot.png" width="700" alt="VirtualBox snapshot manager showing a saved baseline"><br>
  <em>A snapshot provides a safe rollback point for testing.</em>
</p>

## Building the domain environment

I promoted `DC01` to a domain controller for `lab.local` and installed the AD DS and DNS roles.

<p align="center">
  <img src="screenshots/03-server-manager-dashboard.png" width="680" alt="Server Manager showing Active Directory Domain Services and DNS"><br>
  <em>AD DS and DNS running on the lab server.</em>
</p>

<p align="center">
  <img src="screenshots/04-domain-controller-dc01.png" width="700" alt="Active Directory Users and Computers showing DC01"><br>
  <em>DC01 configured as the domain controller and Global Catalog server.</em>
</p>

Before writing the automation, I manually created the directory structure and verified how identity, groups, and file permissions work together.

- Created department OUs for IT, HR, and Sales.
- Created an `IT Admin` global security group.
- Assigned users to role-based security groups.
- Reviewed NTFS permissions and delegated access to the security group.

<p align="center">
  <img src="screenshots/05-create-it-admin-group.png" width="560" alt="Creating the IT Admin global security group"><br>
  <em>Creating the IT Admin security group.</em>
</p>

<p align="center">
  <img src="screenshots/07-user-group-membership.png" width="500" alt="Active Directory user group memberships"><br>
  <em>Role-based group membership on a lab user account.</em>
</p>

<p align="center">
  <img src="screenshots/09-assign-permissions-it-admin.png" width="640" alt="Assigning file permissions to the IT Admin group"><br>
  <em>Delegating file access through a security group.</em>
</p>

## Automating onboarding

The workflow uses a simple CSV as its source of truth:

```csv
FirstName,LastName,Department,Title
John,Doe,IT,Systems Administrator
Jane,Smith,HR,HR Specialist
Bob,Johnson,Sales,Account Manager
```

<p align="center">
  <img src="screenshots/10-employees-csv.png" width="620" alt="Sample employee CSV opened in Notepad"><br>
  <em>Three safe sample records used for the working lab run.</em>
</p>

The script converts each record into the required Active Directory attributes. For example, `John Doe` becomes `jdoe@lab.local` and is placed in `OU=IT,DC=lab,DC=local`.

| Control | Implementation | Why it matters |
| --- | --- | --- |
| Standard naming | First initial plus last name, normalized to lowercase | Produces consistent account names |
| Input validation | Required headers, non-empty names, valid department format | Stops bad source data early |
| OU validation | Confirms the target OU exists before account creation | Prevents users from landing in the wrong location |
| Safe re-runs | Checks `sAMAccountName` before creating an account | Avoids duplicate accounts |
| Password handling | Accepts a `SecureString` or prompts securely | Keeps reusable passwords out of source code |
| First-login control | Enables `ChangePasswordAtLogon` | Prevents a temporary password from becoming permanent |
| Preview mode | Supports PowerShell `-WhatIf` | Lets an administrator review changes first |
| Error isolation | Handles failures one employee at a time | One bad row does not stop the entire batch |
| Audit trail | Saves a transcript and structured CSV summary | Creates a reviewable record of each run |

The current version is available in [`src/Invoke-UserOnboarding.ps1`](src/Invoke-UserOnboarding.ps1).

> The screenshots record the original working lab run. After validating the workflow, I hardened the repository version so the temporary password is requested securely instead of being stored in the script. This shows the project as it was built and the security improvement made afterward.

## Result

The test run successfully created all three sample accounts and placed them in their matching department OUs. The transcript recorded each result, and the final directory view confirmed the users were provisioned correctly.

<p align="center">
  <img src="screenshots/16-onboarding-success.png" width="720" alt="PowerShell output showing successful account creation"><br>
  <em>Successful onboarding run for the three sample users.</em>
</p>

<p align="center">
  <img src="screenshots/17-ad-ous-provisioned.png" width="720" alt="Active Directory Users and Computers showing department OUs"><br>
  <em>Provisioned users organized into department OUs.</em>
</p>

The main improvement is not an invented production metric. It is a verified change in the workflow: three separate manual account-creation tasks became one repeatable batch operation with validation and an audit trail.

## Running the script

### Requirements

- Windows Server or a Windows workstation with RSAT installed
- ActiveDirectory PowerShell module
- Network access to the domain controller
- Delegated rights to create users in the target OUs
- Existing department OUs that match the CSV values

### Preview the changes

Run PowerShell as an account with the required delegated permissions:

```powershell
Set-Location .\ad-automation-lab
$password = Read-Host "Temporary password" -AsSecureString
.\src\Invoke-UserOnboarding.ps1 -InitialPassword $password -WhatIf
```

### Create the accounts

Remove `-WhatIf` after reviewing the preview:

```powershell
.\src\Invoke-UserOnboarding.ps1 -InitialPassword $password
```

The default domain is `lab.local`. A different lab can provide its own values:

```powershell
.\src\Invoke-UserOnboarding.ps1 `
    -CsvPath .\data\employees.csv `
    -DomainName "example.local" `
    -InitialPassword $password
```

Runtime logs are written to `logs/` and ignored by Git.

## Repository structure

```text
ad-automation-lab/
├── README.md
├── .gitignore
├── data/
│   └── employees.csv
├── screenshots/
│   └── 01-... through 17-...
└── src/
    └── Invoke-UserOnboarding.ps1
```

## What I learned

- How AD DS, DNS, OUs, users, groups, and NTFS permissions fit together.
- Why automating a process safely requires more than making it faster.
- How validation, `-WhatIf`, logging, and per-record error handling make scripts easier to operate and troubleshoot.
- Why credentials should be supplied at runtime instead of being committed to source control.
- How to document a technical build with both code and visual evidence.

## Possible improvements

- Generate a different initial password for every new employee and create a secure handoff process.
- Add security-group assignments to the CSV workflow.
- Detect naming collisions and apply a documented username suffix.
- Add an offboarding script that disables accounts and removes access.
- Add Pester tests for username generation and CSV validation.
- Send an administrator summary after each completed run.

<details>
<summary>Additional build screenshots</summary>

The [`screenshots`](screenshots) folder contains the complete build sequence, including OU administration, NTFS permissions, CSV preparation, script execution, and final validation.

</details>
