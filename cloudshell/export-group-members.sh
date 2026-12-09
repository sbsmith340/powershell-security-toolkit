# READ-ONLY. Paste into Azure Cloud Shell (Bash). Lists every Entra group and its direct members.
# Output: Karna_UserGroups_ByGroup.csv  (Group, GroupId, MemberType, MemberName, UPN)
out=Karna_UserGroups_ByGroup.csv
echo "Group,GroupId,MemberType,MemberName,UPN" > $out
echo "Reading group list..."
az ad group list --query "[].[id, displayName]" -o tsv > groups.tsv
total=$(wc -l < groups.tsv); n=0
echo "Found $total groups. Reading members (about 1-2 seconds per group)..."
while IFS=$'\t' read -r gid gname; do
  n=$((n+1)); echo "[$n/$total] $gname"
  m=$(az ad group member list --group "$gid" --query '[].["@odata.type", displayName, userPrincipalName]' -o tsv < /dev/null)
  if [ -z "$m" ]; then echo "\"$gname\",\"$gid\",\"(no members)\",\"\",\"\"" >> $out; continue; fi
  while IFS=$'\t' read -r t mname u; do
    echo "\"$gname\",\"$gid\",\"${t#\#microsoft.graph.}\",\"$mname\",\"$u\"" >> $out
  done <<< "$m"
done < groups.tsv
echo "Done. Rows written (including header): $(wc -l < $out)"
