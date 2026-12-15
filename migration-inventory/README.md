# Tenant and identity inventory (read-only, Azure Cloud Shell)

| Script | Ticket | Output CSVs |
|---|---|---|
| tenant-inventory.sh | Tenant, management group, and subscription inventory | Tenant_Info, Tenant_Domains, Tenant_Licenses, Subscriptions, ManagementGroups |
| identity-secrets-inventory.sh | Service principals, managed identities, secrets, and certificates | App_Registrations, Service_Principals, Managed_Identities, Credentials, ServicePrincipal_Roles, KeyVault_Contents |
| tenant-mg-chain.kql | Fallback if the management group hierarchy is not readable | Resource Graph Explorer CSV |

- Read-only: only GET and list calls. No secret, key, or certificate values are read. Secret hints are not exported.
- Anything that cannot be read is written as an ERROR row or a "No access" / "Blocked by vault firewall" status, never left blank.
- Status values: Expired, Expires within 30 days, Expires within 90 days, OK, No expiry, Managed by Azure, Managed by Microsoft.
- Errors are logged to tenant_inventory_errors.log and identity_inventory_errors.log in the Cloud Shell home folder.
