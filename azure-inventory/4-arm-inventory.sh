# READ-ONLY. Paste into Azure Cloud Shell (Bash).
# Lists every resource and resource group directly from Azure Resource Manager (not from Resource Graph),
# so the Resource Graph inventory can be validated against an independent source.
# Output: ARM_Resources.csv and ARM_ResourceGroups.csv in your Cloud Shell home folder.
r=ARM_Resources.csv; g=ARM_ResourceGroups.csv
echo "SubscriptionId,ResourceGroup,Name,Type,Location,Id" > $r
echo "SubscriptionId,ResourceGroup,Location,Id" > $g
for sub in $(az account list --query "[].id" -o tsv); do
  echo "Reading subscription $sub ..."
  az resource list --subscription "$sub" -o json < /dev/null \
    | jq -r --arg s "$sub" '.[] | [ $s, (.resourceGroup // ""), (.name // ""), (.type // ""), (.location // ""), (.id // "") ] | @csv' >> $r \
    || echo "  ERROR listing resources in $sub"
  az group list --subscription "$sub" -o json < /dev/null \
    | jq -r --arg s "$sub" '.[] | [ $s, (.name // ""), (.location // ""), (.id // "") ] | @csv' >> $g \
    || echo "  ERROR listing resource groups in $sub"
done
echo "Done. Resources: $(( $(wc -l < $r) - 1 ))   Resource groups: $(( $(wc -l < $g) - 1 ))"
