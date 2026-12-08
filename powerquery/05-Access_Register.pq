let
    H = Helpers,
    Reg = H[LatestByTag]("HireMatch"),
    Keyed = Table.AddColumn(Reg, "Source_UPN_Final", each if H[Lower]([Reviewer_Confirmed_UPN]) <> "" then H[Lower]([Reviewer_Confirmed_UPN]) else H[Lower]([Source_UPN]), type text),
    RoleSum = Table.Group(Entra_Roles, {"UPN"}, {
        {"Entra_Active_Roles", each Text.Combine(List.Distinct(Table.SelectRows(_, each not Text.Contains(H[Lower]([Assignment]), "elig"))[Role]), "; "), type text},
        {"Entra_Eligible_Roles", each Text.Combine(List.Distinct(Table.SelectRows(_, each Text.Contains(H[Lower]([Assignment]), "elig"))[Role]), "; "), type text}}),
    M1 = Table.NestedJoin(Keyed, {"Source_UPN_Final"}, RoleSum, {"UPN"}, "R", JoinKind.LeftOuter),
    X1 = Table.ExpandTableColumn(M1, "R", {"Entra_Active_Roles", "Entra_Eligible_Roles"}),
    Fmt = (r) => r[Role] & " @ " & (if r[Scope] = null then "" else List.Last(Text.Split(r[Scope], "/"))) & " [" & r[File_Label] & "]",
    AzSum = Table.Group(Table.SelectRows(Azure_All, each [PrincipalType] = "user"), {"UPN"}, {
        {"Azure_Direct_Assignments", each List.Count(List.Distinct(List.Transform(Table.ToRecords(_), (r) => r[Role] & "|" & r[Scope]))), Int64.Type},
        {"Azure_Direct_Roles", each Text.Combine(List.Distinct(List.Transform(Table.ToRecords(_), Fmt)), "; "), type text}}),
    M2 = Table.NestedJoin(X1, {"Source_UPN_Final"}, AzSum, {"UPN"}, "A", JoinKind.LeftOuter),
    X2 = Table.ExpandTableColumn(M2, "A", {"Azure_Direct_Assignments", "Azure_Direct_Roles"}),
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
    Blanks = List.Accumulate({"Decision", "Target_Role", "Target_Groups", "Reviewer", "Review_Date"}, Flag, (t, c) => Table.AddColumn(t, c, each "", type text)),
    Result = Table.RemoveColumns(Blanks, {"Source_Roles", "Source_Groups"}, MissingField.Ignore)
in
    Result
