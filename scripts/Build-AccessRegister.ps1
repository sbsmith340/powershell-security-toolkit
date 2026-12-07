<#
.SYNOPSIS
    Builds a Reconciled Access Register: Identity Inventory vs. Microsoft Entra ID vs. Azure RBAC.

.DESCRIPTION
    READ-ONLY. This script only runs Get-* cmdlets and Graph GET requests. It makes no changes to
    Entra ID, Azure, or any user/role/group.

    What it collects:
      1. All Entra users (members + guests) with enabled state, last sign-in, licenses, employeeId.
      2. Transitive group memberships for every user.
      3. Entra directory role assignments (active + PIM-eligible), expanded through role-assignable groups.
      4. Azure RBAC assignments for every enabled subscription (incl. inherited Root/MG assignments),
         plus PIM-eligible Azure assignments, expanded through groups to the effective user.
      5. Non-human identities (service principals, managed identities, deleted/unknown principals)
         that hold directory roles or Azure RBAC - these need special handling in a tenant move.

    Then it reconciles everything against an identity inventory CSV (HR roster / migration list)
    and produces one register row per identity with findings and blank reviewer columns.

.PARAMETER TenantId
    Tenant GUID (or verified domain) of the tenant you are assessing.

.PARAMETER TenantLabel
    Friendly name used in output folder/file names, e.g. SourceCo or TargetCo.

.PARAMETER InventoryCsv
    Optional. Path to the identity inventory CSV. If omitted, Entra becomes the baseline and the
    inventory-match columns are left blank.

.PARAMETER InvUpnColumn / InvEmployeeIdColumn / InvStatusColumn / InvMovingColumn
    Column names in your inventory CSV. Defaults: UPN, EmployeeId, Status, MovingToTarget.
    Matching order: UPN -> primary mail -> EmployeeId.

.PARAMETER InactiveStatusValues
    Inventory status values that mean the person should NOT have an enabled account.

.PARAMETER StaleDays
    Enabled accounts with no sign-in in this many days are flagged STALE_ACCOUNT. Default 90.

