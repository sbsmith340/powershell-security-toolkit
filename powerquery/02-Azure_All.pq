let
    H = Helpers,
    Files = H[FilesByTag]("Azure"),
    WithT = Table.AddColumn(Files, "T", each
        let fileName = [Name],
            label = H[AfterTag](fileName, [Extension], "Azure"),
            raw = H[ReadCsv]([Content]),
            F = (c, req) => H[FindCol](raw, c, req),
            stateCol = F({"State", "Assignment state", "AssignmentState", "Assignment type", "AssignmentType", "Membership"}, false),
            defaultState = if Text.Contains(Text.Lower(label), "eligible") then "Eligible" else "Active",
            t = Table.FromColumns({
                    H[ColOrBlank](raw, F({"SignInName", "Sign-in name", "SignIn name", "UserPrincipalName", "User principal name", "Principal name", "PrincipalName", "Email", "Principal email"}, false)),
                    Table.Column(raw, F({"DisplayName", "Display name", "Name", "Member", "Principal display name", "PrincipalDisplayName"}, true)),
                    Table.Column(raw, F({"ObjectType", "Object type", "Type", "Principal type", "PrincipalType", "Member type"}, true)),
                    Table.Column(raw, F({"RoleDefinitionName", "Role", "Role name", "RoleDefinitionDisplayName"}, true)),
                    Table.Column(raw, F({"Scope", "Resource ID", "ResourceId", "Resource"}, true)),
                    if stateCol = null then List.Repeat({defaultState}, Table.RowCount(raw)) else Table.Column(raw, stateCol)
                }, {"UPN", "Principal", "PrincipalType", "Role", "Scope", "AssignmentState"}),
            t2 = Table.AddColumn(t, "SubscriptionId", each
                    let s = Text.Split(if [Scope] = null then "" else [Scope], "/")
                    in if List.Count(s) > 2 and Text.Lower(s{1}) = "subscriptions" then s{2} else "Above subscription (MG/root)", type text),
            t3 = Table.AddColumn(Table.AddColumn(t2, "File_Label", each label, type text), "Source_File", each fileName, type text)
        in t3),
    Combined = Table.Combine(WithT[T]),
    Typed = Table.TransformColumns(Combined, {{"UPN", H[Lower], type text}, {"PrincipalType", H[Lower], type text}}),
    Stated = Table.TransformColumns(Typed, {{"AssignmentState", each if Text.Contains(H[Lower](_), "elig") then "Eligible" else "Active", type text}}),
    // If a role appears in a PIM eligible file, an unmarked copy of it in an IAM download is the same assignment:
    // keep it once, as Eligible.
    WithKey = Table.AddColumn(Stated, "DupKey", each H[Lower]([Principal]) & "|" & H[Lower]([UPN]) & "|" & H[Lower]([Role]) & "|" & H[Lower]([Scope]), type text),
    EligKeys = List.Buffer(List.Distinct(Table.SelectRows(WithKey, each [AssignmentState] = "Eligible")[DupKey])),
    Result = Table.RemoveColumns(Table.SelectRows(WithKey, each [AssignmentState] = "Eligible" or not List.Contains(EligKeys, [DupKey])), {"DupKey"})
in
    Result
