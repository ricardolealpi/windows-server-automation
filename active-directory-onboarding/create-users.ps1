# ==============================================================================
# Script Name: create-users.ps1
# Description: Automated Corporate Onboarding System for Windows Server environments.
#              Identity-based provisioning: users are matched by the Active Directory
#              attribute employeeID (never by name), which makes re-runs strictly
#              idempotent even with homonyms, name changes or department typos.
# Author: Ricardo Leal
# Version: 3.0.0
# Changelog:
#   v3.0.0 - BREAKING: employees CSV now requires an EmployeeID column
#          - Identity matching by the employeeID attribute (domain-wide lookup)
#          - Pre-flight validation: required columns, EmployeeID format, duplicate IDs
#          - Legacy account adoption (-AdoptLegacyAccounts) to migrate v2.x accounts
#          - sAMAccountName is now only "a free name": ASCII-normalized, max 20 chars,
#            unique across all AD objects
#          - Passwords guaranteed to contain all 4 character classes (unbiased RNG)
#          - Temporary passwords moved out of onboarding.log into credentials.csv
#          - Base OU is created if missing; -WhatIf / -Confirm support; exit codes
#          - credentials.csv is created with restricted NTFS permissions
#          - OUs are created protected from accidental deletion
#          - Username uniqueness also checks the UPN; every AD call is pinned to one DC
#          - Audit log written as UTF-8; ERROR lines shown in red
#   v2.0.0 - Replaced deprecated System.Web password generator with RNGCryptoServiceProvider
#          - Removed dead else block (duplicate user creation logic)
#          - Wrapped AD write operations in try/catch for graceful error handling
#          - Added null/empty guards for optional CSV fields (Title, Office)
#          - Domain and UPN suffix now auto-detected from Active Directory
#          - Added security notice on plaintext password logging
# ==============================================================================

<#
.SYNOPSIS
    Provisions Active Directory users from a CSV file, matching identities by EmployeeID.

.DESCRIPTION
    Required CSV columns : EmployeeID, FirstName, LastName, Department
    Optional CSV columns : Title, Office
    The CSV must be saved as UTF-8.

.PARAMETER CsvPath
    Path to the employees CSV. Defaults to employees-template.csv next to the script.

.PARAMETER BaseOUName
    Name of the root OU that contains one child OU per department. Default: Usuarios.

.PARAMETER CredentialPath
    File where temporary passwords of newly created users are written (plaintext).
    Keep it out of version control and delete it after the credentials are handed over.

.PARAMETER DomainController
    Domain controller used for every AD call. Default: the PDC Emulator. Pinning one DC
    avoids lookups hitting a replica that has not yet received a just-created account.

.PARAMETER AdoptLegacyAccounts
    Stamps the EmployeeID on accounts created by v2.x (no employeeID yet) when exactly
    one account with the same first name and last name exists in the department OU.
    Without this switch such rows are skipped with a warning to avoid duplicates.

.NOTES
    In -WhatIf mode nothing is created, so name collisions between rows of the same CSV
    (e.g. two "Elena Gomez") are not simulated: both rows show the same candidate username.
    The real run resolves them (elena.gomez, elena.gomez1).

.EXAMPLE
    .\create-users.ps1 -WhatIf
    Dry run: shows what would be created without touching Active Directory.

.EXAMPLE
    .\create-users.ps1 -AdoptLegacyAccounts
    Migrates accounts provisioned by v2.x and provisions the rest.
#>
[CmdletBinding(SupportsShouldProcess)]
param (
    [ValidateNotNullOrEmpty()]
    [string]$CsvPath = (Join-Path $PSScriptRoot 'employees-template.csv'),

    [ValidateNotNullOrEmpty()]
    [string]$BaseOUName = 'Usuarios',

    [ValidateNotNullOrEmpty()]
    [string]$CredentialPath = (Join-Path $PSScriptRoot 'credentials.csv'),

    [ValidateNotNullOrEmpty()]
    [string]$DomainController,

    [switch]$AdoptLegacyAccounts
)

$LogFile = Join-Path $PSScriptRoot 'onboarding.log'

