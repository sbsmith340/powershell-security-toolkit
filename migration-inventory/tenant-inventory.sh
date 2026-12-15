# READ-ONLY. Paste into Azure Cloud Shell (Bash).
# Tenant, management group, and subscription inventory.
# Writes 5 CSVs to your Cloud Shell home folder. Problems are logged to tenant_inventory_errors.log.
cd ~ || exit 1
ERR=tenant_inventory_errors.log; : > "$ERR"
TMP=$(mktemp -d)
C='def c: map(if . == null then "" else tostring end) | @csv;'

# Every item from a Graph or ARM list call, across all pages, one JSON object per line.
list_all() {
  local url="$1" page
  while [ -n "$url" ]; do
    page=$(az rest --method get --url "$url" -o json 2>>"$ERR" < /dev/null) || return 1
    jq -c '.value[]?' <<<"$page"
    url=$(jq -r '."@odata.nextLink" // .nextLink // empty' <<<"$page")
  done
}

TENANT=$(az account show --query tenantId -o tsv 2>>"$ERR" < /dev/null)
echo "Tenant: $TENANT"

# 1) Tenant
f=Karna_Tenant_Info.csv
echo "TenantId,DisplayName,Country,CreatedDateTime,TenantType,DirectorySyncEnabled,LastDirectorySync,DefaultDomain" > "$f"
echo "Reading tenant ..."
if list_all 'https://graph.microsoft.com/v1.0/organization?$select=id,displayName,countryLetterCode,createdDateTime,tenantType,onPremisesSyncEnabled,onPremisesLastSyncDateTime,verifiedDomains' > "$TMP/org.json"; then
  jq -r "$C"'[.id, .displayName, .countryLetterCode, .createdDateTime, .tenantType, (.onPremisesSyncEnabled // false),
         .onPremisesLastSyncDateTime, ([.verifiedDomains[]? | select(.isDefault == true) | .name] | first)] | c' "$TMP/org.json" >> "$f"
else echo '"ERROR: could not read tenant, see tenant_inventory_errors.log"' >> "$f"; fi

# 2) Domains
f=Karna_Tenant_Domains.csv
echo "Domain,IsDefault,IsInitial,IsVerified,AuthenticationType,SupportedServices" > "$f"
echo "Reading domains ..."
if list_all 'https://graph.microsoft.com/v1.0/domains' > "$TMP/domains.json"; then
  jq -r "$C"'[.id, .isDefault, .isInitial, .isVerified, .authenticationType, ((.supportedServices // []) | join("; "))] | c' "$TMP/domains.json" >> "$f"
else echo '"ERROR: could not read domains, see tenant_inventory_errors.log"' >> "$f"; fi

# 3) Licenses
f=Karna_Tenant_Licenses.csv
echo "SkuPartNumber,SkuId,Status,Purchased,Assigned,Available,Suspended,Warning,AppliesTo" > "$f"
echo "Reading licenses ..."
if list_all 'https://graph.microsoft.com/v1.0/subscribedSkus' > "$TMP/skus.json"; then
  jq -r "$C"'[.skuPartNumber, .skuId, .capabilityStatus, (.prepaidUnits.enabled // 0), (.consumedUnits // 0),
         ((.prepaidUnits.enabled // 0) - (.consumedUnits // 0)), (.prepaidUnits.suspended // 0), (.prepaidUnits.warning // 0), .appliesTo] | c' "$TMP/skus.json" >> "$f"
else echo '"ERROR: could not read licenses, see tenant_inventory_errors.log"' >> "$f"; fi

# 4) Subscriptions (offer type and partner tenants that manage them)
f=Karna_Subscriptions.csv
echo "SubscriptionName,SubscriptionId,State,OfferQuotaId,SpendingLimit,AuthorizationSource,ManagedByTenantIds,ManagedByTenantNames,TenantId,Tags" > "$f"
echo "Reading subscriptions ..."
if list_all 'https://management.azure.com/subscriptions?api-version=2022-12-01' > "$TMP/subs.json"; then
  # Try to name partner tenants. This lookup may not be permitted; IDs are kept either way.
  echo '{}' > "$TMP/tnames.json"
  for t in $(jq -r '.managedByTenants[]?.tenantId' "$TMP/subs.json" | sort -u); do
    if r=$(az rest --method get --url "https://graph.microsoft.com/v1.0/tenantRelationships/findTenantInformationByTenantId(tenantId='$t')" -o json 2>>"$ERR" < /dev/null); then
      n=$(jq -r '(.displayName // "") + (if .defaultDomainName then " (" + .defaultDomainName + ")" else "" end)' <<<"$r")
    else n="(name lookup not permitted)"; fi
    jq --arg k "$t" --arg v "$n" '.[$k] = $v' "$TMP/tnames.json" > "$TMP/t2.json" && mv "$TMP/t2.json" "$TMP/tnames.json"
  done
  jq -r --slurpfile tn "$TMP/tnames.json" "$C"'[.displayName, .subscriptionId, .state, .subscriptionPolicies.quotaId, .subscriptionPolicies.spendingLimit,
         .authorizationSource, ([.managedByTenants[]?.tenantId] | join("; ")), ([.managedByTenants[]?.tenantId | $tn[0][.] // ""] | join("; ")),
         .tenantId, (.tags // {} | tojson)] | c' "$TMP/subs.json" >> "$f"
else echo '"ERROR: could not read subscriptions, see tenant_inventory_errors.log"' >> "$f"; fi

# 5) Management group hierarchy (every group and subscription with its parent)
f=Karna_ManagementGroups.csv
echo "Type,Name,DisplayName,ParentName,ParentDisplayName" > "$f"
echo "Reading management groups ..."
if list_all 'https://management.azure.com/providers/Microsoft.Management/managementGroups?api-version=2021-04-01' > "$TMP/mgs.json"; then
  jq -s 'map({(.name): (.properties.displayName // .name)}) | add // {}' "$TMP/mgs.json" > "$TMP/mgnames.json"
  if list_all "https://management.azure.com/providers/Microsoft.Management/managementGroups/$TENANT/descendants?api-version=2021-04-01" > "$TMP/desc.json"; then
    jq -r --slurpfile mn "$TMP/mgnames.json" --arg root "$TENANT" -n "$C"'
      (["Management group", $root, ($mn[0][$root] // "Tenant Root Group"), "", ""] | c),
      (inputs | ((.properties.parent.id // "") | split("/") | last) as $p
        | [ (if ((.type // "") | ascii_downcase | test("subscriptions")) then "Subscription" else "Management group" end),
            .name, .properties.displayName, $p, ($mn[0][$p] // "") ] | c)' "$TMP/desc.json" >> "$f"
  else
    jq -r "$C"'["Management group", .name, .properties.displayName, "(hierarchy not readable)", ""] | c' "$TMP/mgs.json" >> "$f"
    echo "  Hierarchy not readable. Run tenant-mg-chain.kql in Resource Graph Explorer instead."
  fi
else echo '"ERROR: could not read management groups, see tenant_inventory_errors.log"' >> "$f"; fi

echo
for f in Karna_Tenant_Info.csv Karna_Tenant_Domains.csv Karna_Tenant_Licenses.csv Karna_Subscriptions.csv Karna_ManagementGroups.csv; do
  printf '%-30s %s rows\n' "$f" "$(( $(wc -l < "$f") - 1 ))"
done
[ -s "$ERR" ] && echo "Some calls failed: see $ERR" || echo "No errors."
rm -rf "$TMP"
