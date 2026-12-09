// All-in-one Azure_By_Subscription: paste as its own query.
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
    Azure_All =
        let
        H = Helpers,
        Files = H[FilesByTag]("Azure"),
        WithT = Table.AddColumn(Files, "T", each
            let fileName = [Name],
                labelRaw = H[AfterTag](fileName, [Extension], "Azure"),
                // "Analytics-Eligible" -> label "Analytics", so eligible roles stay with their own subscription
                label = if Text.EndsWith(Text.Lower(labelRaw), "-eligible") then Text.Start(labelRaw, Text.Length(labelRaw) - 9) else labelRaw,
                raw = H[ReadCsv]([Content]),
                F = (c, req) => H[FindCol](raw, c, req),
                // "Membership" (Direct / Group / Inherited) is NOT active-vs-eligible, so it is never used as the state.
                stateCol = F({"Assignment state", "AssignmentState", "State", "Assignment type", "AssignmentType"}, false),
                defaultState = if Text.Contains(Text.Lower(labelRaw), "eligible") then "Eligible" else "Active",
                t = Table.FromColumns({
                        H[ColOrBlank](raw, F({"SignInName", "Sign-in name", "SignIn name", "UserPrincipalName", "User principal name", "Principal name", "PrincipalName", "Email", "Principal email"}, false)),
                        Table.Column(raw, F({"DisplayName", "Display name", "Name", "Member", "Principal display name", "PrincipalDisplayName"}, true)),
                        Table.Column(raw, F({"ObjectType", "Object type", "Type", "Principal type", "PrincipalType", "Member type"}, true)),
                        Table.Column(raw, F({"RoleDefinitionName", "Role", "Role name", "RoleDefinitionDisplayName"}, true)),
                        Table.Column(raw, F({"Scope", "Resource ID", "ResourceId", "Resource"}, true)),
                        // A file named "...-Eligible_..." is eligible by definition; otherwise use the state column if there is one.
                        if defaultState = "Eligible" or stateCol = null then List.Repeat({defaultState}, Table.RowCount(raw)) else Table.Column(raw, stateCol)
                    }, {"UPN", "Principal", "PrincipalType", "Role", "Scope", "AssignmentState"}),
                t2 = Table.AddColumn(t, "SubscriptionId", each
                        let sc = if [Scope] = null then "" else Text.Trim(Text.From([Scope])),
                            s = Text.Split(sc, "/")
                        in if List.Count(s) > 2 and Text.Lower(s{1}) = "subscriptions" then Text.Lower(s{2})
                           else if Text.StartsWith(sc, "/") then "Above subscription (MG/root)"
                           else "", type text),   // name-only resource (e.g. PIM "it-staff-vault"): subscription comes from the file label
                t3 = Table.AddColumn(Table.AddColumn(t2, "File_Label", each label, type text), "Source_File", each fileName, type text)
            in t3),
        Combined = Table.Combine(WithT[T]),
        Typed = Table.TransformColumns(Combined, {{"UPN", H[Lower], type text}, {"PrincipalType", H[Lower], type text}}),
        Stated = Table.TransformColumns(Typed, {{"AssignmentState", each if Text.Contains(H[Lower](_), "elig") then "Eligible" else "Active", type text}}),
        // If a role appears in a PIM eligible file, an unmarked copy of it in an IAM download is the same assignment:
        // keep it once, as Eligible.
        WithKey = Table.AddColumn(Stated, "DupKey", each H[Lower]([Principal]) & "|" & H[Lower]([UPN]) & "|" & H[Lower]([Role]) & "|" & H[Lower]([Scope]), type text),
        EligKeys = List.Buffer(List.Distinct(Table.SelectRows(WithKey, each [AssignmentState] = "Eligible")[DupKey])),
        Deduped = Table.RemoveColumns(Table.SelectRows(WithKey, each [AssignmentState] = "Eligible" or not List.Contains(EligKeys, [DupKey])), {"DupKey"}),
        // Label every row with the IAM file name of its subscription (e.g. eligible rows from an all-subscriptions file -> "Analytics")
        LabelSrc = Table.SelectRows(Deduped, each [AssignmentState] = "Active" and [SubscriptionId] <> "" and [SubscriptionId] <> "Above subscription (MG/root)"),
        LabelMap = Table.Group(LabelSrc, {"SubscriptionId"}, {{"MapLabel", each List.Mode([File_Label]), type text}}),
        Joined = Table.ExpandTableColumn(Table.NestedJoin(Deduped, {"SubscriptionId"}, LabelMap, {"SubscriptionId"}, "LM", JoinKind.LeftOuter), "LM", {"MapLabel"}),
        Relabeled = Table.TransformColumns(Table.AddColumn(Joined, "NewLabel", each if [MapLabel] = null then [File_Label] else [MapLabel], type text), {}),
        Swapped = Table.RenameColumns(Table.RemoveColumns(Relabeled, {"File_Label", "MapLabel"}), {{"NewLabel", "File_Label"}}),
        // The same eligible assignment can be returned once per subscription (e.g. management-group level): keep one
        Result = Table.Distinct(Swapped, {"Principal", "UPN", "Role", "Scope", "AssignmentState", "File_Label"})
        in
            Result,
    Azure_By_Subscription =
        let
        Grouped = Table.Group(Azure_All, {"File_Label"}, {
            {"SubscriptionId", each List.First(List.Select(List.Distinct([SubscriptionId]), each _ <> "Above subscription (MG/root)" and _ <> ""), ""), type text},
            {"Total_Assignments", each Table.RowCount(_), Int64.Type},
            {"Owners", each Text.Combine(List.Distinct(Table.SelectRows(_, each [Role] = "Owner")[Principal]), "; "), type text},
            {"User_Access_Admins", each Text.Combine(List.Distinct(Table.SelectRows(_, each [Role] = "User Access Administrator")[Principal]), "; "), type text},
            {"Contributors", each Text.Combine(List.Distinct(Table.SelectRows(_, each [Role] = "Contributor")[Principal]), "; "), type text},
            {"Groups_With_Access", each Text.Combine(List.Distinct(Table.SelectRows(_, each [PrincipalType] = "group")[Principal]), "; "), type text},
            {"ServicePrincipals_and_MIs", each List.Count(List.Distinct(Table.SelectRows(_, each [PrincipalType] = "serviceprincipal")[Principal])), Int64.Type},
            {"Unknown_Principals", each Table.RowCount(Table.SelectRows(_, each [PrincipalType] = "unknown" or [PrincipalType] = "")), Int64.Type}}),
        Result = List.Accumulate({"Migrate_To_Target", "Transfer_Method", "Notes"}, Grouped, (t, c) => Table.AddColumn(t, c, each "", type text))
        in
            Result
in
    Azure_By_Subscription
