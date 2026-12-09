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
