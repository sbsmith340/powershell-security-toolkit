# Access register - Power Query (Excel)

Builds a consolidated access register from portal exports with no scripts, no admin rights and no Graph consent.
Every query reads CSV files from `C:\Migration\Consolidate\` (edit `Root` in 01-Helpers to change it) and finds
each file by a tag in its name, so any prefix works (e.g. `Org_HireMatch_All_20261207.csv`).

| File tag | Contents |
|---|---|
| `_HireRegister_` | Hire/transfer list (needs first and last name columns; optional `Karna UPN` column to override a match) |
| `_EntraUsers_` | Entra admin center > Users > Download users |
| `_Entra_RBAC_` | Entra role assignments, active + eligible |
| `_Azure_` | Azure IAM "Download role assignments", one file per subscription |
| `_GroupMembers_<Group Name>_` | Optional: Entra group "Download members", one file per group |

**Quickest:** paste `00-Access_Register_AllInOne.pq` as a single Blank Query named `Access_Register` (and optionally `00-Azure_By_Subscription_AllInOne.pq`). It contains every other query inline.

Or create each file as an Excel Blank Query (Data > Get Data > From Other Sources > Blank Query > Advanced Editor),
in numeric order, and name the query after the file without the number (e.g. `Helpers`, `Azure_All`).
Load `Access_Register`, `Azure_By_Subscription` and `Azure_Group_Assignments` as tables; the rest as connections only.
