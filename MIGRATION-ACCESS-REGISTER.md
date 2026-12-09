# Access register - copy/paste guide

Open each link, click **Raw**, Ctrl+A, Ctrl+C.

## 1. Collect data (Azure portal on the source-tenant laptop)
| What | Where to paste | Page |
|---|---|---|
| Group members for every group | Azure Cloud Shell (Bash) | `cloudshell/export-group-members.sh` |
| Every user's groups (optional) | Azure Cloud Shell (Bash) | `cloudshell/export-user-groups.sh` |
| Eligible (PIM) Azure roles at every level | Azure Cloud Shell (Bash) | `cloudshell/export-azure-eligible.sh` |
| Azure role assignments (evidence) | Resource Graph Explorer | `kql/azure-role-assignments.kql` |
| Subscription inventory | Resource Graph Explorer | `kql/azure-subscription-inventory.kql` |
| Key Vault permission model | Resource Graph Explorer | `kql/keyvault-permission-model.kql` |
| Key Vault access policies (only if any vault shows rbacEnabled = false) | Resource Graph Explorer | `kql/keyvault-access-policies.kql` |

Download Cloud Shell output: toolbar > Manage files > Download > type the file name.
Save everything into `C:\Migration\Consolidate\`.

## 2. Build the workbook (Excel: Data > Get Data > From Other Sources > Blank Query > Advanced Editor)
Paste each page, click Done, rename the query, then **Close & Load** and **Ctrl+S** after each one.

| Order | Page | Query / sheet name |
|---|---|---|
| 1 | `powerquery/00-Access_Register_AllInOne.pq` | Access_Register (load to `=$A$2`) |
| 2 | `powerquery/00-Azure_RBAC_Detail_AllInOne.pq` | Azure_RBAC_Detail |
| 3 | `powerquery/00-Entra_Roles_Detail_AllInOne.pq` | Entra_Roles_Detail |
| 4 | `powerquery/00-Group_Membership_Detail_AllInOne.pq` | Group_Membership_Detail |
| 5 | `powerquery/00-Azure_By_Subscription_AllInOne.pq` | Azure_By_Subscription |
| 6 | `powerquery/00-Column_Guide.pq` | Column_Guide |
| 7 | `powerquery/Access_Register_Column_Notes.txt` | Paste into row 1 of Access_Register, above Match_Status |

If you get "Formula.Firewall": File > Options and settings > Query Options > Privacy (Current Workbook) > Ignore the Privacy Levels.
After adding or replacing any CSV: Data > Refresh All.

## Files the queries read (by tag in the file name)
| Tag | File |
|---|---|
| `_HireRegister_` | Hire list (first name, last name) |
| `_EntraUsers_` | Entra > Users > Download users |
| `_Entra_RBAC_` | Entra role assignments, active + eligible |
| `_Azure_` | Azure IAM > Download role assignments, one per subscription |
| `_UserGroups_` | Cloud Shell group exports above |
| `_GroupMembers_<Group>_` | Optional per-group "Download members" files |
