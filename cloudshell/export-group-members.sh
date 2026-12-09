# READ-ONLY. Paste into Azure Cloud Shell (Bash). Lists every Entra group and its direct members.
# Output: Karna_UserGroups_ByGroup.csv  (Group, GroupId, MemberType, MemberName, UPN)
out=Karna_UserGroups_ByGroup.csv
echo "Group,GroupId,MemberType,MemberName,UPN" > $out
while IFS=$'\t' read -r gid gname; do
  m=$(az ad group member list --group "$gid" --query '[].["@odata.type", displayName, userPrincipalName]' -o tsv < /dev/null)
  if [ -z "$m" ]; then echo "\"$gname\",\"$gid\",\"(no members)\",\"\",\"\"" >> $out; continue; fi
  while IFS=$'\t' read -r t n u; do
    echo "\"$gname\",\"$gid\",\"${t#\#microsoft.graph.}\",\"$n\",\"$u\"" >> $out
  done <<< "$m"
done < <(az ad group list --query "[].[id, displayName]" -o tsv)
wc -l $out
