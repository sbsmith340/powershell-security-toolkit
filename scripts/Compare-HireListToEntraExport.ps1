<#
.SYNOPSIS
    Offline reconciliation: matches a hire/transfer list to an Entra ID user export by name and attaches
    each person's current directory roles and group memberships from Entra portal exports.

.DESCRIPTION
    NO Graph or Azure connection and no admin consent needed. Reads CSV files only and writes CSV
    (and .xlsx if the ImportExcel module is installed). Works with exports a Global Reader can download.

    Inputs:
      -HireListCsv         The hire/transfer list. Matched on first + last name.
      -EntraUsersCsv       Entra admin center > Users > All users > Download users.
      -RoleAssignmentsCsv  (optional) Entra admin center > Roles & admins > Download assignments.
      -GroupMembersFolder  (optional) Folder of group member exports (Groups > open group > Members >
                           Download members), one CSV per group, each file named after its group,
                           e.g. "Finance-Users.csv".

    Match statuses (one per hire-list row):
      Exact                 One account matches first + last name (or display name).
      Ambiguous             Several accounts share the name - pick the right one from Candidates.
      Likely (review)       One account with the same last name and first initial (nickname, e.g. Bob/Robert).
      Possible (review)     Several accounts with the same last name and first initial.
      No match              Nothing found - check for a name change or a missing account.

    Outputs:
      Register         One row per hire with match status, source account, roles, groups and flags.
      Group_Mapping    Every source group held by matched hires, with a blank target-group column.
                       Fill it in once and the mapping applies to everyone in that group.
      Role_Mapping     Every directory role held by matched hires, with a blank target column.

