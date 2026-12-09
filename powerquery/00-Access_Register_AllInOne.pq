// All-in-one Access_Register: paste this single query. Reads C:\Migration\Consolidate\ (edit Root in the Helpers block).
let
    Helpers =
        let
        Root = "C:\Migration\Consolidate\",
        Files = Table.SelectRows(Folder.Files(Root), each [Folder Path] = Root and Text.Lower([Extension]) = ".csv"),
        ReadCsv = (c as binary) as table => Table.PromoteHeaders(Csv.Document(c, [Delimiter=",", Encoding=65001, QuoteStyle=QuoteStyle.Csv]), [PromoteAllScalars=true]),
        FindCol = (tbl as table, candidates as list, optional required as logical) =>
            let names = Table.ColumnNames(tbl),
                lc = List.Transform(candidates, Text.Lower),
                hits = List.Select(names, (n) => List.Contains(lc, Text.Lower(Text.Trim(n))))
            in if List.IsEmpty(hits) then (if required = false then null else error Error.Record("Column not found", "Expected one of: " & Text.Combine(candidates, ", "), "Columns in file: " & Text.Combine(names, ", "))) else hits{0},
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
                label = H[AfterTag](fileName, [Extension], "Azure"),
                raw = H[ReadCsv]([Content]),
                F = (c, req) => H[FindCol](raw, c, req),
                t = Table.FromColumns({
                        H[ColOrBlank](raw, F({"SignInName", "Sign-in name", "SignIn name", "UserPrincipalName"}, false)),
                        Table.Column(raw, F({"DisplayName", "Display name", "Name"}, true)),
                        Table.Column(raw, F({"ObjectType", "Object type", "Type", "Principal type"}, true)),
                        Table.Column(raw, F({"RoleDefinitionName", "Role", "Role name"}, true)),
                        Table.Column(raw, F({"Scope"}, true))
                    }, {"UPN", "Principal", "PrincipalType", "Role", "Scope"}),
                t2 = Table.AddColumn(t, "SubscriptionId", each
                        let s = Text.Split(if [Scope] = null then "" else [Scope], "/")
                        in if List.Count(s) > 2 and Text.Lower(s{1}) = "subscriptions" then s{2} else "Above subscription (MG/root)", type text),
                t3 = Table.AddColumn(Table.AddColumn(t2, "File_Label", each label, type text), "Source_File", each fileName, type text)
            in t3),
        Combined = Table.Combine(WithT[T]),
        Result = Table.TransformColumns(Combined, {{"UPN", H[Lower], type text}, {"PrincipalType", H[Lower], type text}})
        in
            Result,
    Entra_Roles =
        let
        H = Helpers,
        raw = H[LatestByTag]("Entra_RBAC"),
        F = (c, req) => H[FindCol](raw, c, req),
        t = Table.FromColumns({
                Table.Column(raw, F({"Principal name", "PrincipalName", "Principal sign-in name", "User principal name", "UserPrincipalName", "Sign-in name", "SignInName", "Email", "Member", "UPN"}, true)),
                Table.Column(raw, F({"Role", "Role name", "RoleName", "Role definition", "RoleDefinitionName", "Role display name"}, true)),
                H[ColOrBlank](raw, F({"Assignment type", "Assignment state", "AssignmentState", "AssignmentType", "State", "Membership", "Status"}, false))
            }, {"UPN", "Role", "Assignment"}),
        Result = Table.TransformColumns(t, {{"UPN", H[Lower], type text}})
        in
            Result,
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
                t = Table.FromColumns({Table.Column(raw, u), Table.Column(raw, g)}, {"UPN", "GroupsRaw"}),
                t2 = Table.AddColumn(t, "Group", each List.Select(List.Transform(
                        Text.SplitAny(Text.Remove(if [GroupsRaw] = null then "" else Text.From([GroupsRaw]), {"[", "]", """"}), ";,"), Text.Trim), each _ <> "")),
                t3 = Table.ExpandListColumn(Table.RemoveColumns(t2, {"GroupsRaw"}), "Group")
            in t3),
        FromUserFiles = if Table.IsEmpty(UFiles) then #table({"UPN", "Group"}, {}) else Table.Combine(UT[T]),
        Combined = Table.SelectRows(Table.Combine({FromGroupFiles, FromUserFiles}), each [Group] <> null and [Group] <> "" and [UPN] <> null and Text.Trim(Text.From([UPN])) <> ""),
        Result = Table.Distinct(Table.TransformColumns(Combined, {{"UPN", H[Lower], type text}}))
        in
            Result,
    Access_Register =
        let
        H = Helpers,
        NK = (v) => Text.Select(Text.Lower(if v = null then "" else Text.From(v)), {"a".."z"}),

        // Hire list (one row per person moving over) - matched by first + last name
        Hires = H[LatestByTag]("HireRegister"),
        HF = H[FindCol](Hires, {"first name", "firstname", "first"}, true),
        HL = H[FindCol](Hires, {"last name", "lastname", "last", "surname"}, true),
        HO = H[FindCol](Hires, {"Karna UPN", "Karna_UPN", "Source UPN", "Source_UPN", "Confirmed UPN"}, false),

        // Entra user export
        EUraw = H[LatestByTag]("EntraUsers"),
        EF = (c, req) => H[FindCol](EUraw, c, req),
        EU0 = Table.FromColumns({
                Table.Column(EUraw, EF({"userPrincipalName", "User principal name", "UPN"}, true)),
                H[ColOrBlank](EUraw, EF({"givenName", "First name", "Given name"}, false)),
                H[ColOrBlank](EUraw, EF({"surname", "Last name"}, false)),
                H[ColOrBlank](EUraw, EF({"displayName", "Display name"}, false)),
                H[ColOrBlank](EUraw, EF({"accountEnabled", "Account enabled"}, false)),
                H[ColOrBlank](EUraw, EF({"department", "Department"}, false)),
                H[ColOrBlank](EUraw, EF({"jobTitle", "Job title"}, false)),
                H[ColOrBlank](EUraw, EF({"userType", "User type"}, false))
            }, {"UPN", "Given", "Surname", "Display", "Enabled", "Department", "Title", "UserType"}),
        EU1 = Table.SelectRows(EU0, each H[Lower]([UserType]) <> "guest"),
        EU = Table.AddColumn(Table.AddColumn(Table.AddColumn(Table.AddColumn(EU1,
                "GKey", each NK([Given])), "SKey", each NK([Surname])), "Key", each NK([Given]) & "|" & NK([Surname])), "DKey", each NK([Display])),

        // Match each hire
        Matched = Table.AddColumn(Hires, "M", each
            let fk = NK(Record.Field(_, HF)), lk = NK(Record.Field(_, HL)),
                ov = if HO = null then "" else H[Lower](Record.Field(_, HO)),
                ex = Table.SelectRows(EU, (u) => u[Key] = fk & "|" & lk),
                di = Table.SelectRows(EU, (u) => u[DKey] = fk & lk),
                nr = Table.SelectRows(EU, (u) => fk <> "" and lk <> "" and u[SKey] = lk and Text.StartsWith(u[GKey], Text.Start(fk, 1))),
                hits = if Table.RowCount(ex) > 0 then ex else if Table.RowCount(di) > 0 then di else nr,
                n = Table.RowCount(hits),
                status = if ov <> "" then "Confirmed (manual)"
                         else if Table.RowCount(ex) > 0 or Table.RowCount(di) > 0 then (if n = 1 then "Exact" else "Ambiguous")
                         else if n = 1 then "Likely (review)" else if n > 1 then "Possible (review)" else "No match"
            in [Match_Status = status,
                Source_UPN_Final = if ov <> "" then ov else if n = 1 then H[Lower](hits{0}[UPN]) else "",
                Candidates = if ov = "" and n > 1 then Text.Combine(List.Transform(Table.ToRecords(hits), (r) => r[Display] & " <" & r[UPN] & ">"), "; ") else ""]),
        Keyed = Table.ExpandRecordColumn(Matched, "M", {"Match_Status", "Source_UPN_Final", "Candidates"}),
        EUk = Table.AddColumn(EU, "UPNKey", each H[Lower]([UPN])),
        M0 = Table.NestedJoin(Keyed, {"Source_UPN_Final"}, EUk, {"UPNKey"}, "E", JoinKind.LeftOuter),
        X0 = Table.ExpandTableColumn(M0, "E", {"Enabled", "Department", "Title"}, {"Source_Enabled", "Source_Department", "Source_Title"}),

        // Karna group memberships (from _UserGroups_ or _GroupMembers_ files; blank until one is added)
        GroupSum = Table.Group(Group_Members, {"UPN"}, {
            {"Karna_Groups", each Text.Combine(List.Sort(List.Distinct([Group])), "; "), type text},
            {"Karna_Group_Count", each List.Count(List.Distinct([Group])), Int64.Type}}),
        M0b = Table.NestedJoin(X0, {"Source_UPN_Final"}, GroupSum, {"UPN"}, "G", JoinKind.LeftOuter),
        X0b = Table.ExpandTableColumn(M0b, "G", {"Karna_Groups", "Karna_Group_Count"}),

        // Entra roles (active + eligible)
        RoleSum = Table.Group(Entra_Roles, {"UPN"}, {
            {"Entra_Active_Roles", each Text.Combine(List.Distinct(Table.SelectRows(_, each not Text.Contains(H[Lower]([Assignment]), "elig"))[Role]), "; "), type text},
            {"Entra_Eligible_Roles", each Text.Combine(List.Distinct(Table.SelectRows(_, each Text.Contains(H[Lower]([Assignment]), "elig"))[Role]), "; "), type text}}),
        M1 = Table.NestedJoin(X0b, {"Source_UPN_Final"}, RoleSum, {"UPN"}, "R", JoinKind.LeftOuter),
        X1 = Table.ExpandTableColumn(M1, "R", {"Entra_Active_Roles", "Entra_Eligible_Roles"}),

        // Azure RBAC - direct
        Fmt = (r) => r[Role] & " @ " & (if r[Scope] = null then "" else List.Last(Text.Split(r[Scope], "/"))) & " [" & r[File_Label] & "]",
        AzSum = Table.Group(Table.SelectRows(Azure_All, each [PrincipalType] = "user"), {"UPN"}, {
            {"Azure_Direct_Assignments", each List.Count(List.Distinct(List.Transform(Table.ToRecords(_), (r) => r[Role] & "|" & r[Scope]))), Int64.Type},
            {"Azure_Direct_Roles", each Text.Combine(List.Distinct(List.Transform(Table.ToRecords(_), Fmt)), "; "), type text}}),
        M2 = Table.NestedJoin(X1, {"Source_UPN_Final"}, AzSum, {"UPN"}, "A", JoinKind.LeftOuter),
        X2 = Table.ExpandTableColumn(M2, "A", {"Azure_Direct_Assignments", "Azure_Direct_Roles"}),

        // Azure RBAC - through groups (needs _GroupMembers_ files; empty until added)
        GA = Table.AddColumn(Table.SelectRows(Azure_All, each [PrincipalType] = "group"), "GroupKey", each H[Lower]([Principal])),
        GM = Table.AddColumn(Group_Members, "GroupKey", each H[Lower]([Group])),
        J = Table.NestedJoin(GA, {"GroupKey"}, GM, {"GroupKey"}, "M", JoinKind.Inner),
        JX = Table.ExpandTableColumn(Table.RemoveColumns(J, {"UPN"}), "M", {"UPN"}),
        ViaSum = Table.Group(JX, {"UPN"}, {{"Azure_Via_Group", each Text.Combine(List.Distinct(List.Transform(Table.ToRecords(_), (r) => Fmt(r) & " via " & r[Principal])), "; "), type text}}),
        M3 = Table.NestedJoin(X2, {"Source_UPN_Final"}, ViaSum, {"UPN"}, "V", JoinKind.LeftOuter),
        X3 = Table.ExpandTableColumn(M3, "V", {"Azure_Via_Group"}),

        Flag = Table.AddColumn(X3, "Admin_Review_Required", each
            let az = H[Lower]([Azure_Direct_Roles]) & " " & H[Lower]([Azure_Via_Group])
            in if H[Lower]([Entra_Active_Roles]) <> "" or H[Lower]([Entra_Eligible_Roles]) <> "" or Text.Contains(az, "owner") or Text.Contains(az, "contributor") or Text.Contains(az, "user access administrator") then "Yes" else "No", type text),
        Result = List.Accumulate({"Decision", "Target_Role", "Target_Groups", "Reviewer", "Review_Date"}, Flag, (t, c) => Table.AddColumn(t, c, each "", type text))
        in
            Result
in
    Access_Register
