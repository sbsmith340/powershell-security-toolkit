let
    Root = "C:\Migration\Consolidate\",
    Files = Table.SelectRows(Folder.Files(Root), each [Folder Path] = Root and Text.Lower([Extension]) = ".csv"),
    ReadCsv = (c as binary) as table => Table.PromoteHeaders(Csv.Document(c, [Delimiter=",", Encoding=65001, QuoteStyle=QuoteStyle.Csv]), [PromoteAllScalars=true]),
    FindCol = (tbl as table, candidates as list, optional required as logical) =>
        let names = Table.ColumnNames(tbl),
            lc = List.Transform(candidates, Text.Lower),
            hits = List.Select(names, (n) => List.Contains(lc, Text.Lower(Text.Trim(n))))
        in if List.IsEmpty(hits) then (if required = false then null else error Error.Record("Column not found", "Expected one of: " & Text.Combine(candidates, ", "), "Columns in file: " & Text.Combine(names, ", "))) else hits{0},
    ColOrBlank = (tbl as table, col) => if col = null then List.Repeat({""}, Table.RowCount(tbl)) else Table.Column(tbl, col),
    Lower = (v) => if v = null then "" else Text.Lower(Text.Trim(Text.From(v))),
    FilesByTag = (tag as text) as table => Table.SelectRows(Files, each Text.Contains([Name], "_" & tag & "_")),
    LatestByTag = (tag as text) as table =>
        let m = Table.Sort(FilesByTag(tag), {{"Name", Order.Descending}})
        in if Table.IsEmpty(m) then error Error.Record("File not found", "No file with _" & tag & "_ in its name in " & Root) else ReadCsv(m{0}[Content]),
    AfterTag = (fileName as text, ext as text, tag as text) as text =>
        Text.BeforeDelimiter(Text.AfterDelimiter(Text.Replace(fileName, ext, ""), "_" & tag & "_"), "_", {0, RelativePosition.FromEnd})
in
    [ReadCsv = ReadCsv, FindCol = FindCol, ColOrBlank = ColOrBlank, Lower = Lower, FilesByTag = FilesByTag, LatestByTag = LatestByTag, AfterTag = AfterTag]
