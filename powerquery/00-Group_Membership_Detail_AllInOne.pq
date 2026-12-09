// All-in-one Group_Membership_Detail: one row per person per Karna group.
let
    Helpers =
        let
        Root = "C:\Migration\Consolidate\",
        Files = Table.SelectRows(Folder.Files(Root), each Text.Lower([Folder Path]) = Text.Lower(Root) and Text.Lower([Extension]) = ".csv" and not Text.StartsWith([Name], "~")),
        ReadCsv = (c as binary) as table => Table.PromoteHeaders(Csv.Document(c, [Delimiter=",", Encoding=65001, QuoteStyle=QuoteStyle.Csv]), [PromoteAllScalars=true]),
        // Returns the file's column that matches the FIRST candidate in priority order (case/space-insensitive).
        FindCol = (tbl as table, candidates as list, optional required as logical) =>
            let names = Table.ColumnNames(tbl),
                norm = List.Transform(names, (n) => Text.Lower(Text.Trim(n))),
                pos = List.Select(List.Transform(candidates, (c) => List.PositionOf(norm, Text.Lower(Text.Trim(c)))), (k) => k >= 0)
            in if List.IsEmpty(pos)
               then (if required = false then null else error Error.Record("Column not found", "Expected one of: " & Text.Combine(candidates, ", "), "Columns in file: " & Text.Combine(names, ", ")))
               else names{pos{0}},
        ColOrBlank = (tbl as table, col) => if col = null then List.Repeat({""}, Table.RowCount(tbl)) else Table.Column(tbl, col),
        Lower = (v) => if v = null then "" else Text.Lower(Text.Trim(Text.From(v))),
        FilesByTag = (tag as text) as table => Table.SelectRows(Files, each Text.Contains([Name], "_" & tag & "_")),
        LatestByTag = (tag as text) as table =>
            let m = Table.Sort(FilesByTag(tag), {{"Name", Order.Descending}})
            in if Table.IsEmpty(m) then error Error.Record("File not found", "No file with _" & tag & "_ in its name in " & Root) else ReadCsv(m{0}[Content]),
        AfterTag = (fileName as text, ext as text, tag as text) as text =>
            Text.BeforeDelimiter(Text.AfterDelimiter(Text.Replace(fileName, ext, ""), "_" & tag & "_"), "_", {0, RelativePosition.FromEnd})
        in
            [ReadCsv = ReadCsv, FindCol = FindCol, ColOrBlank = ColOrBlank, Lower = Lower, FilesByTag = FilesByTag, LatestByTag = LatestByTag, AfterTag = AfterTag],
    Group_Members =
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
                multi = List.Contains({"groups", "groupmembership"}, Text.Lower(Text.Trim(g))),
                t = Table.FromColumns({Table.Column(raw, u), Table.Column(raw, g)}, {"UPN", "GroupsRaw"}),
                // Multi-valued columns (Groups / GroupMembership) are split; a single-group column is kept whole.
                t2 = Table.AddColumn(t, "Group", each
                        let v = if [GroupsRaw] = null then "" else Text.From([GroupsRaw])
                        in if multi
                           then List.Select(List.Transform(Text.SplitAny(Text.Remove(v, {"[", "]", """"}), ";,"), Text.Trim), each _ <> "")
                           else {Text.Trim(v)}),
                t3 = Table.ExpandListColumn(Table.RemoveColumns(t2, {"GroupsRaw"}), "Group")
            in t3),
        FromUserFiles = if Table.IsEmpty(UFiles) then #table({"UPN", "Group"}, {}) else Table.Combine(UT[T]),
        Combined = Table.SelectRows(Table.Combine({FromGroupFiles, FromUserFiles}), each [Group] <> null and [Group] <> "" and [UPN] <> null and Text.Trim(Text.From([UPN])) <> "" and Text.Lower(Text.Trim(Text.From([UPN]))) <> "none"),
        Result = Table.Distinct(Table.TransformColumns(Combined, {{"UPN", H[Lower], type text}}))
        in
            Result,
    Result = Table.Sort(Group_Members, {{"Group", Order.Ascending}, {"UPN", Order.Ascending}})
in
    Result
