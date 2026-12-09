let
    H = Helpers,
    // A) One file per group: ..._GroupMembers_<Group Name>_<date>.csv  (Entra > Groups > Members > Download members)
    GFiles = H[FilesByTag]("GroupMembers"),
    GT = Table.AddColumn(GFiles, "T", each
        let fileName = [Name],
            grp = H[AfterTag](fileName, [Extension], "GroupMembers"),
            raw = H[ReadCsv]([Content]),
            col = H[FindCol](raw, {"userPrincipalName", "User principal name", "UPN", "Principal name", "mail", "Email"}, true),
            t = Table.FromColumns({Table.Column(raw, col)}, {"UPN"})
        in Table.AddColumn(t, "Group", each grp, type text)),
    FromGroupFiles = if Table.IsEmpty(GFiles) then #table({"UPN", "Group"}, {}) else Table.Combine(GT[T]),
    // B) Per-user group lists: ..._UserGroups_<source>_<date>.csv
    //    (Graph block output Hire_Groups_Roles.csv, or a Sentinel/Defender IdentityInfo export)
    UFiles = H[FilesByTag]("UserGroups"),
    UT = Table.AddColumn(UFiles, "T", each
        let raw = H[ReadCsv]([Content]),
            u = H[FindCol](raw, {"Karna_UPN", "AccountUPN", "AccountUpn", "UPN", "userPrincipalName", "User principal name"}, true),
            g = H[FindCol](raw, {"Groups", "GroupMembership", "Group", "Group name"}, true),
            t = Table.FromColumns({Table.Column(raw, u), Table.Column(raw, g)}, {"UPN", "GroupsRaw"}),
            t2 = Table.AddColumn(t, "Group", each List.Select(List.Transform(
                    Text.SplitAny(Text.Remove(if [GroupsRaw] = null then "" else Text.From([GroupsRaw]), {"[", "]", """"}), ";,"), Text.Trim), each _ <> "")),
            t3 = Table.ExpandListColumn(Table.RemoveColumns(t2, {"GroupsRaw"}), "Group")
        in t3),
    FromUserFiles = if Table.IsEmpty(UFiles) then #table({"UPN", "Group"}, {}) else Table.Combine(UT[T]),
    Combined = Table.SelectRows(Table.Combine({FromGroupFiles, FromUserFiles}), each [Group] <> null and [Group] <> "" and [UPN] <> null and Text.Trim(Text.From([UPN])) <> ""),
    Result = Table.Distinct(Table.TransformColumns(Combined, {{"UPN", H[Lower], type text}}))
in
    Result
