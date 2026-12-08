let
    Result = Table.Distinct(Table.SelectColumns(Table.SelectRows(Azure_All, each [PrincipalType] = "group"), {"Principal", "Role", "Scope", "SubscriptionId", "File_Label"}))
in
    Result
