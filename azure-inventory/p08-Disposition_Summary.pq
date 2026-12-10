let
    I = Inv,
    Result = if I[Costs] = null then #table({"Disposition", "Resource_Groups", "Resources", "Flagged_Resources", "Cost_USD", "Cost_Per_Day"}, {{"Cost report not loaded", null, null, null, null, null}}) else
        let CostsT = I[Costs],
            ResD = Table.TransformColumns(Table.ExpandTableColumn(Table.NestedJoin(I[Res], {"RGKey"}, CostsT, {"RGKey"}, "C", JoinKind.LeftOuter), "C", {"Disposition"}),
                    {{"Disposition", each if _ = null then "Not in cost report" else _, type text}}),
            FlagIds = if I[Flags] = null then {} else List.Buffer(Table.SelectRows(I[Flags], each [Migration_Flags] <> "")[Id]),
            ResCounts = Table.Group(ResD, {"Disposition"}, {{"Resources", each Table.RowCount(_), Int64.Type},
                    {"Flagged_Resources", each List.Count(List.Select([Id], (x) => List.Contains(FlagIds, x))), Int64.Type}}),
            RGCounts = Table.Group(CostsT, {"Disposition"}, {{"Resource_Groups", each Table.RowCount(_), Int64.Type},
                    {"Cost_USD", each List.Sum(List.RemoveNulls([Cost_USD])), type nullable number},
                    {"Cost_Per_Day", each List.Sum(List.RemoveNulls([Cost_Per_Day])), type nullable number}}),
            J = Table.ExpandTableColumn(Table.NestedJoin(RGCounts, {"Disposition"}, ResCounts, {"Disposition"}, "R", JoinKind.FullOuter), "R",
                    {"Disposition", "Resources", "Flagged_Resources"}, {"R_Disp", "Resources", "Flagged_Resources"}),
            K = Table.AddColumn(J, "D", each if [Disposition] = null then [R_Disp] else [Disposition], type text),
            Out = Table.SelectColumns(Table.RenameColumns(Table.RemoveColumns(K, {"Disposition", "R_Disp"}), {{"D", "Disposition"}}),
                    {"Disposition", "Resource_Groups", "Resources", "Flagged_Resources", "Cost_USD", "Cost_Per_Day"})
        in Table.Sort(Out, {{"Disposition", Order.Ascending}})
in
    Result
