let
    I = Inv,
    FirstOf = I[FirstOf],
    ArmLoaded = I[ARMrg] <> null,
    CostsLoaded = I[Costs] <> null,
    ResRG = Table.Group(I[Res], {"RGKey"}, {{"Res_Count", each Table.RowCount(_), Int64.Type},
            {"R_Sid", each _{0}[Subscription_Id], type text}, {"R_Sname", each _{0}[Subscription_Name], type text}, {"R_Rg", each _{0}[Resource_Group], type text}}),
    AgT = if I[ARGrg] = null then #table({"RGKey", "Subscription_Name", "Resource_Group"}, {}) else I[ARGrg],
    Ag = Table.Group(AgT, {"RGKey"}, {{"A_Sname", each _{0}[Subscription_Name], type text}, {"A_Rg", each _{0}[Resource_Group], type text}}),
    AmT = if ArmLoaded then Table.Distinct(Table.SelectColumns(I[ARMrg], {"RGKey"})) else #table({"RGKey"}, {}),
    CoT = if CostsLoaded then I[Costs] else #table({"RGKey", "Cost_Subscription_Name", "Cost_Resource_Group", "Cost_USD", "Cost_Per_Day", "Currency", "Disposition", "Disposition_Detail"}, {}),
    Keys = List.Distinct(List.Combine({ResRG[RGKey], Ag[RGKey], AmT[RGKey], CoT[RGKey]})),
    Base = Table.FromList(Keys, Splitter.SplitByNothing(), {"RGKey"}),
    J1 = Table.ExpandTableColumn(Table.NestedJoin(Base, {"RGKey"}, ResRG, {"RGKey"}, "R", JoinKind.LeftOuter), "R", {"Res_Count", "R_Sname", "R_Rg"}),
    J2 = Table.ExpandTableColumn(Table.NestedJoin(J1, {"RGKey"}, Table.AddColumn(Ag, "A_Hit", each true), {"RGKey"}, "A", JoinKind.LeftOuter), "A", {"A_Sname", "A_Rg", "A_Hit"}),
    J3 = Table.ExpandTableColumn(Table.NestedJoin(J2, {"RGKey"}, Table.AddColumn(AmT, "M_Hit", each true), {"RGKey"}, "M", JoinKind.LeftOuter), "M", {"M_Hit"}),
    J4 = Table.ExpandTableColumn(Table.NestedJoin(J3, {"RGKey"}, Table.AddColumn(CoT, "C_Hit", each true), {"RGKey"}, "C", JoinKind.LeftOuter), "C",
            {"Cost_Subscription_Name", "Cost_Resource_Group", "Cost_USD", "Cost_Per_Day", "Currency", "Disposition", "Disposition_Detail", "C_Hit"}),
    Rows = Table.AddColumn(J4, "Row", each
        let p = Text.Split([RGKey], "|"),
            inArg = [Res_Count] <> null or [A_Hit] = true,
            inArm = if ArmLoaded then [M_Hit] = true else inArg,
            inCost = [C_Hit] = true,
            yn = (b) => if b then "Yes" else "No",
            result = if not CostsLoaded then "Cost report not loaded"
                     else if inArg and inArm and inCost then "Confirmed in all sources"
                     else if inArg and inArm and not inCost then "No cost recorded (normal for groups with free or no resources)"
                     else if not inArg and not inArm and inCost then "Cost report only: outside assessor access, or deleted"
                     else if inArg <> inArm then "Resource Graph and Azure ARM disagree: recheck"
                     else "Review"
        in [Subscription_Name = FirstOf({[A_Sname], [R_Sname], [Cost_Subscription_Name]}),
            Subscription_Id = p{0},
            Resource_Group = FirstOf({[A_Rg], [R_Rg], [Cost_Resource_Group], p{1}}),
            In_Resource_Graph = yn(inArg),
            In_Azure_ARM = if ArmLoaded then yn(inArm) else "Not checked",
            In_Cost_Report = if CostsLoaded then yn(inCost) else "Not loaded",
            Resource_Count = if [Res_Count] = null then 0 else [Res_Count],
            Cost_USD = [Cost_USD], Cost_Per_Day = [Cost_Per_Day], Currency = [Currency],
            Disposition = if inCost then [Disposition] else "", Disposition_Detail = if inCost then [Disposition_Detail] else "",
            Result = result]),
    Out = Table.ExpandRecordColumn(Table.SelectColumns(Rows, {"Row"}), "Row",
            {"Subscription_Name", "Subscription_Id", "Resource_Group", "In_Resource_Graph", "In_Azure_ARM", "In_Cost_Report", "Resource_Count",
             "Cost_USD", "Cost_Per_Day", "Currency", "Disposition", "Disposition_Detail", "Result"}),
    Result = Table.Sort(Out, {{"Result", Order.Ascending}, {"Subscription_Name", Order.Ascending}, {"Resource_Group", Order.Ascending}})
in
    Result
