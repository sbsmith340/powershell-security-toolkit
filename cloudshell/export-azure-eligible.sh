# READ-ONLY. Paste into Azure Cloud Shell (Bash).
# Exports every PIM-ELIGIBLE Azure role assignment at every level (subscription, resource group, resource)
# for all subscriptions you can read. Uses the Azure Resource Manager API (Reader access is enough).
# Output: Karna_Azure_AllSubs-Eligible.csv  (SignInName, DisplayName, ObjectType, RoleDefinitionName, Scope, MemberType, EndDateTime)
out=Karna_Azure_AllSubs-Eligible.csv
echo "SignInName,DisplayName,ObjectType,RoleDefinitionName,Scope,MemberType,EndDateTime" > $out
for sub in $(az account list --query "[].id" -o tsv); do
  echo "Reading eligible roles in subscription $sub ..."
  url="https://management.azure.com/subscriptions/$sub/providers/Microsoft.Authorization/roleEligibilityScheduleInstances?api-version=2020-10-01"
  while [ -n "$url" ]; do
    page=$(az rest --method get --url "$url" -o json < /dev/null) || { echo "  ERROR reading $sub"; break; }
    echo "$page" | jq -r '.value[] | [ (.properties.expandedProperties.principal.email // ""),
                                        (.properties.expandedProperties.principal.displayName // ""),
                                        (.properties.expandedProperties.principal.type // ""),
                                        (.properties.expandedProperties.roleDefinition.displayName // ""),
                                        (.properties.expandedProperties.scope.id // .properties.scope // ""),
                                        (.properties.memberType // ""),
                                        (.properties.endDateTime // "Permanent") ] | @csv' >> $out
    url=$(echo "$page" | jq -r '.nextLink // empty')
  done
done
echo "Done. Rows written (including header): $(wc -l < $out)"
echo "Your own eligible roles (should match PIM > My roles > Azure resources):"
grep -i "$(az account show --query user.name -o tsv)" $out || echo "  (none found for the signed-in account)"
