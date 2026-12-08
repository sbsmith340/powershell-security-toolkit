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
    Result
