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
    Result
