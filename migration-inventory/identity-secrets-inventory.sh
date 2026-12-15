# READ-ONLY. Paste into Azure Cloud Shell (Bash).
# Inventory of app registrations, service principals, managed identities, their roles,
# secret and certificate expiry dates, and Key Vault contents (names and dates only).
# NO secret, key, or certificate VALUES are read or written. Secret "hints" are not exported.
# Writes 6 CSVs to your Cloud Shell home folder. Problems are logged to identity_inventory_errors.log.
cd ~ || exit 1
ERR=identity_inventory_errors.log; : > "$ERR"
TMP=$(mktemp -d)
D='def c: map(if . == null then "" else tostring end) | @csv;
def ts: if . == null or . == "" then null else (tostring | sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | fromdateiso8601) end;
def days: ts as $t | if $t == null then null else ((($t - now) / 86400) | floor) end;
def status: if . == null then "No expiry" elif . < 0 then "Expired" elif . <= 30 then "Expires within 30 days" elif . <= 90 then "Expires within 90 days" else "OK" end;
def credsummary: (((.passwordCredentials // []) + (.keyCredentials // [])) | map(.endDateTime | days)) as $d
  | ($d | map(select(. != null and . >= 0)) | min) as $next
  | { secrets: ((.passwordCredentials // []) | length), certs: ((.keyCredentials // []) | length),
      expired: ($d | map(select(. != null and . < 0)) | length), next: $next,
      status: (if ($d | length) == 0 then "No credentials"
               elif $next == null and ($d | map(select(. == null)) | length) == 0 then "All expired"
               elif $next == null then "No expiry"
               else ($next | status) end) };
def ms: ["f8cdef31-a31e-4b4a-93e4-5f571e91255a", "72f988bf-86f1-41af-91ab-2d7cd011db47"];
def category($t): if .servicePrincipalType == "ManagedIdentity" then "Managed identity"
  elif .appOwnerOrganizationId == $t then "Karna-built"
  elif (.appOwnerOrganizationId // "") as $o | (ms | any(. == $o)) then "Microsoft"
  elif .appOwnerOrganizationId == null then "Unknown"
  else "External" end;'

list_all() {
  local url="$1" page
  while [ -n "$url" ]; do
    page=$(az rest --method get --url "$url" -o json 2>>"$ERR" < /dev/null) || return 1
    jq -c '.value[]?' <<<"$page"
    url=$(jq -r '."@odata.nextLink" // .nextLink // empty' <<<"$page")
  done
}

TENANT=$(az account show --query tenantId -o tsv 2>>"$ERR" < /dev/null)
az account list --all -o json 2>>"$ERR" < /dev/null | jq -c '.[] | select(.tenantId == "'"$TENANT"'") | {id, name}' > "$TMP/subs.json"
jq -s 'map({(.id): .name}) | add // {}' "$TMP/subs.json" > "$TMP/subnames.json"
echo "Tenant: $TENANT   Subscriptions: $(wc -l < "$TMP/subs.json")"

# ---- App registrations ----
echo "Reading app registrations ..."
APPS_OK=1; list_all 'https://graph.microsoft.com/v1.0/applications?$select=id,appId,displayName,createdDateTime,signInAudience,keyCredentials,passwordCredentials&$top=999' > "$TMP/apps.json" \
  || { APPS_OK=0; : > "$TMP/apps.json"; echo "  ERROR reading app registrations"; }
echo "  $(wc -l < "$TMP/apps.json") found. Reading owners ..."
: > "$TMP/owners.tsv"
for oid in $(jq -r '.id' "$TMP/apps.json"); do
  if r=$(az rest --method get --url "https://graph.microsoft.com/v1.0/applications/$oid/owners?\$select=displayName,userPrincipalName" -o json 2>>"$ERR" < /dev/null); then
    o=$(jq -r '[.value[]? | (.userPrincipalName // .displayName)] | join("; ")' <<<"$r")
  else o="(could not read)"; fi
  printf '%s\t%s\n' "$oid" "$o" >> "$TMP/owners.tsv"
done
jq -R -n 'reduce inputs as $l ({}; ($l | split("\t")) as $p | .[$p[0]] = ($p[1] // ""))' "$TMP/owners.tsv" > "$TMP/owners.json"

f=Karna_App_Registrations.csv
echo "AppName,AppId,ObjectId,CreatedDateTime,SignInAudience,Owners,Secrets,Certificates,ExpiredCredentials,DaysToNextExpiry,CredentialStatus" > "$f"
[ "$APPS_OK" = 1 ] || echo '"ERROR: could not read app registrations, see identity_inventory_errors.log"' >> "$f"
jq -r --slurpfile ow "$TMP/owners.json" "$D"'credsummary as $s | [.displayName, .appId, .id, .createdDateTime, .signInAudience,
  ($ow[0][.id] // ""), $s.secrets, $s.certs, $s.expired, $s.next, $s.status] | c' "$TMP/apps.json" >> "$f"

# ---- Service principals ----
echo "Reading service principals ..."
SPS_OK=1; list_all 'https://graph.microsoft.com/v1.0/servicePrincipals?$select=id,appId,displayName,servicePrincipalType,appOwnerOrganizationId,accountEnabled,alternativeNames,keyCredentials,passwordCredentials,preferredSingleSignOnMode,tags,verifiedPublisher&$top=999' > "$TMP/sps.json" \
  || { SPS_OK=0; : > "$TMP/sps.json"; echo "  ERROR reading service principals"; }
echo "  $(wc -l < "$TMP/sps.json") found."
f=Karna_Service_Principals.csv
echo "DisplayName,Category,Type,AppId,ObjectId,Enabled,VerifiedPublisher,SingleSignOnMode,ShownAsEnterpriseApp,Secrets,Certificates,ExpiredCredentials,DaysToNextExpiry,CredentialStatus" > "$f"
[ "$SPS_OK" = 1 ] || echo '"ERROR: could not read service principals, see identity_inventory_errors.log"' >> "$f"
jq -r --arg t "$TENANT" "$D"'(if .servicePrincipalType == "ManagedIdentity" then {secrets: "", certs: "", expired: "", next: "", status: "Managed by Azure"}
  elif category($t) == "Microsoft" then {secrets: "", certs: "", expired: "", next: "", status: "Managed by Microsoft"} else credsummary end) as $s
  | [.displayName, category($t), .servicePrincipalType, .appId, .id, .accountEnabled, .verifiedPublisher.displayName, .preferredSingleSignOnMode,
     ((.tags // []) | any(. == "WindowsAzureActiveDirectoryIntegratedApp")), $s.secrets, $s.certs, $s.expired, $s.next, $s.status] | c' "$TMP/sps.json" >> "$f"

# ---- Managed identities ----
f=Karna_Managed_Identities.csv
echo "DisplayName,Kind,PrincipalId,ClientId,SubscriptionName,SubscriptionId,ResourceGroup,ResourceType,ResourceId" > "$f"
[ "$SPS_OK" = 1 ] || echo '"ERROR: could not read service principals, see identity_inventory_errors.log"' >> "$f"
jq -r --slurpfile sn "$TMP/subnames.json" "$D"'select(.servicePrincipalType == "ManagedIdentity")
  | ([.alternativeNames[]? | select(startswith("/subscriptions/"))] | first // "") as $rid
  | ($rid | split("/")) as $p
  | [.displayName,
     (if ($rid | ascii_downcase | contains("/providers/microsoft.managedidentity/userassignedidentities/")) then "User-assigned" else "System-assigned" end),
     .id, .appId, ($sn[0][$p[2] // ""] // ""), ($p[2] // ""), ($p[4] // ""),
     (if ($p | length) > 7 then $p[6] + "/" + $p[7] else "" end), $rid] | c' "$TMP/sps.json" >> "$f"

# ---- Secret and certificate expiry, one row per credential (apps and non-Microsoft service principals) ----
f=Karna_Credentials.csv
echo "Source,ObjectName,AppId,CredentialType,CredentialName,KeyId,Usage,StartDateTime,EndDateTime,DaysToExpiry,Status" > "$f"
[ "$APPS_OK" = 1 ] && [ "$SPS_OK" = 1 ] || echo '"ERROR: could not read some or all credentials, see identity_inventory_errors.log"' >> "$f"
{ jq -c '{src: "App registration", o: .}' "$TMP/apps.json"
  jq -c --arg t "$TENANT" "$D"'select(.servicePrincipalType != "ManagedIdentity" and category($t) != "Microsoft") | {src: "Service principal", o: .}' "$TMP/sps.json"
} | jq -r "$D"'.src as $src | .o as $o
  | (($o.passwordCredentials // [])[] | [$src, $o.displayName, $o.appId, "Secret", .displayName, .keyId, "", .startDateTime, .endDateTime, (.endDateTime | days), (.endDateTime | days | status)] | c),
    (($o.keyCredentials // [])[] | [$src, $o.displayName, $o.appId, "Certificate", .displayName, .keyId, .usage, .startDateTime, .endDateTime, (.endDateTime | days), (.endDateTime | days | status)] | c)' >> "$f"

# ---- Roles held by service principals and managed identities ----
echo "Reading Azure role assignments ..."
: > "$TMP/azroles.json"
for sub in $(jq -r '.id' "$TMP/subs.json"); do
  az role assignment list --all --include-inherited --subscription "$sub" -o json 2>>"$ERR" < /dev/null \
    | jq -c '.[] | select(.principalType == "ServicePrincipal") | {id, principalId, role: .roleDefinitionName, scope}' >> "$TMP/azroles.json" \
    || echo "  ERROR reading role assignments for $sub"
done
echo "Reading Entra role assignments ..."
list_all 'https://graph.microsoft.com/v1.0/roleManagement/directory/roleDefinitions?$select=id,displayName' > "$TMP/roledefs.json" || echo "  ERROR reading Entra role definitions"
if ! list_all 'https://graph.microsoft.com/v1.0/roleManagement/directory/roleAssignments?$select=id,principalId,roleDefinitionId,directoryScopeId' > "$TMP/entraroles.json"; then
  : > "$TMP/entraroles.json"   # some tenants require a filter: query one role at a time
  for rd in $(jq -r '.id' "$TMP/roledefs.json"); do
    list_all "https://graph.microsoft.com/v1.0/roleManagement/directory/roleAssignments?\$filter=roleDefinitionId%20eq%20'$rd'&\$select=id,principalId,roleDefinitionId,directoryScopeId" >> "$TMP/entraroles.json" \
      || echo "  ERROR reading Entra assignments for role $rd"
  done
fi
jq -s 'map({(.id): .displayName}) | add // {}' "$TMP/roledefs.json" > "$TMP/rdnames.json"
jq -s --arg t "$TENANT" "$D"'map({(.id): {name: .displayName, cat: category($t)}}) | add // {}' "$TMP/sps.json" > "$TMP/spmap.json"
f=Karna_ServicePrincipal_Roles.csv
echo "PrincipalName,Category,PrincipalObjectId,RoleSource,Role,Scope" > "$f"
[ "$SPS_OK" = 1 ] || echo '"ERROR: could not read service principals, so roles cannot be named, see identity_inventory_errors.log"' >> "$f"
jq -s -r --slurpfile m "$TMP/spmap.json" "$D"'unique_by(.id)[] | select($m[0][.principalId] != null)
  | [$m[0][.principalId].name, $m[0][.principalId].cat, .principalId, "Azure RBAC", .role, .scope] | c' "$TMP/azroles.json" >> "$f"
jq -r --slurpfile m "$TMP/spmap.json" --slurpfile rd "$TMP/rdnames.json" "$D"'select($m[0][.principalId] != null)
  | [$m[0][.principalId].name, $m[0][.principalId].cat, .principalId, "Entra ID", ($rd[0][.roleDefinitionId] // .roleDefinitionId), .directoryScopeId] | c' "$TMP/entraroles.json" >> "$f"

# ---- Key Vault contents: names and dates only ----
echo "Reading Key Vaults ..."
reason() {  # classify a failed Key Vault call from its error text
  if grep -qiE 'ForbiddenByFirewall|Client address is not authorized|public network access|not allowed by the firewall' "$1"; then echo "Blocked by vault firewall"
  elif grep -qiE 'Forbidden|does not have .*permission|ForbiddenByRbac|ForbiddenByPolicy|AuthorizationFailed|not authorized' "$1"; then echo "No access (permissions)"
  else echo "Error (see identity_inventory_errors.log)"; fi
}
f=Karna_KeyVault_Contents.csv
echo "SubscriptionName,ResourceGroup,VaultName,PermissionModel,PublicNetworkAccess,ItemType,ItemName,Enabled,Created,Expires,DaysToExpiry,Status,ContentType,BackedByCertificate" > "$f"
for sub in $(jq -r '.id' "$TMP/subs.json"); do
  sname=$(jq -r --arg s "$sub" '.[$s] // $s' "$TMP/subnames.json")
  az keyvault list --resource-type vault --subscription "$sub" -o json 2>>"$ERR" < /dev/null | jq -c '.[]? | {name, resourceGroup}' > "$TMP/vaults.json" \
    || echo "  ERROR listing vaults in $sname"
  while IFS=$'\t' read -r v rg; do
    [ -z "$v" ] && continue
    echo "  $sname / $v"
    if s=$(az keyvault show --name "$v" --resource-group "$rg" --subscription "$sub" -o json 2>>"$ERR" < /dev/null); then
      model=$(jq -r 'if .properties.enableRbacAuthorization == true then "RBAC" else "Access policies" end' <<<"$s")
      pna=$(jq -r '.properties.publicNetworkAccess // "Enabled"' <<<"$s")
    else model="(unknown)"; pna="(unknown)"; fi
    any_ok=0; total=0
    for kind in secret certificate key; do
      if out=$(az keyvault "$kind" list --vault-name "$v" -o json 2>"$TMP/kverr" < /dev/null); then
        any_ok=1
        n=$(jq 'length' <<<"$out"); total=$((total + n))
        jq -r --arg sub "$sname" --arg rg "$rg" --arg v "$v" --arg m "$model" --arg p "$pna" --arg k "$kind" "$D"'.[] |
          [$sub, $rg, $v, $m, $p, ($k | ascii_upcase[0:1] + .[1:]), (.name // ((.id // .kid // "") | split("/") | last)),
           .attributes.enabled, .attributes.created, .attributes.expires, (.attributes.expires | days), (.attributes.expires | days | status),
           (.contentType // ""), (if $k == "secret" then (.managed == true) else "" end)] | c' <<<"$out" >> "$f"
      else
        cat "$TMP/kverr" >> "$ERR"
        printf '%s\n' "$(jq -rn --arg sub "$sname" --arg rg "$rg" --arg v "$v" --arg m "$model" --arg p "$pna" --arg k "$kind" --arg r "$(reason "$TMP/kverr")" \
          "$D"'[$sub, $rg, $v, $m, $p, ($k | ascii_upcase[0:1] + .[1:]), "", "", "", "", "", $r, "", ""] | c')" >> "$f"
      fi
    done
    if [ "$any_ok" = 1 ] && [ "$total" = 0 ]; then
      jq -rn --arg sub "$sname" --arg rg "$rg" --arg v "$v" --arg m "$model" --arg p "$pna" "$D"'[$sub, $rg, $v, $m, $p, "(none)", "", "", "", "", "", "Vault is empty", "", ""] | c' >> "$f"
    fi
  done < <(jq -r '[.name, .resourceGroup] | @tsv' "$TMP/vaults.json")
done

echo
for f in Karna_App_Registrations.csv Karna_Service_Principals.csv Karna_Managed_Identities.csv Karna_Credentials.csv Karna_ServicePrincipal_Roles.csv Karna_KeyVault_Contents.csv; do
  printf '%-34s %s rows\n' "$f" "$(( $(wc -l < "$f") - 1 ))"
done
[ -s "$ERR" ] && echo "Some calls failed or were denied: see $ERR" || echo "No errors."
rm -rf "$TMP"
