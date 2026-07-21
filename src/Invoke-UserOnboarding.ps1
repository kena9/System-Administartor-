<#
.SYNOPSIS
    Provisions Active Directory users from a CSV file.

.DESCRIPTION
    Reads employee records from CSV, derives a standardized account name,
    validates the target department OU, skips existing accounts, creates new
    users, and writes a timestamped transcript and CSV summary for auditing.

.PARAMETER CsvPath
    Path to a CSV containing FirstName, LastName, Department, and Title.

.PARAMETER DomainName
    Active Directory DNS domain name. Defaults to lab.local.

.PARAMETER LogDirectory
    Directory used for transcript and summary files.

.PARAMETER InitialPassword
    SecureString used as the temporary password for new accounts. When omitted,
    the script prompts securely instead of storing a password in source code.

.EXAMPLE
    .\Invoke-UserOnboarding.ps1

.EXAMPLE
    $password = Read-Host "Temporary password" -AsSecureString
    .\Invoke-UserOnboarding.ps1 -InitialPassword $password -WhatIf

.NOTES
    Environment : Windows Server 2022 / lab.local
    Requires    : ActiveDirectory PowerShell module and delegated user-creation rights
    Author      : Kenaket Edjeta
#>

[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = "Medium")]
param(
    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$CsvPath = (Join-Path (Split-Path -Parent $PSScriptRoot) "data\employees.csv"),

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$DomainName = "lab.local",

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$LogDirectory = (Join-Path (Split-Path -Parent $PSScriptRoot) "logs"),

    [Parameter()]
    [SecureString]$InitialPassword
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Get-StandardSamAccountName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$FirstName,

        [Parameter(Mandatory)]
        [string]$LastName
    )

    $cleanFirstName = ($FirstName.Trim() -replace "[^A-Za-z0-9]", "")
    $cleanLastName  = ($LastName.Trim() -replace "[^A-Za-z0-9]", "")

    if ([string]::IsNullOrWhiteSpace($cleanFirstName) -or
        [string]::IsNullOrWhiteSpace($cleanLastName)) {
        throw "FirstName and LastName must contain at least one letter or number."
    }

    $accountName = ($cleanFirstName.Substring(0, 1) + $cleanLastName).ToLowerInvariant()

    # sAMAccountName supports a maximum of 20 characters for broad compatibility.
    if ($accountName.Length -gt 20) {
        $accountName = $accountName.Substring(0, 20)
    }

    return $accountName
}

if (-not (Test-Path -LiteralPath $CsvPath -PathType Leaf)) {
    throw "CSV file not found: $CsvPath"
}

if (-not (Get-Module -ListAvailable -Name ActiveDirectory)) {
    throw "The ActiveDirectory PowerShell module is not installed. Install AD DS tools or RSAT first."
}

$users = @(Import-Csv -LiteralPath $CsvPath)
if ($users.Count -eq 0) {
    throw "The CSV contains no employee records: $CsvPath"
}

$requiredColumns = @("FirstName", "LastName", "Department", "Title")
$availableColumns = @($users[0].PSObject.Properties.Name)
$missingColumns = @($requiredColumns | Where-Object { $_ -notin $availableColumns })

if ($missingColumns.Count -gt 0) {
    throw "The CSV is missing required column(s): $($missingColumns -join ', ')"
}

if (-not $InitialPassword) {
    $InitialPassword = Read-Host "Enter the temporary password for new accounts" -AsSecureString
}

Import-Module ActiveDirectory
$domain = Get-ADDomain -Identity $DomainName
$domainDistinguishedName = $domain.DistinguishedName

New-Item -ItemType Directory -Path $LogDirectory -Force | Out-Null
$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$transcriptPath = Join-Path $LogDirectory "onboarding_$timestamp.log"
$summaryPath = Join-Path $LogDirectory "onboarding_$timestamp.csv"
$results = [System.Collections.Generic.List[object]]::new()
$transcriptStarted = $false

try {
    Start-Transcript -Path $transcriptPath -Force | Out-Null
    $transcriptStarted = $true

    Write-Host "Starting Active Directory onboarding" -ForegroundColor Cyan
    Write-Host "Source: $CsvPath"
    Write-Host "Domain: $DomainName"

    foreach ($user in $users) {
        $firstName = [string]$user.FirstName
        $lastName = [string]$user.LastName
        $department = ([string]$user.Department).Trim()
        $title = ([string]$user.Title).Trim()
        $displayName = "$($firstName.Trim()) $($lastName.Trim())"
        $samAccountName = ""
        $status = "Failed"
        $detail = ""

        try {
            if ([string]::IsNullOrWhiteSpace($department)) {
                throw "Department is required."
            }

            # Keep the generated distinguished name predictable and safe.
            if ($department -notmatch "^[A-Za-z0-9 _-]+$") {
                throw "Department contains unsupported characters: $department"
            }

            $samAccountName = Get-StandardSamAccountName -FirstName $firstName -LastName $lastName
            $userPrincipalName = "$samAccountName@$DomainName"
            $targetOU = "OU=$department,$domainDistinguishedName"

            # Fail clearly when the CSV points to an OU that does not exist.
            Get-ADOrganizationalUnit -Identity $targetOU | Out-Null

            if (Get-ADUser -Filter "SamAccountName -eq '$samAccountName'") {
                $status = "Skipped"
                $detail = "Account already exists"
                Write-Warning "[SKIPPED] $samAccountName already exists."
            }
            elseif ($PSCmdlet.ShouldProcess($samAccountName, "Create user in $targetOU")) {
                New-ADUser `
                    -Name $displayName `
                    -DisplayName $displayName `
                    -GivenName $firstName.Trim() `
                    -Surname $lastName.Trim() `
                    -SamAccountName $samAccountName `
                    -UserPrincipalName $userPrincipalName `
                    -Department $department `
                    -Title $title `
                    -Path $targetOU `
                    -AccountPassword $InitialPassword `
                    -ChangePasswordAtLogon $true `
                    -Enabled $true `
                    -ErrorAction Stop

                $status = "Created"
                $detail = "Created in $targetOU"
                Write-Host "[CREATED] $samAccountName -> $targetOU" -ForegroundColor Green
            }
            else {
                $status = "Preview"
                $detail = "No changes made"
            }
        }
        catch {
            $detail = $_.Exception.Message
            Write-Error "[FAILED] $displayName`: $detail" -ErrorAction Continue
        }

        $results.Add([PSCustomObject]@{
            Timestamp      = Get-Date -Format "s"
            DisplayName    = $displayName
            SamAccountName = $samAccountName
            Department     = $department
            Status         = $status
            Detail         = $detail
        })
    }

    $results | Export-Csv -LiteralPath $summaryPath -NoTypeInformation -Encoding UTF8

    Write-Host "Onboarding run complete" -ForegroundColor Cyan
    $results | Format-Table DisplayName, SamAccountName, Department, Status -AutoSize
    Write-Host "Summary: $summaryPath"
    Write-Host "Transcript: $transcriptPath"
}
finally {
    if ($transcriptStarted) {
        Stop-Transcript | Out-Null
    }
}