# --- FUNCTION: Centralized Logging Mechanism ---
# -WhatIf:$false keeps the audit log working during a dry run.
function Write-Log {
    param (
        [Parameter(Mandatory=$true)]
        [String]$Message,
        [Parameter(Mandatory=$false)]
        [ValidateSet("INFO", "ACTION", "SKIP", "SUCCESS", "ERROR", "WARN")]
        [String]$Level = "INFO"
    )

    $Timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $LogLine   = "[$Timestamp] [$Level] $Message"

    Add-Content -Path $LogFile -Value $LogLine -Encoding UTF8 -WhatIf:$false

    switch ($Level) {
        "SUCCESS" { Write-Host $LogLine -ForegroundColor Green }
        "ACTION"  { Write-Host $LogLine -ForegroundColor Yellow }
        "SKIP"    { Write-Host $LogLine -ForegroundColor DarkGray }
        "ERROR"   { Write-Host $LogLine -ForegroundColor Red }
        "WARN"    { Write-Warning $LogLine }
        default   { Write-Host $LogLine -ForegroundColor Cyan }
    }
}

# --- FUNCTION: Persist a temporary credential (kept out of the audit log) ---
function Write-Credential {
    param (
        [Parameter(Mandatory=$true)][String]$EmployeeID,
        [Parameter(Mandatory=$true)][String]$SamAccountName,
        [Parameter(Mandatory=$true)][String]$Password
    )

    $IsNewFile = -not (Test-Path -LiteralPath $CredentialPath)

    [pscustomobject]@{
        EmployeeID        = $EmployeeID
        SamAccountName    = $SamAccountName
        TemporaryPassword = $Password
        CreatedAt         = (Get-Date -Format 's')
    } | Export-Csv -Path $CredentialPath -Append -NoTypeInformation -Encoding UTF8 -WhatIf:$false

    # Lock the file down the moment it is created (the user is already in AD at this point,
    # so a failure here is a warning, not a provisioning error).
    if ($IsNewFile) {
        try {
            Protect-CredentialFile -Path $CredentialPath
        }
        catch {
            Write-Log -Message "Could not restrict permissions on '$CredentialPath': $($_.Exception.Message). Restrict access manually." -Level "WARN"
        }
    }
}

