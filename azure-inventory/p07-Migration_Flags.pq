let
    I = Inv,
    Cols = {"Subscription_Name", "Resource_Group", "Name", "Type", "Migration_Flags", "RG_Disposition", "RG_Cost_Per_Day", "Id"},
    Result = if I[Flags] = null then #table(Cols, {{"Migration flags export not loaded", "", "", "", "", "", null, ""}}) else
        let F = Table.SelectRows(I[Flags], each [Migration_Flags] <> ""),
            J1 = Table.ExpandTableColumn(Table.NestedJoin(F, {"Id"}, I[Res], {"Id"}, "R", JoinKind.LeftOuter), "R", {"Subscription_Name", "Resource_Group", "Name", "Type", "RGKey"}),
            CostsT = if I[Costs] = null then #table({"RGKey", "Disposition", "Cost_Per_Day"}, {}) else I[Costs],
            J2 = Table.ExpandTableColumn(Table.NestedJoin(J1, {"RGKey"}, CostsT, {"RGKey"}, "C", JoinKind.LeftOuter), "C", {"Disposition", "Cost_Per_Day"}, {"RG_Disposition", "RG_Cost_Per_Day"}),
            J3 = Table.TransformColumns(J2, {{"RG_Disposition", each if _ = null then "Not in cost report" else _, type text}})
        in Table.Sort(Table.SelectColumns(J3, Cols), {{"RG_Disposition", Order.Ascending}, {"Type", Order.Ascending}, {"Name", Order.Ascending}})
in
    Result
