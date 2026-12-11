// RG_Validation: paste as ONE Blank Query named RG_Validation. Reads C:\Migration\ResourceInventory\ (edit Root in the Helpers block if your folder differs).
let
    Helpers =
        let
        Root = "C:\Migration\ResourceInventory\",
        Files = Table.SelectRows(Folder.Files(Root), each Text.Lower([Folder Path]) = Text.Lower(Root) and List.Contains({".csv", ".xlsx"}, Text.Lower([Extension])) and not Text.StartsWith([Name], "~")),
        ReadCsv = (c as binary) as table => Table.PromoteHeaders(Csv.Document(c, [Delimiter=",", Encoding=65001, QuoteStyle=QuoteStyle.Csv]), [PromoteAllScalars=true]),
        // Finds the header row in the first 20 rows (a row with 2+ known column names); 0 if none found.
        HeaderWords = {"disposition", "resource group", "resourcegroup", "resourcegroupid", "resource group id", "subscription id", "subscriptionid", "subscription name", "cost", "id", "name", "type"},
        HeaderRow = (d as table) as number => List.PositionOf(List.Transform(List.FirstN(Table.ToRows(d), 20),
                        (r) => List.Count(List.Select(r, (v) => List.Contains(HeaderWords, Lower(v)))) >= 2), true),
        // .xlsx: uses the first sheet that has a recognizable header row (else the first sheet), skipping any title rows above it.
        ReadXlsx = (c as binary) as table =>
            let wb = Excel.Workbook(c, false),
                sheets = Table.SelectRows(wb, each [Kind] = "Sheet"),
                pool = if Table.IsEmpty(sheets) then Table.SelectRows(wb, each [Kind] = "Table") else sheets,
                withHits = Table.AddColumn(pool, "Hdr", each HeaderRow([Data])),
                good = Table.SelectRows(withHits, each [Hdr] >= 0),
                pick = if Table.IsEmpty(good) then withHits{0} else good{0},
                skip = if pick[Hdr] < 0 then 0 else pick[Hdr]
            in Table.PromoteHeaders(Table.Skip(pick[Data], skip), [PromoteAllScalars=true]),
        // .csv: same title-row handling (files with headers on row 1 are read exactly as before).
        ReadCsvSmart = (c as binary) as table =>
            let d = Csv.Document(c, [Delimiter=",", Encoding=65001, QuoteStyle=QuoteStyle.Csv]), k = HeaderRow(d)
            in Table.PromoteHeaders(Table.Skip(d, if k < 0 then 0 else k), [PromoteAllScalars=true]),
        ReadFile = (row as record) as table => if Text.Lower(row[Extension]) = ".xlsx" then ReadXlsx(row[Content]) else ReadCsvSmart(row[Content]),
        // Returns the file's column that matches the FIRST candidate in priority order (case/space-insensitive).
        FindCol = (tbl as table, candidates as list, optional required as logical) =>
            let names = Table.ColumnNames(tbl),
                norm = List.Transform(names, (n) => Text.Lower(Text.Trim(Text.Remove(n, {"#(feff)"})))),   // ignore a UTF-8 byte-order mark
                pos = List.Select(List.Transform(candidates, (c) => List.PositionOf(norm, Text.Lower(Text.Trim(c)))), (k) => k >= 0)
            in if List.IsEmpty(pos)
               then (if required = false then null else error Error.Record("Column not found", "Expected one of: " & Text.Combine(candidates, ", "), "Columns in file: " & Text.Combine(names, ", ")))
               else names{pos{0}},
        ColOrBlank = (tbl as table, col) => if col = null then List.Repeat({""}, Table.RowCount(tbl)) else Table.Column(tbl, col),
        Lower = (v) => if v = null then "" else Text.Lower(Text.Trim(Text.From(v))),
        FilesByTag = (tag as text) as table => Table.SelectRows(Files, each Text.Contains([Name], "_" & tag & "_")),
        LatestByTag = (tag as text) as table =>
            let m = Table.Sort(FilesByTag(tag), {{"Name", Order.Descending}})
            in if Table.IsEmpty(m) then error Error.Record("File not found", "No file with _" & tag & "_ in its name in " & Root) else ReadFile(m{0}),
        AfterTag = (fileName as text, ext as text, tag as text) as text =>
            Text.BeforeDelimiter(Text.AfterDelimiter(Text.Replace(fileName, ext, ""), "_" & tag & "_"), "_", {0, RelativePosition.FromEnd})
        in
            [ReadCsv = ReadCsv, FindCol = FindCol, ColOrBlank = ColOrBlank, Lower = Lower, FilesByTag = FilesByTag, LatestByTag = LatestByTag, AfterTag = AfterTag],
    Inv =
        let
        H = Helpers,
        L = H[Lower],
        Opt = (tag as text) => if Table.IsEmpty(H[FilesByTag](tag)) then null else H[LatestByTag](tag),
        Col = (t as table, c as list, req as logical) => H[FindCol](t, c, req),
        Get = (t as table, c as list) as list => H[ColOrBlank](t, Col(t, c, false)),
        Key = (sid, rg) => L(sid) & "|" & L(rg),
        ParseNum = (v) => let s = Text.Remove(if v = null then "" else Text.From(v), {"$", ",", " "}) in if s = "" then null else try Number.FromText(s, "en-US") otherwise null,
        Txt = (v) => if v = null then "" else Text.Trim(Text.From(v)),
        FirstOf = (lst as list) => List.First(List.Select(lst, (x) => x <> null and Text.Trim(Text.From(x)) <> ""), ""),
        // Keep / Delete / Keep-Customer, whatever explanation follows the word
        DispCat = (v) => let t = Text.Lower(Txt(v)) in
            if t = "" then "Not set"
            else if Text.StartsWith(t, "keep-customer") or Text.StartsWith(t, "keep - customer") or Text.StartsWith(t, "keep customer") then "Keep-Customer"
            else if Text.StartsWith(t, "delete") then "Delete"
            else if Text.StartsWith(t, "keep") and Text.Contains(t, "customer") then "Keep-Customer"
            else if Text.StartsWith(t, "keep") then "Keep"
            else "Other (see detail)",

        // 1) Resource Graph: resources (required)
        R0 = H[LatestByTag]("ARG_Resources"),
        R1 = Table.FromColumns({
                List.Transform(Table.Column(R0, Col(R0, {"id"}, true)), L),
                Get(R0, {"name"}),
                List.Transform(Table.Column(R0, Col(R0, {"type"}, true)), L),
                Get(R0, {"resourceGroup", "resource group"}),
                List.Transform(Get(R0, {"subscriptionId", "subscription id"}), L),
                Get(R0, {"subscriptionName", "subscription name"}),
                Get(R0, {"location"}), Get(R0, {"kind"}), Get(R0, {"sku"}), Get(R0, {"identityType"}), Get(R0, {"tags"})
            }, {"Id", "Name", "Type", "Resource_Group", "Subscription_Id", "Subscription_Name", "Location", "Kind", "Sku", "Identity_Type", "Tags"}),
        Res = Table.Buffer(Table.AddColumn(R1, "RGKey", each Key([Subscription_Id], [Resource_Group]), type text)),

        // 2) Resource Graph: resource groups (optional)
        G0 = Opt("ARG_ResourceGroups"),
        ARGrg = if G0 = null then null else Table.Buffer(
            let t = Table.FromColumns({List.Transform(Get(G0, {"subscriptionId", "subscription id"}), L), Get(G0, {"subscriptionName", "subscription name"}), Get(G0, {"resourceGroup", "name"})},
                                      {"Subscription_Id", "Subscription_Name", "Resource_Group"})
            in Table.AddColumn(t, "RGKey", each Key([Subscription_Id], [Resource_Group]), type text)),

        // 3) Azure Resource Manager (Cloud Shell) export (optional)
        A0 = Opt("ARM_Resources"),
        ARMres = if A0 = null then null else Table.Buffer(Table.FromColumns({
                List.Transform(Table.Column(A0, Col(A0, {"Id"}, true)), L),
                List.Transform(Get(A0, {"SubscriptionId"}), L),
                Get(A0, {"ResourceGroup"}), Get(A0, {"Name"}),
                List.Transform(Get(A0, {"Type"}), L)
            }, {"Id", "Subscription_Id", "Resource_Group", "Name", "Type"})),
        B0 = Opt("ARM_ResourceGroups"),
        ARMrg = if B0 = null then null else Table.Buffer(
            let t = Table.FromColumns({List.Transform(Get(B0, {"SubscriptionId"}), L), Get(B0, {"ResourceGroup"})}, {"Subscription_Id", "Resource_Group"})
            in Table.AddColumn(t, "RGKey", each Key([Subscription_Id], [Resource_Group]), type text)),

        // 4) Cost report by resource group (optional)
        // Cost report: a table named AzureCosts inside this workbook (for protected files you can copy but not export), else a _AzureCosts_ file in the folder.
        CW = try Excel.CurrentWorkbook() otherwise #table({"Name", "Content"}, {}),
        CWHit = Table.SelectRows(CW, each [Name] = "AzureCosts"),
        C0 = if not Table.IsEmpty(CWHit) then CWHit{0}[Content] else Opt("AzureCosts"),
        CostsRaw = if C0 = null then null else
            if Col(C0, {"resource group", "resourcegroup", "resource group name", "resourcegroupname"}, false) = null
               and Col(C0, {"resourcegroupid", "resource group id", "resourcergroupid", "resource group resource id"}, false) = null
            then error Error.Record("Cost file columns not recognized", "Need a Resource Group or Resource Group ID column", "Columns in file: " & Text.Combine(Table.ColumnNames(C0), ", "))
            else
            let t = Table.FromColumns({
                        Get(C0, {"subscription id", "subscriptionid", "subscription_id"}),
                        Get(C0, {"resource group", "resourcegroup", "resource group name", "resourcegroupname"}),
                        Get(C0, {"resourcegroupid", "resource group id", "resourcergroupid", "resource group resource id"}),
                        Get(C0, {"subscription name", "subscriptionname", "subscription"}),
                        Get(C0, {"cost usd", "costusd", "cost (usd)"}),
                        Get(C0, {"cost"}),
                        Get(C0, {"cost per day", "costperday", "cost/day"}),
                        Get(C0, {"currency"}),
                        Get(C0, {"disposition"}),
                        Get(C0, {"disposition2", "disposition 2", "explanation", "reason", "justification", "notes", "note", "comment", "comments"})
                    }, {"Sid", "Rg", "RgId", "Subscription_Name", "CostUsd", "Cost", "PerDay", "Currency", "Disposition", "Explanation"}),
                keyed = Table.AddColumn(t, "RGKey", each
                    let p = Text.Split(L([RgId]), "/"),
                        s = if L([Sid]) <> "" then L([Sid]) else if List.Count(p) > 2 then p{2} else "",
                        r = if L([Rg]) <> "" then L([Rg]) else if List.Count(p) > 4 then p{4} else ""
                    in s & "|" & r, type text)
            in Table.SelectRows(keyed, each [RGKey] <> "|"),
        Costs = if CostsRaw = null then null else Table.Buffer(Table.Group(CostsRaw, {"RGKey"}, {
            {"Cost_Subscription_Name", each FirstOf([Subscription_Name]), type text},
            {"Cost_Resource_Group", each FirstOf([Rg]), type text},
            {"Cost_USD", each List.Sum(List.RemoveNulls(List.Transform(Table.ToRecords(_), (r) => let u = ParseNum(r[CostUsd]) in if u <> null then u else ParseNum(r[Cost])))), type nullable number},
            {"Cost_Per_Day", each List.Sum(List.RemoveNulls(List.Transform([PerDay], ParseNum))), type nullable number},
            {"Currency", each FirstOf([Currency]), type text},
            {"Disposition", each let cats = List.Distinct(List.Select(List.Transform([Disposition], DispCat), (x) => x <> "Not set"))
                                 in if List.Count(cats) = 0 then "Not set" else if List.Count(cats) = 1 then cats{0} else "Conflicting (see detail)", type text},
            {"Disposition_Detail", each Text.Combine(List.Distinct(List.Select(List.Transform(Table.ToRecords(_),
                (r) => Txt(r[Disposition]) & (if Txt(r[Explanation]) = "" then "" else " - " & Txt(r[Explanation]))), (x) => x <> "")), "; "), type text}})),

        // 5) Migration flags (optional)
        F0 = Opt("ARG_MigrationFlags"),
        Flags = if F0 = null then null else Table.Buffer(
            let names = {"f_mi", "f_uami", "f_kv", "f_sql", "f_aks", "f_pip", "f_pubstorage", "f_law"},
                labels = {"Managed identity: re-enable and re-grant after a directory change",
                          "User-assigned identity: recreate and re-grant",
                          "Key Vault: tenant ID and access to reconfigure",
                          "SQL server with Entra admin: turn off Entra-only auth before a directory change",
                          "AKS cluster: cannot change directory, redeploy",
                          "Public IP: review exposure",
                          "Storage open to public network: review exposure",
                          "Log Analytics workspace: Sentinel and data connectors to rebuild"},
                cols = List.Transform(names, (n) => Col(F0, {n}, false)),
                idc = Col(F0, {"id"}, true),
                Truthy = (v) => List.Contains({"true", "1", "yes", "y"}, L(v)),
                check = if List.NonNullCount(cols) = 0
                        then error Error.Record("Migration flag columns not found", "Expected columns f_mi, f_uami, f_kv, f_sql, f_aks, f_pip, f_pubstorage, f_law",
                                                "Columns in file: " & Text.Combine(Table.ColumnNames(F0), ", "))
                        else true,
                out = List.Transform(Table.ToRecords(F0), (r) => [
                    Id = L(Record.Field(r, idc)),
                    Migration_Flags = Text.Combine(List.Select(List.Transform(List.Positions(names),
                        (i) => let c = cols{i} in if c <> null and Truthy(Record.Field(r, c)) then labels{i} else ""), (x) => x <> ""), "; ")])
            in if check then Table.FromRecords(out, type table [Id = text, Migration_Flags = text]) else null)
        in
            [Res = Res, ARGrg = ARGrg, ARMres = ARMres, ARMrg = ARMrg, Costs = Costs, Flags = Flags, FirstOf = FirstOf, L = L, C0 = C0, CostsRaw = CostsRaw, CWNames = CW[Name]],
    RG_Validation =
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
in
    RG_Validation