# --- FUNCTION: Restrict a file to SYSTEM, Administrators and the current account ---
function Protect-CredentialFile {
    param ([Parameter(Mandatory=$true)][String]$Path)

    $Acl = Get-Acl -LiteralPath $Path
    $Acl.SetAccessRuleProtection($true, $false)          # stop inheriting from the parent folder
    foreach ($Rule in @($Acl.Access)) { [void]$Acl.RemoveAccessRule($Rule) }

    $Identities = @(
        'NT AUTHORITY\SYSTEM',
        'BUILTIN\Administrators',
        [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
    )
    foreach ($Identity in $Identities) {
        $AccessRule = New-Object System.Security.AccessControl.FileSystemAccessRule($Identity, 'FullControl', 'Allow')
        $Acl.AddAccessRule($AccessRule)
    }
    Set-Acl -LiteralPath $Path -AclObject $Acl -WhatIf:$false
}

# --- FUNCTION: Null-safe trim for optional CSV fields ---
function Get-CleanValue {
    param ($Value)
    if ([String]::IsNullOrWhiteSpace($Value)) { return '' }
    return $Value.Trim()
}

# --- FUNCTION: Escape a value for use inside an LDAP filter (RFC 4515) ---
function ConvertTo-LdapEscaped {
    param ([String]$Value)
    return $Value.Replace('\', '\5c').Replace('*', '\2a').Replace('(', '\28').Replace(')', '\29')
}

# --- FUNCTION: Lowercase ASCII token (strips accents, spaces, punctuation) ---
# "Maria Jose" -> "mariajose" ; "Perez" (with accent) -> "perez"
function ConvertTo-AsciiToken {
    param ([String]$Text)

    $Decomposed = $Text.Normalize([System.Text.NormalizationForm]::FormD)
    $Builder    = [System.Text.StringBuilder]::new()
    foreach ($Char in $Decomposed.ToCharArray()) {
        $Category = [System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($Char)
        if ($Category -ne [System.Globalization.UnicodeCategory]::NonSpacingMark) {
            [void]$Builder.Append($Char)
        }
    }
    return ($Builder.ToString().ToLower() -replace '[^a-z0-9]', '')
}

# --- FUNCTION: Does an AD object exist? Only "not found" returns $false ---
# Any other error (AD unreachable, access denied) is rethrown on purpose: a failed
# lookup must never be mistaken for "does not exist", or duplicates would be created.
function Test-ADObjectExists {
    param ([Parameter(Mandatory=$true)][String]$DistinguishedName)

    try {
        $null = Get-ADObject -Identity $DistinguishedName -ErrorAction Stop
        return $true
    }
    catch [Microsoft.ActiveDirectory.Management.ADIdentityNotFoundException] {
        return $false
    }
}

# --- FUNCTION: Unbiased random index in [0, Max) using rejection sampling ---
function Get-RandomIndex {
    param (
        [Parameter(Mandatory=$true)][System.Security.Cryptography.RandomNumberGenerator]$Rng,
        [Parameter(Mandatory=$true)][int]$Max
    )

    $Limit = 256 - (256 % $Max)
    $Byte  = New-Object byte[] 1
    do { $Rng.GetBytes($Byte) } while ($Byte[0] -ge $Limit)
    return ($Byte[0] % $Max)
}

# --- FUNCTION: Generate Cryptographically Secure Password ---
# RandomNumberGenerator.Create() works on PS 5.1 and PS 7 (RNGCryptoServiceProvider is
# obsolete in .NET 6+). Rejection sampling removes modulo bias, and one character of each
# class is guaranteed so the AD complexity policy is always satisfied.
function New-SecurePassword {
    param ([ValidateRange(8,128)][int]$Length = 16)

    $Lower   = 'abcdefghijklmnopqrstuvwxyz'
    $Upper   = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'
    $Digits  = '0123456789'
    $Symbols = '!@#$%^&*'
    $All     = $Lower + $Upper + $Digits + $Symbols

    $Rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $Chars = [System.Collections.Generic.List[char]]::new()

        foreach ($Pool in @($Lower, $Upper, $Digits, $Symbols)) {
            $Chars.Add($Pool[(Get-RandomIndex -Rng $Rng -Max $Pool.Length)])
        }
        while ($Chars.Count -lt $Length) {
            $Chars.Add($All[(Get-RandomIndex -Rng $Rng -Max $All.Length)])
        }

        # Fisher-Yates shuffle so the guaranteed characters are not always first
        for ($i = $Chars.Count - 1; $i -gt 0; $i--) {
            $j          = Get-RandomIndex -Rng $Rng -Max ($i + 1)
            $Tmp        = $Chars[$i]
            $Chars[$i]  = $Chars[$j]
            $Chars[$j]  = $Tmp
        }
        return (-join $Chars)
    }
    finally {
        $Rng.Dispose()
    }
}

# --- FUNCTION: Find a sAMAccountName that is free in the whole domain ---
# sAMAccountName must be unique across ALL security principals (users, groups,
# computers), hence Get-ADObject. Max 20 chars; the numeric suffix always fits.
# The UPN (candidate@suffix) is checked too: AD enforces its uniqueness forest-wide.
function Get-FreeSamAccountName {
    param (
        [Parameter(Mandatory=$true)][String]$BaseName,
        [Parameter(Mandatory=$true)][String]$UpnSuffix,
        [int]$MaxLength = 20
    )

    $Counter = 0
    while ($true) {
        $Suffix = if ($Counter -eq 0) { '' } else { [String]$Counter }
        $Stem   = $BaseName
        if (($Stem.Length + $Suffix.Length) -gt $MaxLength) {
            $Stem = $Stem.Substring(0, $MaxLength - $Suffix.Length).TrimEnd('.')
        }
        $Candidate = "$Stem$Suffix"

        $Taken = Get-ADObject -LDAPFilter "(|(sAMAccountName=$Candidate)(userPrincipalName=$Candidate@$UpnSuffix))" -ErrorAction Stop
        if ($null -eq $Taken) {
            return [pscustomobject]@{ SamAccountName = $Candidate; Counter = $Counter }
        }
        $Counter++
    }
}

$Stats = @{ Created = 0; Adopted = 0; Skipped = 0; Warnings = 0; Errors = 0 }

Write-Log -Message "Corporate Onboarding Script v3.0.0 started." -Level "INFO"
if ($WhatIfPreference) {
    Write-Log -Message "Dry-run mode (-WhatIf): no changes will be made to Active Directory." -Level "WARN"
}

# --- STEP 1: Import Active Directory Module, detect domain, ensure base OU ---
# Get-ADDomain requires the ActiveDirectory module to be loaded first.
try {
    Import-Module ActiveDirectory -ErrorAction Stop
    Write-Log -Message "Active Directory module loaded successfully." -Level "SUCCESS"

    $Domain       = Get-ADDomain -ErrorAction Stop
    $DomainDN     = $Domain.DistinguishedName   # e.g. DC=tecnofacil,DC=es
    $UPNSuffix    = $Domain.DNSRoot             # e.g. tecnofacil.es
    $BaseOU       = "OU=$BaseOUName,$DomainDN"
    Write-Log -Message "Domain detected: $UPNSuffix ($DomainDN)" -Level "INFO"

    # Pin every AD cmdlet to one DC: with several DCs a lookup could hit a replica that has
    # not yet received an account created moments earlier and miss a collision.
    if ([String]::IsNullOrWhiteSpace($DomainController)) { $DomainController = $Domain.PDCEmulator }
    $PSDefaultParameterValues['*-AD*:Server'] = $DomainController
    Write-Log -Message "Using domain controller: $DomainController" -Level "INFO"

    if (-not (Test-ADObjectExists -DistinguishedName $BaseOU)) {
        Write-Log -Message "Base OU '$BaseOU' not found. Creating it..." -Level "ACTION"
        if ($PSCmdlet.ShouldProcess($BaseOU, 'Create base OU')) {
            New-ADOrganizationalUnit -Name $BaseOUName -Path $DomainDN -ProtectedFromAccidentalDeletion $true -ErrorAction Stop
            Write-Log -Message "Base OU '$BaseOU' created successfully." -Level "SUCCESS"
        }
    }
}
catch {
    Write-Log -Message "Failed to load AD module, detect domain or prepare the base OU. Error: $($_.Exception.Message)" -Level "ERROR"
    exit 1
}

# --- STEP 2: Load the CSV and run pre-flight validation ---
if (-not (Test-Path -LiteralPath $CsvPath)) {
    Write-Log -Message "The CSV file was not found at: $CsvPath" -Level "ERROR"
    exit 1
}

# -Encoding UTF8 is required on PS 5.1, otherwise accents (e.g. Perez with accent) get corrupted.
$Employees = @(Import-Csv -LiteralPath $CsvPath -Encoding UTF8)
if ($Employees.Count -eq 0) {
    Write-Log -Message "The CSV file is empty. Nothing to do." -Level "WARN"
    exit 0
}
Write-Log -Message "Successfully loaded $($Employees.Count) rows from CSV." -Level "INFO"

$Columns        = $Employees[0].PSObject.Properties.Name
$MissingColumns = @('EmployeeID', 'FirstName', 'LastName', 'Department') | Where-Object { $Columns -notcontains $_ }
if ($MissingColumns) {
    Write-Log -Message "The CSV is missing required column(s): $($MissingColumns -join ', '). Since v3.0.0 'EmployeeID' is mandatory." -Level "ERROR"
    exit 1
}

# EmployeeID must be unique inside the CSV. AD does not enforce uniqueness of this
# attribute, so the script does. Rows sharing an ID are all skipped: guessing which
# one is "right" would be worse than asking a human.
$DuplicateIds = @(
    $Employees |
        Where-Object { -not [String]::IsNullOrWhiteSpace($_.EmployeeID) } |
        Group-Object -Property { $_.EmployeeID.Trim() } |
        Where-Object { $_.Count -gt 1 } |
        ForEach-Object { $_.Name }
)

# --- STEP 3: Process each employee ---
$Row = 0
foreach ($Employee in $Employees) {
    $Row++
    $EmployeeID = $null

    try {
        # 1. Sanitize fields (optional ones default to empty string)
        $EmployeeID = Get-CleanValue $Employee.EmployeeID
        $FirstName  = Get-CleanValue $Employee.FirstName
        $LastName   = Get-CleanValue $Employee.LastName
        $Department = Get-CleanValue $Employee.Department
        $Title      = Get-CleanValue $Employee.Title
        $Office     = Get-CleanValue $Employee.Office

        # 2. Validate mandatory fields before doing any AD work
        if ([String]::IsNullOrEmpty($EmployeeID) -or [String]::IsNullOrEmpty($FirstName) -or
            [String]::IsNullOrEmpty($LastName)   -or [String]::IsNullOrEmpty($Department)) {
            Write-Log -Message "Row ${Row} skipped: missing mandatory field(s) (EmployeeID='$EmployeeID', FirstName='$FirstName', LastName='$LastName', Department='$Department')." -Level "ERROR"
            $Stats.Errors++
            continue
        }

        # AD limits employeeID to 16 characters; the charset also keeps AD filters safe.
        if ($EmployeeID -notmatch '^[A-Za-z0-9][A-Za-z0-9_-]{0,15}$') {
            Write-Log -Message "Row ${Row} skipped: EmployeeID '$EmployeeID' is invalid (1-16 chars: letters, digits, '-' or '_')." -Level "ERROR"
            $Stats.Errors++
            continue
        }

        if ($DuplicateIds -contains $EmployeeID) {
            Write-Log -Message "Row ${Row} skipped: EmployeeID '$EmployeeID' appears more than once in the CSV. Fix the CSV and re-run." -Level "ERROR"
            $Stats.Errors++
            continue
        }

        # OU names end up in a DN and in filters: reject characters that need escaping.
        if ($Department -notmatch '^[\p{L}\p{N}][\p{L}\p{N} _&.-]*$') {
            Write-Log -Message "Row ${Row} skipped: Department '$Department' contains unsupported characters." -Level "ERROR"
            $Stats.Errors++
            continue
        }

        $FirstToken = ConvertTo-AsciiToken $FirstName
        $LastToken  = ConvertTo-AsciiToken $LastName
        if ([String]::IsNullOrEmpty($FirstToken) -or [String]::IsNullOrEmpty($LastToken)) {
            Write-Log -Message "Row ${Row} skipped: '$FirstName $LastName' cannot be converted to a valid username." -Level "ERROR"
            $Stats.Errors++
            continue
        }
        $BaseSam  = "$FirstToken.$LastToken"
        $TargetOU = "OU=$Department,$BaseOU"

        # 3. IDENTITY LOOKUP: who owns this EmployeeID anywhere in the domain?
        $ExistingById = @(Get-ADUser -Filter "employeeID -eq '$EmployeeID'" -SearchBase $DomainDN `
                                     -Properties employeeID, GivenName, Surname -ErrorAction Stop)

        if ($ExistingById.Count -gt 1) {
            Write-Log -Message "EmployeeID '$EmployeeID' is assigned to $($ExistingById.Count) accounts in AD. Resolve manually. Skipping." -Level "ERROR"
            $Stats.Errors++
            continue
        }

        if ($ExistingById.Count -eq 1) {
            $Found = $ExistingById[0]

            if ($Found.DistinguishedName.EndsWith(",$TargetOU", [System.StringComparison]::OrdinalIgnoreCase)) {
                Write-Log -Message "EmployeeID '$EmployeeID' already provisioned as '$($Found.SamAccountName)' in '$Department'. Skipping." -Level "SKIP"
                $Stats.Skipped++
            }
            else {
                Write-Log -Message "EmployeeID '$EmployeeID' exists as '$($Found.SamAccountName)' at '$($Found.DistinguishedName)' but the CSV says '$Department'. Account NOT moved." -Level "WARN"
                $Stats.Warnings++
            }

            if (($Found.GivenName -ne $FirstName) -or ($Found.Surname -ne $LastName)) {
                Write-Log -Message "EmployeeID '$EmployeeID': name in AD ('$($Found.GivenName) $($Found.Surname)') differs from CSV ('$FirstName $LastName'). Account left unchanged." -Level "WARN"
                $Stats.Warnings++
            }
            continue
        }

        # 4. LEGACY ACCOUNTS (v2.x): same first/last name in the department OU, no employeeID yet.
        $TargetOUExists = Test-ADObjectExists -DistinguishedName $TargetOU
        if ($TargetOUExists) {
            $LdapFirst = ConvertTo-LdapEscaped $FirstName
            $LdapLast  = ConvertTo-LdapEscaped $LastName
            $LegacyCandidates = @(Get-ADUser -LDAPFilter "(&(objectCategory=person)(objectClass=user)(givenName=$LdapFirst)(sn=$LdapLast)(!(employeeID=*)))" `
                                             -SearchBase $TargetOU -SearchScope OneLevel -ErrorAction Stop)

            if ($LegacyCandidates.Count -gt 1) {
                Write-Log -Message "EmployeeID '$EmployeeID': $($LegacyCandidates.Count) legacy accounts match '$FirstName $LastName' in '$Department'. Ambiguous, resolve manually." -Level "ERROR"
                $Stats.Errors++
                continue
            }

            if ($LegacyCandidates.Count -eq 1) {
                $Legacy = $LegacyCandidates[0]

                if (-not $AdoptLegacyAccounts) {
                    Write-Log -Message "EmployeeID '$EmployeeID': legacy account '$($Legacy.SamAccountName)' (no EmployeeID) matches '$FirstName $LastName'. Skipped to avoid a duplicate; re-run with -AdoptLegacyAccounts after reviewing it." -Level "WARN"
                    $Stats.Warnings++
                    continue
                }

                Write-Log -Message "Adopting legacy account '$($Legacy.SamAccountName)' -> EmployeeID '$EmployeeID'" -Level "ACTION"
                if ($PSCmdlet.ShouldProcess($Legacy.SamAccountName, "Set EmployeeID '$EmployeeID'")) {
                    Set-ADUser -Identity $Legacy.DistinguishedName -EmployeeID $EmployeeID -ErrorAction Stop
                    Write-Log -Message "Account '$($Legacy.SamAccountName)' now carries EmployeeID '$EmployeeID'." -Level "SUCCESS"
                    $Stats.Adopted++
                }
                else {
                    Write-Log -Message "Dry-run: would stamp EmployeeID '$EmployeeID' on '$($Legacy.SamAccountName)'." -Level "INFO"
                }
                continue
            }
        }

        # 5. Ensure the department OU exists (a failure here only skips this row)
        if (-not $TargetOUExists) {
            Write-Log -Message "Department OU '$Department' not found. Creating it..." -Level "ACTION"
            if ($PSCmdlet.ShouldProcess($TargetOU, 'Create department OU')) {
                New-ADOrganizationalUnit -Name $Department -Path $BaseOU -ProtectedFromAccidentalDeletion $true -ErrorAction Stop
                Write-Log -Message "OU '$Department' created successfully." -Level "SUCCESS"
            }
        }

        # 6. The name is only a label now: just find one that is free.
        $Free = Get-FreeSamAccountName -BaseName $BaseSam -UpnSuffix $UPNSuffix
        $sAMAccountName = $Free.SamAccountName
        $DisplayName    = if ($Free.Counter -eq 0) { "$FirstName $LastName" } else { "$FirstName $LastName $($Free.Counter)" }
        if ($Free.Counter -gt 0) {
            Write-Log -Message "Username '$BaseSam' is taken; EmployeeID '$EmployeeID' will use '$sAMAccountName'." -Level "INFO"
        }

        # 7. Provision the new user account
        Write-Log -Message "Provisioning new user account: $sAMAccountName (EmployeeID $EmployeeID, $Department)" -Level "ACTION"

        $PlainPassword  = New-SecurePassword
        $SecurePassword = ConvertTo-SecureString $PlainPassword -AsPlainText -Force

        $NewUserParams = @{
            Name                  = $DisplayName
            DisplayName           = $DisplayName
            GivenName             = $FirstName
            Surname               = $LastName
            Department            = $Department
            EmployeeID            = $EmployeeID
            SamAccountName        = $sAMAccountName
            UserPrincipalName     = "$sAMAccountName@$UPNSuffix"
            Path                  = $TargetOU
            AccountPassword       = $SecurePassword
            ChangePasswordAtLogon = $true
            Enabled               = $true
        }
        if ($Title)  { $NewUserParams.Title  = $Title }
        if ($Office) { $NewUserParams.Office = $Office }

        if ($PSCmdlet.ShouldProcess("$sAMAccountName (EmployeeID $EmployeeID)", "Create AD user in $TargetOU")) {
            New-ADUser @NewUserParams -ErrorAction Stop
            Write-Log -Message "User '$sAMAccountName' created successfully." -Level "SUCCESS"
            $Stats.Created++

            # SECURITY NOTE: the temporary password is NOT written to onboarding.log.
            # It goes to a separate file so the audit log can be shared safely.
            # PRODUCTION RECOMMENDATION: replace with Azure Key Vault or encrypted delivery.
            try {
                Write-Credential -EmployeeID $EmployeeID -SamAccountName $sAMAccountName -Password $PlainPassword
            }
            catch {
                Write-Log -Message "User '$sAMAccountName' was created but its credential could not be saved ($($_.Exception.Message)). Reset the password manually." -Level "ERROR"
                $Stats.Errors++
            }
        }
        else {
            Write-Log -Message "Dry-run: would create '$sAMAccountName' (EmployeeID $EmployeeID) in '$TargetOU'." -Level "INFO"
        }
    }
    catch {
        Write-Log -Message "Row ${Row} (EmployeeID '$EmployeeID'): unexpected error. $($_.Exception.Message)" -Level "ERROR"
        $Stats.Errors++
    }
}

Write-Log -Message "Summary: Created=$($Stats.Created) Adopted=$($Stats.Adopted) Skipped=$($Stats.Skipped) Warnings=$($Stats.Warnings) Errors=$($Stats.Errors)" -Level "INFO"
Write-Log -Message "Corporate Onboarding Script completed.`n" -Level "SUCCESS"

if ($Stats.Errors -gt 0) { exit 1 }
exit 0