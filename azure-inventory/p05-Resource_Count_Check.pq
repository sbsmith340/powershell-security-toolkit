let
    I = Inv,
    FirstOf = I[FirstOf],
    A = Table.Group(I[Res], {"Subscription_Id", "Type"}, {{"Resource_Graph_Count", each Table.RowCount(_), Int64.Type}}),
    M = if I[ARMres] = null then #table({"Subscription_Id", "Type", "Azure_ARM_Count"}, {}) else Table.Group(I[ARMres], {"Subscription_Id", "Type"}, {{"Azure_ARM_Count", each Table.RowCount(_), Int64.Type}}),
    J = Table.ExpandTableColumn(Table.NestedJoin(A, {"Subscription_Id", "Type"}, M, {"Subscription_Id", "Type"}, "M", JoinKind.FullOuter), "M",
            {"Subscription_Id", "Type", "Azure_ARM_Count"}, {"M_Sid", "M_Type", "Azure_ARM_Count"}),
    SubNames = Table.Group(I[Res], {"Subscription_Id"}, {{"Subscription_Name", each FirstOf([Subscription_Name]), type text}}),
    K = Table.AddColumn(J, "Row", each
        let sid = if [Subscription_Id] = null then [M_Sid] else [Subscription_Id],
            ty = if [Type] = null then [M_Type] else [Type],
            a = if [Resource_Graph_Count] = null then 0 else [Resource_Graph_Count],
            m = if [Azure_ARM_Count] = null then 0 else [Azure_ARM_Count]
        in [Subscription_Id = sid, Type = ty, Resource_Graph_Count = a,
            Azure_ARM_Count = if I[ARMres] = null then null else m,
            Difference = if I[ARMres] = null then null else a - m,
            Result = if I[ARMres] = null then "Azure ARM export not loaded" else if a = m then "Match" else "Mismatch"]),
    X = Table.ExpandRecordColumn(Table.SelectColumns(K, {"Row"}), "Row", {"Subscription_Id", "Type", "Resource_Graph_Count", "Azure_ARM_Count", "Difference", "Result"}),
    N = Table.ExpandTableColumn(Table.NestedJoin(X, {"Subscription_Id"}, SubNames, {"Subscription_Id"}, "S", JoinKind.LeftOuter), "S", {"Subscription_Name"}),
    Out = Table.SelectColumns(N, {"Subscription_Name", "Subscription_Id", "Type", "Resource_Graph_Count", "Azure_ARM_Count", "Difference", "Result"}),
    Result = Table.Sort(Out, {{"Result", Order.Descending}, {"Subscription_Name", Order.Ascending}, {"Type", Order.Ascending}})
in
    Result
