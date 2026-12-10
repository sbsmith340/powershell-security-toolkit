let
    I = Inv,
    CostsT = if I[Costs] = null then #table({"RGKey", "Disposition", "Disposition_Detail", "Cost_USD", "Cost_Per_Day"}, {}) else I[Costs],
    J1 = Table.ExpandTableColumn(Table.NestedJoin(I[Res], {"RGKey"}, CostsT, {"RGKey"}, "C", JoinKind.LeftOuter), "C",
            {"Disposition", "Disposition_Detail", "Cost_USD", "Cost_Per_Day"}, {"RG_Disposition", "RG_Disposition_Detail", "RG_Cost_USD", "RG_Cost_Per_Day"}),
    J1b = Table.TransformColumns(J1, {{"RG_Disposition", each if _ = null then (if I[Costs] = null then "Cost report not loaded" else "Not in cost report") else _, type text}}),
    ArmIds = if I[ARMres] = null then null else List.Buffer(I[ARMres][Id]),
    J2 = Table.AddColumn(J1b, "Confirmed_In_Azure_ARM", each if ArmIds = null then "Not checked" else if List.Contains(ArmIds, [Id]) then "Yes" else "No", type text),
    FlagsT = if I[Flags] = null then #table({"Id", "Migration_Flags"}, {}) else I[Flags],
    J3 = Table.ExpandTableColumn(Table.NestedJoin(J2, {"Id"}, FlagsT, {"Id"}, "F", JoinKind.LeftOuter), "F", {"Migration_Flags"}),
    Out = Table.SelectColumns(J3, {"Subscription_Name", "Subscription_Id", "Resource_Group", "Name", "Type", "Location", "Kind", "Sku", "Identity_Type", "Tags",
            "RG_Disposition", "RG_Disposition_Detail", "RG_Cost_USD", "RG_Cost_Per_Day", "Migration_Flags", "Confirmed_In_Azure_ARM", "Id"}),
    Result = Table.Sort(Out, {{"Subscription_Name", Order.Ascending}, {"Resource_Group", Order.Ascending}, {"Type", Order.Ascending}, {"Name", Order.Ascending}})
in
    Result