.EXAMPLE
    .\Build-AccessRegister.ps1 -TenantId 'contoso.com' -TenantLabel Source `
        -InventoryCsv 'C:\Migration\Inventory\Identity_Inventory.csv'

.NOTES
    Run from: PowerShell 7+ on an admin workstation.
    Minimum roles: Entra "Global Reader" (Graph reads + sign-in activity) and Azure "Reader"
    on the subscriptions or root management group (to read role assignments).
    Sign-in activity requires Entra ID P1/P2 in the tenant; the script continues without it if absent.
    Required modules (install once, CurrentUser scope is fine):
      Install-Module Microsoft.Graph.Authentication, Microsoft.Graph.Users, Microsoft.Graph.Groups,
                     Microsoft.Graph.Identity.Governance, Microsoft.Graph.Identity.DirectoryManagement,
                     Az.Accounts, Az.Resources -Scope CurrentUser
      Optional (single .xlsx output): Install-Module ImportExcel -Scope CurrentUser

    OUTPUT SENSITIVITY: The register is a map of who holds privileged access. Store it in a
    restricted location (ticket attachment / restricted SharePoint library), not email.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$TenantId,
    [string]$TenantLabel = 'Source',
    [string]$InventoryCsv,
    [string]$InvUpnColumn = 'UPN',
    [string]$InvEmployeeIdColumn = 'EmployeeId',
    [string]$InvStatusColumn = 'Status',
    [string]$InvMovingColumn = 'MovingToTarget',
    [string[]]$InactiveStatusValues = @('Terminated', 'Inactive', 'Separated', 'Offboarded'),
    [int]$StaleDays = 90,
    [string]$OutputRoot = 'C:\Migration\AccessRegister',
    # Connect using only the Graph permissions already consented in the tenant (no consent prompt).
    # Sections whose permission is missing are skipped with a warning instead of stopping the run.
    [switch]$UseExistingConsent
)

$ErrorActionPreference = 'Stop'
$runTime = Get-Date
$stamp   = $runTime.ToString('yyyyMMdd_HHmm')
$outDir  = Join-Path $OutputRoot "$($TenantLabel)_$stamp"
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
Start-Transcript -Path (Join-Path $outDir 'run_transcript.txt') | Out-Null

#region ---------- Prerequisites & connection ----------
$required = 'Microsoft.Graph.Authentication', 'Microsoft.Graph.Users', 'Microsoft.Graph.Groups',
            'Microsoft.Graph.Identity.Governance', 'Microsoft.Graph.Identity.DirectoryManagement',
            'Az.Accounts', 'Az.Resources'
$missing = $required | Where-Object { -not (Get-Module -ListAvailable -Name $_) }
if ($missing) {
    Stop-Transcript | Out-Null
    throw "Missing modules: $($missing -join ', '). Install with: Install-Module $($missing -join ', ') -Scope CurrentUser"
}

Write-Host "Connecting to Microsoft Graph ($TenantId)..." -ForegroundColor Cyan
$graphScopes = 'User.Read.All', 'Group.Read.All', 'Directory.Read.All', 'RoleManagement.Read.Directory', 'AuditLog.Read.All'
if ($UseExistingConsent) {
    Connect-MgGraph -TenantId $TenantId -NoWelcome
} else {
    Connect-MgGraph -TenantId $TenantId -NoWelcome -Scopes $graphScopes
}
$grantedScopes = @((Get-MgContext).Scopes)
Write-Host "      Graph permissions in this session: $($grantedScopes -join ', ')"
$missingScopes = @($graphScopes | Where-Object { $_ -notin $grantedScopes })
if ($missingScopes) {
    Write-Warning "Not consented: $($missingScopes -join ', '). Sections that need them may be partial or skipped (Directory.Read.All alone covers users, groups and directory roles; AuditLog.Read.All is needed for last sign-in)."
}
Write-Host "Connecting to Azure ($TenantId)..." -ForegroundColor Cyan
Connect-AzAccount -TenantId $TenantId | Out-Null
#endregion

#region ---------- Reference data ----------
# Directory roles treated as Tier 0 (full tenant control or path to it)
$tier0DirRoles = @(
    'Global Administrator', 'Privileged Role Administrator', 'Privileged Authentication Administrator',
    'Hybrid Identity Administrator', 'Partner Tier2 Support', 'Security Administrator',
    'Conditional Access Administrator', 'Application Administrator', 'Cloud Application Administrator',
    'User Administrator', 'Authentication Administrator', 'Intune Administrator', 'Exchange Administrator',
    'SharePoint Administrator'
)
# Read-only directory roles that are NOT flagged as admin
$readOnlyDirRoles = @('Directory Readers', 'Global Reader', 'Reports Reader', 'Message Center Reader',
                      'Security Reader', 'Usage Summary Reports Reader')
# Azure roles that can change resources or grant access
$privAzRoles = @('Owner', 'Contributor', 'User Access Administrator',
                 'Role Based Access Control Administrator', 'Key Vault Administrator')

$principalCache   = @{}
$groupMemberCache = @{}

function Resolve-Principal {
    param([string]$Id)
    if ([string]::IsNullOrWhiteSpace($Id)) { return $null }
    if ($principalCache.ContainsKey($Id)) { return $principalCache[$Id] }
    try {
        $o = Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/directoryObjects/$Id" -ErrorAction Stop
        $r = [pscustomobject]@{
            Id          = $Id
            Type        = ($o['@odata.type'] -replace '#microsoft.graph.', '')
            DisplayName = $o['displayName']
            UPN         = $o['userPrincipalName']
            SPType      = $o['servicePrincipalType']   # Application / ManagedIdentity / Legacy
        }
    } catch {
        $r = [pscustomobject]@{ Id = $Id; Type = 'Unknown/Deleted'; DisplayName = ''; UPN = ''; SPType = '' }
    }
    $principalCache[$Id] = $r
    return $r
}

function Get-GroupUserIds {
    param([string]$GroupId)
    if (-not $groupMemberCache.ContainsKey($GroupId)) {
        try {
            $groupMemberCache[$GroupId] = @(
                Get-MgGroupTransitiveMember -GroupId $GroupId -All |
                    Where-Object { $_.AdditionalProperties['@odata.type'] -eq '#microsoft.graph.user' } |
                    Select-Object -ExpandProperty Id
            )
        } catch {
            Write-Warning "Could not expand group $GroupId : $($_.Exception.Message)"
            $groupMemberCache[$GroupId] = @()
        }
    }
    return $groupMemberCache[$GroupId]
}

function Get-ScopeLevel {
    param([string]$Scope)
    if ($Scope -eq '/') { return 'Root' }
    if ($Scope -match '^/providers/Microsoft\.Management/managementGroups/') { return 'ManagementGroup' }
    if ($Scope -match '^/subscriptions/[^/]+$') { return 'Subscription' }
    if ($Scope -match '^/subscriptions/[^/]+/resourceGroups/[^/]+$') { return 'ResourceGroup' }
    return 'Resource'
}

function Limit-Text {
    param([string]$Text, [int]$Max = 2000)   # keeps Excel cells well under the 32,767-char limit
    if ($Text.Length -le $Max) { return $Text }
    return $Text.Substring(0, $Max) + ' ...[truncated]'
}

# SKU id -> friendly part number
$skuMap = @{}
try { Get-MgSubscribedSku -All | ForEach-Object { $skuMap[[string]$_.SkuId] = $_.SkuPartNumber } }
catch { Write-Warning "Could not read subscribed SKUs: $($_.Exception.Message)" }
#endregion

#region ---------- 1. Entra users ----------
Write-Host "[1/5] Exporting Entra users..." -ForegroundColor Cyan
$userProps = 'id', 'displayName', 'userPrincipalName', 'mail', 'accountEnabled', 'userType', 'jobTitle',
             'department', 'employeeId', 'createdDateTime', 'onPremisesSyncEnabled', 'assignedLicenses',
             'signInActivity'
$signInAvailable = $true
try {
    $users = Get-MgUser -All -Property ($userProps -join ',')
} catch {
    Write-Warning "signInActivity unavailable (needs Entra P1/P2 + AuditLog.Read.All). Continuing without last sign-in. Detail: $($_.Exception.Message)"
    $signInAvailable = $false
    $users = Get-MgUser -All -Property (($userProps | Where-Object { $_ -ne 'signInActivity' }) -join ',')
}

$userById = @{}
$userRows = foreach ($u in $users) {
    $userById[$u.Id] = $u
    $last = $null
    if ($signInAvailable -and $u.SignInActivity) {
        $last = @($u.SignInActivity.LastSignInDateTime, $u.SignInActivity.LastNonInteractiveSignInDateTime) |
                Where-Object { $_ } | Sort-Object -Descending | Select-Object -First 1
    }
    [pscustomobject]@{
        ObjectId        = $u.Id
        DisplayName     = $u.DisplayName
        UPN             = $u.UserPrincipalName
        Mail            = $u.Mail
        UserType        = $u.UserType
        AccountEnabled  = $u.AccountEnabled
        EmployeeId      = $u.EmployeeId
        JobTitle        = $u.JobTitle
        Department      = $u.Department
        Created         = $u.CreatedDateTime
        SyncedFromOnPrem= [bool]$u.OnPremisesSyncEnabled
        Licenses        = (($u.AssignedLicenses | ForEach-Object { $k = [string]$_.SkuId; if ($skuMap[$k]) { $skuMap[$k] } else { $k } }) -join '; ')
        LastSignIn      = $last
        DaysSinceSignIn = if ($last) { [int]($runTime - [datetime]$last).TotalDays } else { $null }
    }
}
Write-Host "      $($userRows.Count) users."
#endregion

#region ---------- 2. Group memberships ----------
Write-Host "[2/5] Exporting transitive group memberships..." -ForegroundColor Cyan
$i = 0
$groupRows = foreach ($u in $users) {
    $i++
    Write-Progress -Activity 'Group memberships' -Status $u.UserPrincipalName -PercentComplete (($i / [math]::Max($users.Count,1)) * 100)
    try {
        Get-MgUserTransitiveMemberOf -UserId $u.Id -All |
            Where-Object { $_.AdditionalProperties['@odata.type'] -eq '#microsoft.graph.group' } |
            ForEach-Object {
                [pscustomobject]@{
                    UserObjectId = $u.Id
                    UPN          = $u.UserPrincipalName
                    GroupId      = $_.Id
                    GroupName    = $_.AdditionalProperties['displayName']
                    SecurityEnabled = $_.AdditionalProperties['securityEnabled']
                    GroupTypes   = (@($_.AdditionalProperties['groupTypes']) -join ',')
                }
            }
    } catch { Write-Warning "Memberships failed for $($u.UserPrincipalName): $($_.Exception.Message)" }
}
Write-Progress -Activity 'Group memberships' -Completed
$groupsByUser = $groupRows | Group-Object UserObjectId -AsHashTable -AsString
if (-not $groupsByUser) { $groupsByUser = @{} }
#endregion

#region ---------- 3. Entra directory roles ----------
Write-Host "[3/5] Exporting Entra directory role assignments (active + eligible)..." -ForegroundColor Cyan
$roleName = @{}
$dirAssignments = @()
try {
    Get-MgRoleManagementDirectoryRoleDefinition -All | ForEach-Object { $roleName[$_.Id] = $_.DisplayName }
    $dirAssignments += Get-MgRoleManagementDirectoryRoleAssignment -All |
        ForEach-Object { [pscustomobject]@{ Kind = 'Active'; PrincipalId = $_.PrincipalId; RoleDefinitionId = $_.RoleDefinitionId; Scope = $_.DirectoryScopeId } }
} catch { Write-Warning "Directory role assignments not readable with current permissions - DirectoryRoles tab will be empty: $($_.Exception.Message)" }
try {
    $dirAssignments += Get-MgRoleManagementDirectoryRoleEligibilitySchedule -All |
        ForEach-Object { [pscustomobject]@{ Kind = 'Eligible (PIM)'; PrincipalId = $_.PrincipalId; RoleDefinitionId = $_.RoleDefinitionId; Scope = $_.DirectoryScopeId } }
} catch { Write-Warning "PIM eligible directory roles not readable (PIM not licensed or no permission): $($_.Exception.Message)" }

$dirRoleRows = foreach ($a in $dirAssignments) {
    $p    = Resolve-Principal $a.PrincipalId
    $role = if ($roleName[$a.RoleDefinitionId]) { $roleName[$a.RoleDefinitionId] } else { $a.RoleDefinitionId }
    $tier = if ($role -in $tier0DirRoles) { 'Tier0' } elseif ($role -in $readOnlyDirRoles) { 'ReadOnly' } else { 'Admin' }
    $base = @{ AssignmentKind = $a.Kind; RoleName = $role; RoleTier = $tier; DirectoryScope = $a.Scope
               PrincipalType = $p.Type; PrincipalName = $p.DisplayName; PrincipalId = $a.PrincipalId; SPType = $p.SPType }
    if ($p.Type -eq 'group') {
        foreach ($uid in (Get-GroupUserIds $a.PrincipalId)) {
            [pscustomobject]($base + @{ ViaGroup = $p.DisplayName; EffectiveUserId = $uid; EffectiveUPN = $userById[$uid].UserPrincipalName })
        }
    } else {
        [pscustomobject]($base + @{ ViaGroup = ''; EffectiveUserId = $(if ($p.Type -eq 'user') { $a.PrincipalId } else { '' }); EffectiveUPN = $p.UPN })
    }
}
#endregion

#region ---------- 4. Azure RBAC ----------
Write-Host "[4/5] Exporting Azure RBAC across subscriptions..." -ForegroundColor Cyan
$subs = @(Get-AzSubscription -TenantId $TenantId | Where-Object { $_.State -eq 'Enabled' })
Write-Host "      $($subs.Count) enabled subscriptions."

$rbacRaw = foreach ($s in $subs) {
    Set-AzContext -SubscriptionId $s.Id -TenantId $TenantId | Out-Null
    # Returns assignments at subscription, RG and resource scope, plus inherited Root/MG assignments
    foreach ($ra in (Get-AzRoleAssignment)) {
        [pscustomobject]@{
            Kind = 'Active'; SubscriptionName = $s.Name; SubscriptionId = $s.Id
            Scope = $ra.Scope; RoleName = $ra.RoleDefinitionName; PrincipalId = $ra.ObjectId
            AzObjectType = $ra.ObjectType; AzDisplayName = $ra.DisplayName; AzSignInName = $ra.SignInName
            RoleAssignmentId = $ra.RoleAssignmentId; Condition = $ra.Condition
        }
    }
    try {
        foreach ($e in (Get-AzRoleEligibilitySchedule -Scope "/subscriptions/$($s.Id)")) {
            [pscustomobject]@{
                Kind = 'Eligible (PIM)'; SubscriptionName = $s.Name; SubscriptionId = $s.Id
                Scope = $e.Scope; RoleName = $e.RoleDefinitionDisplayName; PrincipalId = $e.PrincipalId
                AzObjectType = $e.PrincipalType; AzDisplayName = $e.PrincipalDisplayName; AzSignInName = $e.PrincipalEmail
                RoleAssignmentId = $e.Id; Condition = $e.Condition
            }
        }
    } catch { Write-Verbose "No PIM eligibility readable for $($s.Name): $($_.Exception.Message)" }
}

$rbacRows = foreach ($r in $rbacRaw) {
    $p = Resolve-Principal $r.PrincipalId
    $pType = if ($p.Type -ne 'Unknown/Deleted') { $p.Type } elseif ($r.AzObjectType) { "$($r.AzObjectType) (not in directory)" } else { 'Unknown/Deleted' }
    $base = @{
        AssignmentKind = $r.Kind; SubscriptionName = $r.SubscriptionName; SubscriptionId = $r.SubscriptionId
        Scope = $r.Scope; ScopeLevel = (Get-ScopeLevel $r.Scope)
        Inherited = -not ($r.Scope -like "/subscriptions/$($r.SubscriptionId)*")
        RoleName = $r.RoleName; Privileged = ($r.RoleName -in $privAzRoles)
        PrincipalType = $pType; PrincipalName = $(if ($p.DisplayName) { $p.DisplayName } else { $r.AzDisplayName })
        PrincipalId = $r.PrincipalId; SPType = $p.SPType; RoleAssignmentId = $r.RoleAssignmentId
        HasCondition = [bool]$r.Condition
    }
    if ($p.Type -eq 'group') {
        foreach ($uid in (Get-GroupUserIds $r.PrincipalId)) {
            [pscustomobject]($base + @{ ViaGroup = $p.DisplayName; EffectiveUserId = $uid; EffectiveUPN = $userById[$uid].UserPrincipalName })
        }
    } else {
        [pscustomobject]($base + @{ ViaGroup = ''; EffectiveUserId = $(if ($p.Type -eq 'user') { $r.PrincipalId } else { '' }); EffectiveUPN = $(if ($p.UPN) { $p.UPN } else { $r.AzSignInName }) })
    }
}
#endregion

#region ---------- 5. Reconciliation ----------
Write-Host "[5/5] Reconciling against identity inventory..." -ForegroundColor Cyan
$inventory = @()
$invByUpn = @{}; $invByEmp = @{}
if ($InventoryCsv) {
    $inventory = @(Import-Csv -Path $InventoryCsv)
    if ($inventory.Count -eq 0) { throw "Inventory CSV '$InventoryCsv' has no rows." }
    $cols = $inventory[0].PSObject.Properties.Name
    if ($InvUpnColumn -notin $cols) { throw "Inventory column '$InvUpnColumn' not found. Columns present: $($cols -join ', ')" }
    $rowNum = 0
    foreach ($r in $inventory) {
        $rowNum++
        $r | Add-Member -NotePropertyName '_Row' -NotePropertyValue $rowNum -Force
        $k = "$($r.$InvUpnColumn)".Trim().ToLower()
        if ($k) { $invByUpn[$k] = $r }
        if ($InvEmployeeIdColumn -in $cols) { $e = "$($r.$InvEmployeeIdColumn)".Trim(); if ($e) { $invByEmp[$e] = $r } }
    }
}
$hasStatus = $InventoryCsv -and ($InvStatusColumn -in $inventory[0].PSObject.Properties.Name)
$hasMoving = $InventoryCsv -and ($InvMovingColumn -in $inventory[0].PSObject.Properties.Name)
$matchedRows = New-Object 'System.Collections.Generic.HashSet[int]'

$dirByUser  = $dirRoleRows | Where-Object EffectiveUserId | Group-Object EffectiveUserId -AsHashTable -AsString
$rbacByUser = $rbacRows    | Where-Object EffectiveUserId | Group-Object EffectiveUserId -AsHashTable -AsString
if (-not $dirByUser)  { $dirByUser  = @{} }
if (-not $rbacByUser) { $rbacByUser = @{} }

$actionFor = [ordered]@{
    'TERMINATED_BUT_ENABLED' = 'Disable account and remove access immediately; confirm with HR'
    'MISSING_IN_ENTRA'       = 'Confirm with HR/manager whether an account should exist; do not provision in the target tenant until resolved'
    'NOT_IN_INVENTORY'       = 'Identify owner; add to inventory or disable. Do not migrate until justified'
    'DISABLED_WITH_ACCESS'   = 'Remove residual role/RBAC assignments'
    'PERMANENT_TIER0_ROLE'   = 'Convert to PIM-eligible or remove; do not carry permanent Tier0 to the target tenant'
    'PRIVILEGED_AZURE_ROLE'  = 'Validate business need; map to least-privilege target-tenant role'
    'DIRECT_RBAC_ASSIGNMENT' = 'Replace direct assignment with group-based assignment in the target tenant'
    'STALE_ACCOUNT'          = 'Confirm still needed; disable if no business need'
    'GUEST_ACCOUNT'          = 'Confirm sponsor; guests are not migrated - re-invite in the target tenant only if required'
    'NO_SIGNIN_DATA'         = 'Sign-in data unavailable - verify activity manually'
}

$register = New-Object System.Collections.Generic.List[object]

foreach ($ur in $userRows) {
    # --- inventory match: UPN -> mail -> EmployeeId
    $inv = $null; $matchedOn = ''
    if ($InventoryCsv) {
        $upnKey  = "$($ur.UPN)".ToLower()
        $mailKey = "$($ur.Mail)".ToLower()
        if ($upnKey -and $invByUpn.ContainsKey($upnKey))        { $inv = $invByUpn[$upnKey];  $matchedOn = 'UPN' }
        elseif ($mailKey -and $invByUpn.ContainsKey($mailKey))  { $inv = $invByUpn[$mailKey]; $matchedOn = 'Mail' }
        elseif ($ur.EmployeeId -and $invByEmp.ContainsKey([string]$ur.EmployeeId)) { $inv = $invByEmp[[string]$ur.EmployeeId]; $matchedOn = 'EmployeeId' }
        if ($inv) { [void]$matchedRows.Add([int]$inv._Row) }
    }

    $dRoles = @($dirByUser[$ur.ObjectId])
    $aRoles = @($rbacByUser[$ur.ObjectId])
    $dRoles = @($dRoles | Where-Object { $_ })
    $aRoles = @($aRoles | Where-Object { $_ })
    $grps   = @($groupsByUser[$ur.ObjectId] | Where-Object { $_ })

    $dirText  = ($dRoles | ForEach-Object { "$($_.RoleName) [$($_.AssignmentKind)$(if ($_.ViaGroup) { " via $($_.ViaGroup)" })]" } | Sort-Object -Unique) -join '; '
    $rbacText = ($aRoles | ForEach-Object { "$($_.RoleName) @ $($_.ScopeLevel):$(($_.Scope -split '/')[-1]) ($($_.SubscriptionName)) [$($_.AssignmentKind)$(if ($_.ViaGroup) { " via $($_.ViaGroup)" })]" } | Sort-Object -Unique) -join '; '

    # --- findings
    $f = New-Object System.Collections.Generic.List[string]
    $invStatus = if ($inv -and $hasStatus) { "$($inv.$InvStatusColumn)".Trim() } else { '' }
    $isMember  = $ur.UserType -ne 'Guest'
    $hasAccess = ($dRoles.Count -gt 0 -or $aRoles.Count -gt 0)

    if ($ur.UserType -eq 'Guest') { $f.Add('GUEST_ACCOUNT') }
    if ($InventoryCsv -and -not $inv -and $isMember) { $f.Add('NOT_IN_INVENTORY') }
    if ($invStatus -and ($invStatus -in $InactiveStatusValues) -and $ur.AccountEnabled) { $f.Add('TERMINATED_BUT_ENABLED') }
    if (-not $ur.AccountEnabled -and $hasAccess) { $f.Add('DISABLED_WITH_ACCESS') }
    if ($dRoles | Where-Object { $_.RoleTier -eq 'Tier0' -and $_.AssignmentKind -eq 'Active' }) { $f.Add('PERMANENT_TIER0_ROLE') }
    if ($aRoles | Where-Object { $_.Privileged }) { $f.Add('PRIVILEGED_AZURE_ROLE') }
    if ($aRoles | Where-Object { -not $_.ViaGroup -and $_.AssignmentKind -eq 'Active' }) { $f.Add('DIRECT_RBAC_ASSIGNMENT') }
    if ($ur.AccountEnabled) {
        if (-not $signInAvailable) { $f.Add('NO_SIGNIN_DATA') }
        elseif ($null -eq $ur.DaysSinceSignIn -or $ur.DaysSinceSignIn -gt $StaleDays) { $f.Add('STALE_ACCOUNT') }
    }

    $ordered  = @($actionFor.Keys | Where-Object { $f -contains $_ })
    $severity = if ($ordered | Where-Object { $_ -in 'TERMINATED_BUT_ENABLED', 'PERMANENT_TIER0_ROLE', 'DISABLED_WITH_ACCESS' }) { 'High' }
                elseif ($ordered | Where-Object { $_ -in 'NOT_IN_INVENTORY', 'PRIVILEGED_AZURE_ROLE', 'STALE_ACCOUNT' }) { 'Medium' }
                elseif ($ordered.Count) { 'Low' } else { 'None' }

    $register.Add([pscustomobject][ordered]@{
        ReconStatus          = if (-not $InventoryCsv) { 'Entra only (no inventory supplied)' } elseif ($inv) { "Matched ($matchedOn)" } else { 'Entra only' }
        DisplayName          = $ur.DisplayName
        UPN                  = $ur.UPN
        Mail                 = $ur.Mail
        EmployeeId           = $ur.EmployeeId
        UserType             = $ur.UserType
        AccountEnabled       = $ur.AccountEnabled
        Department           = $ur.Department
        JobTitle             = $ur.JobTitle
        InventoryStatus      = $invStatus
        MovingToTarget          = if ($inv -and $hasMoving) { $inv.$InvMovingColumn } else { '' }
        LastSignIn           = $ur.LastSignIn
        DaysSinceSignIn      = $ur.DaysSinceSignIn
        Licenses             = $ur.Licenses
        GroupCount           = $grps.Count
        Groups               = Limit-Text (($grps.GroupName | Sort-Object -Unique) -join '; ')
        DirectoryRoles       = Limit-Text $dirText
        AzureRbacCount       = $aRoles.Count
        AzureRbac            = Limit-Text $rbacText
        Findings             = $ordered -join '; '
        Severity             = $severity
        RecommendedAction    = (($ordered | ForEach-Object { $actionFor[$_] }) -join ' | ')
        # --- reviewer columns (filled during access review)
        BusinessOwner        = ''
        Decision             = ''   # Keep / Modify / Remove / Migrate
        Target_Role       = ''
        Target_Groups     = ''
        Reviewer             = ''
        ReviewDate           = ''
        Notes                = ''
        EntraObjectId        = $ur.ObjectId
    })
}

# Inventory rows with no Entra account
if ($InventoryCsv) {
    foreach ($r in $inventory) {
        if ($matchedRows.Contains([int]$r._Row)) { continue }
        $invStatus = if ($hasStatus) { "$($r.$InvStatusColumn)".Trim() } else { '' }
        $isInactive = $invStatus -and ($invStatus -in $InactiveStatusValues)
        $register.Add([pscustomobject][ordered]@{
            ReconStatus = 'Inventory only'; DisplayName = ''; UPN = $r.$InvUpnColumn; Mail = ''
            EmployeeId = $(if ($InvEmployeeIdColumn -in $r.PSObject.Properties.Name) { $r.$InvEmployeeIdColumn } else { '' })
            UserType = ''; AccountEnabled = ''; Department = ''; JobTitle = ''
            InventoryStatus = $invStatus; MovingToTarget = $(if ($hasMoving) { $r.$InvMovingColumn } else { '' })
            LastSignIn = ''; DaysSinceSignIn = ''; Licenses = ''; GroupCount = 0; Groups = ''
            DirectoryRoles = ''; AzureRbacCount = 0; AzureRbac = ''
            Findings = $(if ($isInactive) { '' } else { 'MISSING_IN_ENTRA' })
            Severity = $(if ($isInactive) { 'None' } else { 'Medium' })
            RecommendedAction = $(if ($isInactive) { 'Inactive in inventory and no account - no action' } else { $actionFor['MISSING_IN_ENTRA'] })
            BusinessOwner = ''; Decision = ''; Target_Role = ''; Target_Groups = ''; Reviewer = ''; ReviewDate = ''; Notes = ''
            EntraObjectId = ''
        })
    }
}

# Non-human identities holding roles/RBAC (break or need re-creation on tenant transfer)
$nonHuman = @(
    $dirRoleRows | Where-Object { $_.PrincipalType -notin 'user', 'group' } | ForEach-Object {
        [pscustomobject][ordered]@{ Source = 'Entra directory role'; PrincipalType = $_.PrincipalType; SPType = $_.SPType
            PrincipalName = $_.PrincipalName; PrincipalId = $_.PrincipalId; Role = $_.RoleName; Scope = $_.DirectoryScope; Subscription = '' }
    }
    $rbacRows | Where-Object { $_.PrincipalType -notin 'user', 'group' } | ForEach-Object {
        [pscustomobject][ordered]@{ Source = 'Azure RBAC'; PrincipalType = $_.PrincipalType; SPType = $_.SPType
            PrincipalName = $_.PrincipalName; PrincipalId = $_.PrincipalId; Role = $_.RoleName; Scope = $_.Scope; Subscription = $_.SubscriptionName }
    }
) | ForEach-Object {
    $finding = if ($_.PrincipalType -like 'Unknown*' -or $_.PrincipalType -like '*not in directory*') { 'ORPHANED_ASSIGNMENT - principal deleted; remove' }
               elseif ($_.SPType -eq 'ManagedIdentity') { 'MANAGED_IDENTITY - breaks on subscription directory change; must re-enable/recreate and re-grant' }
               else { 'SERVICE_PRINCIPAL - app registration must be recreated in the target tenant; secrets/certs rotated' }
    $_ | Add-Member -NotePropertyName Finding -NotePropertyValue $finding -PassThru
}

# Summary
$summary = @(
    [pscustomobject]@{ Metric = 'Tenant'; Value = $TenantLabel }
    [pscustomobject]@{ Metric = 'Run time'; Value = $runTime.ToString('yyyy-MM-dd HH:mm') }
    [pscustomobject]@{ Metric = 'Inventory file'; Value = $(if ($InventoryCsv) { $InventoryCsv } else { '(none)' }) }
    [pscustomobject]@{ Metric = 'Sign-in data available'; Value = $signInAvailable }
    [pscustomobject]@{ Metric = 'Graph permissions missing'; Value = $(if ($missingScopes) { $missingScopes -join ', ' } else { '(none)' }) }
    [pscustomobject]@{ Metric = 'Entra users (members)'; Value = @($userRows | Where-Object UserType -ne 'Guest').Count }
    [pscustomobject]@{ Metric = 'Entra users (guests)'; Value = @($userRows | Where-Object UserType -eq 'Guest').Count }
    [pscustomobject]@{ Metric = 'Inventory rows'; Value = $inventory.Count }
    [pscustomobject]@{ Metric = 'Matched to inventory'; Value = $matchedRows.Count }
    [pscustomobject]@{ Metric = 'Subscriptions scanned'; Value = $subs.Count }
    [pscustomobject]@{ Metric = 'Directory role assignments (expanded)'; Value = @($dirRoleRows).Count }
    [pscustomobject]@{ Metric = 'Azure RBAC assignments (expanded)'; Value = @($rbacRows).Count }
    [pscustomobject]@{ Metric = 'Non-human identities with access'; Value = @($nonHuman).Count }
)
foreach ($k in $actionFor.Keys) {
    $summary += [pscustomobject]@{ Metric = "Finding: $k"; Value = @($register | Where-Object { $_.Findings -split '; ' -contains $k }).Count }
}
#endregion

#region ---------- Export ----------
$sets = [ordered]@{
    '00_Summary'                 = $summary
    '01_Access_Register'         = ($register | Sort-Object @{ e = { @{ High = 0; Medium = 1; Low = 2; None = 3 }[$_.Severity] } }, UPN)
    '02_Entra_Users'             = $userRows
    '03_Group_Memberships'       = $groupRows
    '04_Directory_Roles'         = $dirRoleRows
    '05_Azure_RBAC'              = $rbacRows
    '06_NonHuman_Identities'     = $nonHuman
}
foreach ($name in $sets.Keys) {
    $path = Join-Path $outDir "$($TenantLabel)_$name.csv"
    @($sets[$name]) | Export-Csv -Path $path -NoTypeInformation -Encoding UTF8
}

if (Get-Module -ListAvailable -Name ImportExcel) {
    $xlsx = Join-Path $outDir "$($TenantLabel)_Reconciled_Access_Register_$stamp.xlsx"
    foreach ($name in $sets.Keys) {
        $data = @($sets[$name])
        if ($data.Count -eq 0) { $data = @([pscustomobject]@{ Note = 'No rows' }) }
        $data | Export-Excel -Path $xlsx -WorksheetName ($name.Substring(3)) -AutoSize -AutoFilter -FreezeTopRow -BoldTopRow
    }
    Write-Host "Workbook: $xlsx" -ForegroundColor Green
} else {
    Write-Host "ImportExcel not installed - CSVs only. (Install-Module ImportExcel -Scope CurrentUser for a single .xlsx)" -ForegroundColor Yellow
}

Write-Host "`nDone. Output folder: $outDir" -ForegroundColor Green
$summary | Format-Table -AutoSize
Stop-Transcript | Out-Null
#endregion
