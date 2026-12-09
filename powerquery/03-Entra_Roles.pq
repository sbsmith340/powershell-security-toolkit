let
    H = Helpers,
    raw = H[LatestByTag]("Entra_RBAC"),
    F = (c, req) => H[FindCol](raw, c, req),
    // Use the principal column that actually contains sign-in addresses (@); fall back to the first name-type column
    upnCands = {"UserPrincipalName", "User principal name", "Principal sign-in name", "Sign-in name", "SignInName", "Email", "UPN", "Principal name", "PrincipalName", "Member", "Principal", "Display name", "DisplayName"},
    present = List.Distinct(List.Select(List.Transform(upnCands, (c) => F({c}, false)), (x) => x <> null)),
    HasAt = (col) => List.AnyTrue(List.Transform(List.FirstN(List.Select(Table.Column(raw, col), (v) => v <> null and Text.From(v) <> ""), 25), (v) => Text.Contains(Text.From(v), "@"))),
    withAt = List.Select(present, HasAt),
    upnCol = if List.IsEmpty(present) then F(upnCands, true) else if List.IsEmpty(withAt) then present{0} else withAt{0},
    t = Table.FromColumns({
            Table.Column(raw, upnCol),
            Table.Column(raw, F({"Role", "Role name", "RoleName", "Role definition", "RoleDefinitionName", "Role display name"}, true)),
            H[ColOrBlank](raw, F({"Assignment type", "Assignment state", "AssignmentState", "AssignmentType", "State", "Membership", "Status"}, false))
        }, {"UPN", "Role", "Assignment"}),
    Result = Table.TransformColumns(t, {{"UPN", H[Lower], type text}})
in
    Result
