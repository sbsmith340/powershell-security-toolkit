# READ-ONLY. Paste into Azure Cloud Shell (Bash). Lists every member user and all their groups (nested included).
# Output: Karna_UserGroups_AzCLI.csv  (UPN, Groups separated by ;)
az ad user list --query "[?userType=='Member'].userPrincipalName" -o tsv > upns.txt
echo "UPN,Groups" > Karna_UserGroups_AzCLI.csv
while read -r u; do
  g=$(az ad user get-member-groups --id "$u" --query "[].displayName" -o tsv < /dev/null | paste -sd ';' -)
  echo "\"$u\",\"$g\"" >> Karna_UserGroups_AzCLI.csv
done < upns.txt
wc -l Karna_UserGroups_AzCLI.csv
