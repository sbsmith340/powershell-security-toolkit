let
    H = Helpers,
    Files = H[FilesByTag]("GroupMembers"),
    WithT = Table.AddColumn(Files, "T", each
        let fileName = [Name],
            grp = H[AfterTag](fileName, [Extension], "GroupMembers"),
            raw = H[ReadCsv]([Content]),
            col = H[FindCol](raw, {"userPrincipalName", "User principal name", "UPN", "Principal name", "mail", "Email"}, true),
            t = Table.FromColumns({Table.Column(raw, col)}, {"UPN"})
        in Table.AddColumn(t, "Group", each grp, type text)),
    Combined = if Table.IsEmpty(Files) then #table({"UPN", "Group"}, {}) else Table.Combine(WithT[T]),
    Result = Table.TransformColumns(Combined, {{"UPN", H[Lower], type text}})
in
    Result
