# Azure Resource Inventory + Resource Graph validation

Read-only. Builds a resource inventory from Azure Resource Graph (ARG), checks it against an
independent Azure Resource Manager (ARM) listing, and lines it up with a cost report that has
one row per resource group (subscription, resource group, resource group ID, cost, disposition).

## Files to produce (all in C:\Migration\ResourceInventory\)

| Source | Run | Save as |
|---|---|---|
| Resource Graph Explorer | 1-arg-resources.kql | Karna_ARG_Resources_<yyyymmdd>.csv |
| Resource Graph Explorer | 2-arg-resourcegroups.kql | Karna_ARG_ResourceGroups_<yyyymmdd>.csv |
| Resource Graph Explorer | 3-arg-migration-flags.kql | Karna_ARG_MigrationFlags_<yyyymmdd>.csv |
| Cloud Shell (Bash) | 4-arm-inventory.sh | Karna_ARM_Resources_<yyyymmdd>.csv and Karna_ARM_ResourceGroups_<yyyymmdd>.csv |
| Cost report (provided) | n/a | Karna_AzureCosts_<yyyymmdd>.csv or .xlsx, OR paste it into the workbook as a table named AzureCosts (use this when the file is encrypted) |

Only the ARG_Resources file is required. Missing optional files show "not loaded" instead of failing.

## Sheets (paste each 0x- file as one Blank Query, Close & Load, Ctrl+S)

| Query | What it shows |
|---|---|
| Azure_Resources | Every resource, its resource group's disposition and cost, migration flags, Confirmed_In_Azure_ARM |
| RG_Validation | Every resource group across Resource Graph, ARM and the cost report, with a Result |
| Resource_Count_Check | Resource counts by subscription and type, Resource Graph vs ARM |
| Resource_Mismatches | Resource IDs that appear in only one of the two sources |
| Migration_Flags | Resources that need special handling in a tenant move |
| Disposition_Summary | Resource groups, resources, flagged resources and cost per Keep / Delete / Keep-Customer |

Disposition values are grouped into Keep, Delete, Keep-Customer, Other (see detail), Not set,
or Conflicting (see detail). The full original text and any explanation column stay in Disposition_Detail.
Cost files with title rows above the headers are handled (.csv and .xlsx; first sheet with recognizable headers).
