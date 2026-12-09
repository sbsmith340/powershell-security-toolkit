<#
.SYNOPSIS
    READ-ONLY. Exports every member user's Entra group memberships (including nested groups) to one CSV.

.DESCRIPTION
    One row per user: UPN, DisplayName, Groups ("; "-separated), GroupCount.
    Uses only Get-* cmdlets. Makes no changes. Can be run as a file or pasted into PowerShell 7.
    Requires: Microsoft.Graph.Authentication, Microsoft.Graph.Users modules; an admin who can consent to
    User.Read.All, Group.Read.All, Directory.Read.All (read-only) or has already consented.

.OUTPUT
    Desktop\UserGroups_<yyyyMMdd>.csv
#>
Connect-MgGraph -NoWelcome -Scopes User.Read.All, Group.Read.All, Directory.Read.All
$out   = Join-Path ([Environment]::GetFolderPath('Desktop')) ("UserGroups_{0}.csv" -f (Get-Date -Format yyyyMMdd))
$users = @(Get-MgUser -All -Property Id, UserPrincipalName, DisplayName, UserType | Where-Object { $_.UserType -ne 'Guest' })
$i = 0
$rows = foreach ($u in $users) {
    $i++
    Write-Progress -Activity 'Reading group memberships' -Status $u.UserPrincipalName -PercentComplete (($i / [math]::Max($users.Count, 1)) * 100)
    $groups = @(Get-MgUserTransitiveMemberOf -UserId $u.Id -All |
        Where-Object { $_.AdditionalProperties['@odata.type'] -eq '#microsoft.graph.group' } |
        ForEach-Object { $_.AdditionalProperties['displayName'] } | Sort-Object -Unique)
    [pscustomobject]@{ UPN = $u.UserPrincipalName; DisplayName = $u.DisplayName; Groups = ($groups -join '; '); GroupCount = $groups.Count }
}
Write-Progress -Activity 'Reading group memberships' -Completed
$rows | Export-Csv -Path $out -NoTypeInformation -Encoding UTF8
Write-Host "Saved $($rows.Count) users to $out" -ForegroundColor Green
