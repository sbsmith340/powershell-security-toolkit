let
    I = Inv,
    ResKeys = List.Buffer(List.Distinct(I[Res][RGKey])),
    CostKeys = if I[Costs] = null then {} else List.Buffer(I[Costs][RGKey]),
    Matched = List.Count(List.Select(CostKeys, (k) => List.Contains(ResKeys, k))),
    Show = (lst as list) => Text.Combine(List.Transform(List.FirstN(lst, 3), (x) => "[" & Text.From(x) & "]"), "   "),
    Raw = I[CostsRaw],
    Rows = {
        {"Tables found in this workbook", Text.Combine(List.Transform(I[CWNames], Text.From), ", ")},
        {"Cost source columns read", if I[C0] = null then "NONE (cost report not loaded)" else Text.Combine(Table.ColumnNames(I[C0]), ", ")},
        {"Cost source rows", if I[C0] = null then "0" else Text.From(Table.RowCount(I[C0]))},
        {"Cost rows with a usable key", if Raw = null then "0" else Text.From(Table.RowCount(Raw))},
        {"Sample raw SubscriptionId values", if Raw = null then "" else Show(Raw[Sid])},
        {"Sample raw ResourceGroup values", if Raw = null then "" else Show(Raw[Rg])},
        {"Sample raw ResourceGroupId values", if Raw = null then "" else Show(Raw[RgId])},
        {"Sample cost keys (subscription|resource group)", Show(CostKeys)},
        {"Sample resource keys (subscription|resource group)", Show(ResKeys)},
        {"Cost resource groups", Text.From(List.Count(CostKeys))},
        {"Resource groups that have resources", Text.From(List.Count(ResKeys))},
        {"Cost resource groups that MATCH a resource", Text.From(Matched)}
    }
in
    #table({"Check", "Value"}, Rows)
