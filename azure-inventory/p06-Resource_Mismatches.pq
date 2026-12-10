let
    I = Inv,
    Cols = {"Found_In", "Subscription_Id", "Resource_Group", "Name", "Type", "Id"},
    Result = if I[ARMres] = null then #table(Cols, {{"Azure ARM export not loaded", "", "", "", "", ""}}) else
        let ArgIds = List.Buffer(I[Res][Id]),
            ArmIds = List.Buffer(I[ARMres][Id]),
            OnlyArg = Table.AddColumn(Table.SelectRows(I[Res], each not List.Contains(ArmIds, [Id])), "Found_In", each "Resource Graph only", type text),
            OnlyArm = Table.AddColumn(Table.SelectRows(I[ARMres], each not List.Contains(ArgIds, [Id])), "Found_In", each "Azure ARM only", type text),
            Both = Table.Combine({Table.SelectColumns(OnlyArg, Cols), Table.SelectColumns(OnlyArm, Cols)})
        in if Table.IsEmpty(Both) then #table(Cols, {{"None: both sources list the same resources", "", "", "", "", ""}}) else Table.Sort(Both, {{"Found_In", Order.Ascending}, {"Type", Order.Ascending}, {"Name", Order.Ascending}})
in
    Result
