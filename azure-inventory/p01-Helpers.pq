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
    [ReadCsv = ReadCsv, FindCol = FindCol, ColOrBlank = ColOrBlank, Lower = Lower, FilesByTag = FilesByTag, LatestByTag = LatestByTag, AfterTag = AfterTag]