.EXAMPLE
    .\Compare-HireListToEntraExport.ps1 -HireListCsv .\hire_list.csv -EntraUsersCsv .\exportUsers.csv `
        -RoleAssignmentsCsv .\RoleAssignments.csv -GroupMembersFolder .\GroupExports

.NOTES
    Column names are matched case-insensitively and ignore extra spaces, so small header differences
    in the portal exports are tolerated. Defaults for the hire list match:
      first name, last name, EID# Assigned
    OUTPUT SENSITIVITY: contains names and privileged-access data. Store it in a restricted location.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$HireListCsv,
    [Parameter(Mandatory)][string]$EntraUsersCsv,
    [string]$RoleAssignmentsCsv,
    [string]$GroupMembersFolder,
    [string]$FirstNameColumn = 'first name',
    [string]$LastNameColumn = 'last name',
    [string]$HireIdColumn = 'EID# Assigned',
    [string]$OutputRoot = '.\HireReconciliation'
)

$ErrorActionPreference = 'Stop'
$stamp  = Get-Date -Format 'yyyyMMdd_HHmm'
$outDir = Join-Path $OutputRoot "HireRecon_$stamp"
New-Item -ItemType Directory -Path $outDir -Force | Out-Null

#region ---------- Helpers ----------
function Find-Column {
    # Returns the actual header name matching any candidate (case-insensitive, trimmed), or $null.
    param([object[]]$Rows, [string[]]$Candidates)
    if (-not $Rows -or $Rows.Count -eq 0) { return $null }
    $names = $Rows[0].PSObject.Properties.Name
    foreach ($c in $Candidates) {
        $hit = $names | Where-Object { ($_ -replace '\s+', ' ').Trim() -ieq ($c -replace '\s+', ' ').Trim() } | Select-Object -First 1
        if ($hit) { return $hit }
    }
    return $null
}

function Get-Value {
    param($Row, [string]$Column)
    if (-not $Column) { return '' }
    return ("$($Row.$Column)").Trim()
}

function Get-NameKey {
    # Lowercase, strip accents, keep letters only: "O'Brien-Smith" -> "obriensmith"
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return '' }
    $d = $Text.Normalize([System.Text.NormalizationForm]::FormD)
    $chars = $d.ToCharArray() | Where-Object { [System.Globalization.CharUnicodeInfo]::GetUnicodeCategory($_) -ne 'NonSpacingMark' }
    return ((-join $chars).ToLower() -replace '[^a-z]', '')
}

function Add-ToIndex {
    param([hashtable]$Index, [string]$Key, $Value)
    if (-not $Key) { return }
    if (-not $Index.ContainsKey($Key)) { $Index[$Key] = New-Object System.Collections.Generic.List[object] }
    $Index[$Key].Add($Value)
}

function Get-IndexHits {
    # Always returns an array (possibly empty) of the values stored under $Key.
    param([hashtable]$Index, [string]$Key)
    if (-not $Key -or -not $Index.ContainsKey($Key)) { return ,([object[]]@()) }
    return ,([object[]]$Index[$Key].ToArray())
}

function Import-RequiredCsv {
    param([string]$Path, [string]$Label)
    if (-not (Test-Path $Path)) { throw "$Label not found: $Path" }
    $rows = @(Import-Csv -Path $Path)
    if ($rows.Count -eq 0) { throw "$Label has no rows: $Path" }
    return $rows
}

$readOnlyRoles = @('Directory Readers', 'Global Reader', 'Reports Reader', 'Message Center Reader',
                   'Security Reader', 'Usage Summary Reports Reader')
#endregion

#region ---------- Load hire list ----------
$hires = Import-RequiredCsv $HireListCsv 'Hire list'
$hFirst  = Find-Column $hires @($FirstNameColumn, 'firstname', 'first')
$hLast   = Find-Column $hires @($LastNameColumn, 'lastname', 'last', 'surname')
$hId     = Find-Column $hires @($HireIdColumn, 'EID#', 'EID', 'Employee ID')
if (-not $hFirst -or -not $hLast) {
    throw "Hire list needs first and last name columns. Found: $($hires[0].PSObject.Properties.Name -join ', ')"
}
Write-Host "Hire list: $($hires.Count) rows (first='$hFirst', last='$hLast', id='$hId')" -ForegroundColor Cyan
#endregion

#region ---------- Load Entra user export ----------
$eu = Import-RequiredCsv $EntraUsersCsv 'Entra user export'
$cUpn   = Find-Column $eu @('userPrincipalName', 'User principal name', 'UPN')
$cDisp  = Find-Column $eu @('displayName', 'Display name', 'Name')
$cGiven = Find-Column $eu @('givenName', 'First name', 'Given name')
$cSur   = Find-Column $eu @('surname', 'Last name', 'Surname')
$cMail  = Find-Column $eu @('mail', 'Mail', 'Email')
$cOid   = Find-Column $eu @('id', 'objectId', 'Object ID', 'Object Id')
$cType  = Find-Column $eu @('userType', 'User type')
$cEnab  = Find-Column $eu @('accountEnabled', 'Account enabled', 'Account Enabled')
$cBlock = Find-Column $eu @('Block sign in', 'Block sign-in')
$cDept  = Find-Column $eu @('department', 'Department')
$cTitle = Find-Column $eu @('jobTitle', 'Job title')
if (-not $cUpn) { throw "Entra export has no userPrincipalName column. Found: $($eu[0].PSObject.Properties.Name -join ', ')" }

$users = foreach ($r in $eu) {
    $type = Get-Value $r $cType
    if ($type -ieq 'Guest') { continue }   # guests are never part of a staff transfer
    $enabled = if ($cEnab) { Get-Value $r $cEnab } elseif ($cBlock) { if ((Get-Value $r $cBlock) -ieq 'Yes' -or (Get-Value $r $cBlock) -ieq 'True') { 'False' } else { 'True' } } else { '' }
    [pscustomobject]@{
        UPN = Get-Value $r $cUpn; DisplayName = Get-Value $r $cDisp; Given = Get-Value $r $cGiven
        Surname = Get-Value $r $cSur; Mail = Get-Value $r $cMail; ObjectId = Get-Value $r $cOid
        Enabled = $enabled; Department = Get-Value $r $cDept; Title = Get-Value $r $cTitle
    }
}

$byFullName = @{}; $byDisplay = @{}; $bySurname = @{}
foreach ($u in $users) {
    Add-ToIndex $byFullName ((Get-NameKey $u.Given) + '|' + (Get-NameKey $u.Surname)) $u
    Add-ToIndex $byDisplay (Get-NameKey $u.DisplayName) $u
    Add-ToIndex $bySurname (Get-NameKey $u.Surname) $u
}
Write-Host "Entra export: $(@($users).Count) member accounts" -ForegroundColor Cyan
#endregion

#region ---------- Optional: role assignments ----------
$rolesByPrincipal = @{}
if ($RoleAssignmentsCsv) {
    $ra = Import-RequiredCsv $RoleAssignmentsCsv 'Role assignments export'
    $cRole  = Find-Column $ra @('Role', 'Role name', 'RoleName', 'Role definition', 'roleDefinitionName')
    $cPrin  = Find-Column $ra @('Principal name', 'PrincipalName', 'User principal name', 'userPrincipalName', 'Sign-in name', 'Principal', 'Member', 'Name', 'Display name')
    $cPType = Find-Column $ra @('Principal type', 'Type', 'Member type')
    $cState = Find-Column $ra @('Assignment type', 'State', 'Assignment state', 'Membership')
    if (-not $cRole -or -not $cPrin) {
        Write-Warning "Could not find role/principal columns in the role export. Found: $($ra[0].PSObject.Properties.Name -join ', '). Roles skipped."
    } else {
        foreach ($r in $ra) {
            $label = Get-Value $r $cRole
            $state = Get-Value $r $cState
            if ($state) { $label = "$label [$state]" }
            Add-ToIndex $rolesByPrincipal (Get-Value $r $cPrin).ToLower() ([pscustomobject]@{ Role = (Get-Value $r $cRole); Label = $label; PrincipalType = (Get-Value $r $cPType) })
        }
        Write-Host "Role assignments: $($ra.Count) rows" -ForegroundColor Cyan
    }
}
#endregion

#region ---------- Optional: group member exports ----------
$groupsByMember = @{}
if ($GroupMembersFolder) {
    if (-not (Test-Path $GroupMembersFolder)) { throw "Group members folder not found: $GroupMembersFolder" }
    $files = @(Get-ChildItem -Path $GroupMembersFolder -Filter *.csv -File)
    foreach ($f in $files) {
        $rows = @(Import-Csv -Path $f.FullName)
        if ($rows.Count -eq 0) { continue }
        $gName = $f.BaseName -replace '^(exportGroupMembers|GroupMembers)[_\- ]*', ''
        $gUpn = Find-Column $rows @('userPrincipalName', 'User principal name', 'UPN', 'Principal name', 'mail', 'Email')
        $gOid = Find-Column $rows @('id', 'objectId', 'Object ID', 'Object Id')
        foreach ($m in $rows) {
            foreach ($k in @((Get-Value $m $gUpn).ToLower(), (Get-Value $m $gOid).ToLower())) {
                if ($k) { Add-ToIndex $groupsByMember $k $gName }
            }
        }
    }
    Write-Host "Group exports: $($files.Count) groups" -ForegroundColor Cyan
}
#endregion

#region ---------- Match ----------
$register = New-Object System.Collections.Generic.List[object]
foreach ($h in $hires) {
    $first = Get-Value $h $hFirst
    $last  = Get-Value $h $hLast
    $fk = Get-NameKey $first; $lk = Get-NameKey $last

    # Windows PowerShell 5.1 (incl. ISE) throws "The argument types do not match" in loops when a
    # variable switches between $null / single object / array. Keep every lookup result an [object[]].
    $status = 'No match'
    [object[]]$found = @()
    [object[]]$exact = Get-IndexHits $byFullName "$fk|$lk"
    [object[]]$disp  = Get-IndexHits $byDisplay "$fk$lk"
    [object[]]$near  = @()
    if ($lk -and $fk) {
        $initial = $fk.Substring(0, 1)
        $near = @((Get-IndexHits $bySurname $lk) | Where-Object { (Get-NameKey $_.Given).StartsWith($initial) })
    }
    if ($exact.Count -eq 1)     { $status = 'Exact';             $found = $exact }
    elseif ($exact.Count -gt 1) { $status = 'Ambiguous';         $found = $exact }
    elseif ($disp.Count -eq 1)  { $status = 'Exact';             $found = $disp }
    elseif ($disp.Count -gt 1)  { $status = 'Ambiguous';         $found = $disp }
    elseif ($near.Count -eq 1)  { $status = 'Likely (review)';   $found = $near }
    elseif ($near.Count -gt 1)  { $status = 'Possible (review)'; $found = $near }

    $u = if ($found.Count -eq 1) { $found[0] } else { $null }
    [object[]]$roles = @(); [object[]]$groups = @()
    if ($u) {
        foreach ($k in @($u.UPN.ToLower(), $u.DisplayName.ToLower())) {
            if ($k -and $rolesByPrincipal.ContainsKey($k)) { $roles += $rolesByPrincipal[$k] }
        }
        foreach ($k in @($u.UPN.ToLower(), $u.ObjectId.ToLower())) {
            if ($k -and $groupsByMember.ContainsKey($k)) { $groups += $groupsByMember[$k] }
        }
    }
    $roleNames  = @($roles | ForEach-Object { $_.Role } | Sort-Object -Unique)
    $roleLabels = @($roles | ForEach-Object { $_.Label } | Sort-Object -Unique)
    $groupNames = @($groups | Sort-Object -Unique)

    $flags = New-Object System.Collections.Generic.List[string]
    if ($status -ne 'Exact') { $flags.Add('NEEDS_MANUAL_MATCH') }
    if ($u -and $u.Enabled -ieq 'False') { $flags.Add('DISABLED_IN_SOURCE') }
    if ($roleNames | Where-Object { $_ -notin $readOnlyRoles }) { $flags.Add('ADMIN_ROLE - do not carry over automatically') }

    $row = [ordered]@{}
    foreach ($p in $h.PSObject.Properties) { $row[$p.Name] = $p.Value }
    $row['MatchStatus']        = $status
    $row['Source_UPN']         = if ($u) { $u.UPN } else { '' }
    $row['Source_DisplayName'] = if ($u) { $u.DisplayName } else { '' }
    $row['Source_Enabled']     = if ($u) { $u.Enabled } else { '' }
    $row['Source_Department']  = if ($u) { $u.Department } else { '' }
    $row['Source_Title']       = if ($u) { $u.Title } else { '' }
    $row['Candidates']         = if ($found.Count -gt 1) { ($found | ForEach-Object { "$($_.DisplayName) <$($_.UPN)>" }) -join '; ' } else { '' }
    $row['Source_Roles']       = $roleLabels -join '; '
    $row['Source_Groups']      = $groupNames -join '; '
    $row['Flags']              = $flags -join '; '
    $row['Reviewer_Confirmed_UPN'] = ''
    $row['Notes']              = ''
    $row['_Groups']            = $groupNames      # internal, used for mapping tables
    $row['_Roles']             = $roleNames
    $register.Add([pscustomobject]$row)
}
#endregion

#region ---------- Mapping tables ----------
$hireLabel = { param($r) "$(Get-Value $r $hFirst) $(Get-Value $r $hLast)" }
$groupMap = $register | Where-Object { $_._Groups } | ForEach-Object { $r = $_; $_._Groups | ForEach-Object { [pscustomobject]@{ Group = $_; Person = (& $hireLabel $r) } } } |
    Group-Object Group | Sort-Object Count -Descending | ForEach-Object {
        [pscustomobject][ordered]@{
            Source_Group = $_.Name; Hires_In_Group = $_.Count
            Example_Members = (($_.Group | Select-Object -First 5).Person -join '; ')
            Target_Group = ''; Decision = ''; Notes = ''   # Decision: Map / Do not migrate / Review
        }
    }
$roleMap = $register | Where-Object { $_._Roles } | ForEach-Object { $r = $_; $_._Roles | ForEach-Object { [pscustomobject]@{ Role = $_; Person = (& $hireLabel $r) } } } |
    Group-Object Role | Sort-Object Count -Descending | ForEach-Object {
        [pscustomobject][ordered]@{
            Source_Role = $_.Name; Hires_With_Role = $_.Count; Who = (($_.Group.Person | Sort-Object -Unique) -join '; ')
            Target_Role = ''; Assign_Via_PIM = ''; Decision = ''; Notes = ''
        }
    }

$summary = @(
    [pscustomobject]@{ Metric = 'Hire list rows'; Value = $register.Count }
    'Exact', 'Ambiguous', 'Likely (review)', 'Possible (review)', 'No match' | ForEach-Object {
        $s = $_; [pscustomobject]@{ Metric = "Match: $s"; Value = @($register | Where-Object MatchStatus -eq $s).Count }
    }
    [pscustomobject]@{ Metric = 'Disabled in source'; Value = @($register | Where-Object { $_.Flags -like '*DISABLED_IN_SOURCE*' }).Count }
    [pscustomobject]@{ Metric = 'Hold an admin role'; Value = @($register | Where-Object { $_.Flags -like '*ADMIN_ROLE*' }).Count }
    [pscustomobject]@{ Metric = 'Distinct source groups to map'; Value = @($groupMap).Count }
    [pscustomobject]@{ Metric = 'Distinct roles to map'; Value = @($roleMap).Count }
)
#endregion

#region ---------- Export ----------
$registerOut = $register | Select-Object * -ExcludeProperty _Groups, _Roles
$sets = [ordered]@{ 'Summary' = $summary; 'Register' = $registerOut; 'Group_Mapping' = $groupMap; 'Role_Mapping' = $roleMap }
foreach ($name in $sets.Keys) {
    @($sets[$name]) | Export-Csv -Path (Join-Path $outDir "$name.csv") -NoTypeInformation -Encoding UTF8
}
if (Get-Module -ListAvailable -Name ImportExcel) {
    $xlsx = Join-Path $outDir "Hire_Reconciliation_$stamp.xlsx"
    foreach ($name in $sets.Keys) {
        $data = @($sets[$name]); if ($data.Count -eq 0) { $data = @([pscustomobject]@{ Note = 'No rows' }) }
        $data | Export-Excel -Path $xlsx -WorksheetName $name -AutoSize -AutoFilter -FreezeTopRow -BoldTopRow
    }
    Write-Host "Workbook: $xlsx" -ForegroundColor Green
}
Write-Host "`nDone. Output folder: $outDir" -ForegroundColor Green
$summary | Format-Table -AutoSize
#endregion
