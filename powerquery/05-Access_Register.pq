let
    H = Helpers,
    NK = (v) => Text.Select(Text.Lower(if v = null then "" else Text.From(v)), {"a".."z"}),

    // Hire list (one row per person moving over) - matched by first + last name
    Hires0 = H[LatestByTag]("HireRegister"),
    HF = H[FindCol](Hires0, {"first name", "firstname", "first"}, true),
    HL = H[FindCol](Hires0, {"last name", "lastname", "last", "surname"}, true),
    HO = H[FindCol](Hires0, {"Karna UPN", "Karna_UPN", "Source UPN", "Source_UPN", "Confirmed UPN"}, false),
    HA = H[FindCol](Hires0, {"Other Karna Accounts", "Other Accounts", "Additional Accounts", "Admin Accounts", "ADP Accounts", "Privileged Accounts"}, false),
    Hires = Table.SelectRows(Hires0, each NK(Record.Field(_, HF)) <> "" or NK(Record.Field(_, HL)) <> ""),

    // Optional corrections file ..._HireOverrides_<date>.csv  (first name, last name, Karna UPN, Other Karna Accounts, Note)
    // Keeps the original hire list untouched. Karna UPN = "none" marks someone confirmed to have no Karna account.
    OvFiles = H[FilesByTag]("HireOverrides"),
    OvRaw = if Table.IsEmpty(OvFiles) then null else H[LatestByTag]("HireOverrides"),
    OvTbl = if OvRaw = null then #table({"OKey", "OUPN", "OOther", "ONote"}, {}) else
        let oF = H[FindCol](OvRaw, {"first name", "firstname", "first"}, true),
            oL = H[FindCol](OvRaw, {"last name", "lastname", "last", "surname"}, true),
            oU = H[FindCol](OvRaw, {"Karna UPN", "Karna_UPN", "UPN"}, false),
            oA = H[FindCol](OvRaw, {"Other Karna Accounts", "Other Accounts"}, false),
            oN = H[FindCol](OvRaw, {"Note", "Notes", "Reason"}, false)
        in Table.Buffer(Table.FromColumns({
                List.Transform(Table.ToRecords(OvRaw), (r) => NK(Record.Field(r, oF)) & "|" & NK(Record.Field(r, oL))),
                H[ColOrBlank](OvRaw, oU), H[ColOrBlank](OvRaw, oA), H[ColOrBlank](OvRaw, oN)}, {"OKey", "OUPN", "OOther", "ONote"})),
    OvFor = (fk as text, lk as text) => let m = Table.SelectRows(OvTbl, each [OKey] = fk & "|" & lk) in if Table.IsEmpty(m) then null else m{0},
    NoAcctWords = {"none", "n/a", "na", "-", "no account", "no karna account"},

    // Entra user export
    EUraw = H[LatestByTag]("EntraUsers"),
    EF = (c, req) => H[FindCol](EUraw, c, req),
    EU0 = Table.FromColumns({
            Table.Column(EUraw, EF({"userPrincipalName", "User principal name", "UPN"}, true)),
            H[ColOrBlank](EUraw, EF({"givenName", "First name", "Given name"}, false)),
            H[ColOrBlank](EUraw, EF({"surname", "Last name"}, false)),
            H[ColOrBlank](EUraw, EF({"displayName", "Display name"}, false)),
            H[ColOrBlank](EUraw, EF({"accountEnabled", "Account enabled"}, false)),
            H[ColOrBlank](EUraw, EF({"department", "Department"}, false)),
            H[ColOrBlank](EUraw, EF({"jobTitle", "Job title"}, false)),
            H[ColOrBlank](EUraw, EF({"userType", "User type"}, false))
        }, {"UPN", "Given", "Surname", "Display", "Enabled", "Department", "Title", "UserType"}),
    EU1 = Table.SelectRows(EU0, each H[Lower]([UserType]) <> "guest" and H[Lower]([UPN]) <> ""),
    EU = Table.Buffer(Table.AddColumn(Table.AddColumn(Table.AddColumn(Table.AddColumn(Table.AddColumn(Table.AddColumn(Table.AddColumn(Table.AddColumn(EU1,
            "UPNKey", each H[Lower]([UPN])),
            "GKey", each NK([Given])), "SKey", each NK([Surname])), "Key", each NK([Given]) & "|" & NK([Surname])),
            "DKey", each NK([Display])), "LKey", each NK(Text.BeforeDelimiter(Text.From([UPN]), "@"))),
            "Local", each Text.Lower(Text.BeforeDelimiter(Text.From([UPN]), "@"))),
            // Secondary accounts: <initial><last>_<suffix> (e.g. jolson_adp, jolson_dp) or anything named adp/admin
            "Secondary", each Text.Contains([Local], "_") or Text.Contains([Local], "adp") or Text.Contains([Local], "admin"))),
    EnabledMap = Record.FromList(List.Transform(EU[Enabled], (v) => H[Lower](v)), EU[UPNKey]),

    // 1) Main account match. When several accounts match, the plain (non-suffix) account wins.
    Prefer = (t as table) as table => let m = Table.SelectRows(t, each not [Secondary]) in if Table.RowCount(m) > 0 then m else t,
    Matched = Table.AddColumn(Hires, "M", each
        let fk = NK(Record.Field(_, HF)), lk = NK(Record.Field(_, HL)),
            o = OvFor(fk, lk),
            ovFile = if o = null then "" else H[Lower](o[OUPN]),
            ov = if ovFile <> "" then ovFile else if HO = null then "" else H[Lower](Record.Field(_, HO)),
            noAcct = List.Contains(NoAcctWords, ov),
            ex = Prefer(Table.SelectRows(EU, (u) => fk <> "" and lk <> "" and u[Key] = fk & "|" & lk)),
            di = Prefer(Table.SelectRows(EU, (u) => fk <> "" and lk <> "" and u[DKey] = fk & lk)),
            nr = Prefer(Table.SelectRows(EU, (u) => fk <> "" and lk <> "" and u[SKey] = lk and Text.StartsWith(u[GKey], Text.Start(fk, 1)))),
            hits = if Table.RowCount(ex) > 0 then ex else if Table.RowCount(di) > 0 then di else nr,
            n = Table.RowCount(hits),
            status = if noAcct then "No Karna account (confirmed)"
                     else if ov <> "" then "Confirmed (manual)"
                     else if Table.RowCount(ex) > 0 or Table.RowCount(di) > 0 then (if n = 1 then "Exact" else "Ambiguous")
                     else if n = 1 then "Likely (review)" else if n > 1 then "Possible (review)" else "No match"
        in [Match_Status = status,
            Source_UPN_Final = if noAcct then "" else if ov <> "" then ov else if n = 1 then hits{0}[UPNKey] else "",
            Candidates = if ov = "" and n > 1 then Text.Combine(List.Transform(Table.ToRecords(hits), (r) => r[Display] & " <" & r[UPN] & ">"), "; ") else ""]),
    Keyed = Table.ExpandRecordColumn(Matched, "M", {"Match_Status", "Source_UPN_Final", "Candidates"}),

    // 2) Other accounts owned by the same person (active or disabled). Last name must always match:
    //    <first initial><last name>_<any suffix>  e.g. jolson_adp, jolson_dp
    //    <first initial><last name>adp / adm      e.g. jolsonadp
    //    display name containing the full first + last name and "adp" or "admin"
    WithAccts = Table.Buffer(Table.AddColumn(Keyed, "Accts", each
        let fk = NK(Record.Field(_, HF)), lk = NK(Record.Field(_, HL)), p = [Source_UPN_Final],
            fi = Text.Start(fk, 1),
            auto = if p = "" or fk = "" or lk = "" then {} else
                Table.SelectRows(EU, (u) => u[UPNKey] <> p
                    // guard: if the account records a first name, it must be this person's
                    and (u[GKey] = "" or u[GKey] = fk or Text.Contains(u[DKey], fk))
                    and (
                    (Text.Contains(u[Local], "_") and NK(Text.BeforeDelimiter(u[Local], "_")) = fi & lk) or
                    Text.StartsWith(u[LKey], fi & lk & "adp") or
                    Text.StartsWith(u[LKey], fi & lk & "adm") or
                    (Text.Contains(u[DKey], fk & lk) and (Text.Contains(u[DKey], "adp") or Text.Contains(u[DKey], "admin")))
                ))[UPNKey],
            o = OvFor(fk, lk),
            manualText = (if HA = null then "" else H[Lower](Record.Field(_, HA))) & ";" & (if o = null then "" else H[Lower](o[OOther])),
            manual = List.Select(List.Transform(Text.SplitAny(manualText, ";, "), Text.Trim), each _ <> ""),
            // If the hire list names the other accounts, use only those (overrides automatic matching)
            others = if List.IsEmpty(manual) then auto else manual
        in List.Distinct(List.Select({p} & others, each _ <> "")))),
    AllAccts = List.Buffer(List.Distinct(List.Combine(WithAccts[Accts]))),
    // Any account linked to more than one hire (same main account, or same admin account) needs a human check
    Pairs = Table.ExpandListColumn(Table.SelectColumns(WithAccts, {"Accts"}), "Accts"),
    Shared = List.Buffer(Table.SelectRows(Table.Group(Pairs, {"Accts"}, {{"C", each Table.RowCount(_), Int64.Type}}), each [C] > 1)[Accts]),
    InScope = (t as table, col as text) as table => Table.Buffer(Table.SelectRows(t, each List.Contains(AllAccts, Record.Field(_, col)))),

    M0 = Table.NestedJoin(WithAccts, {"Source_UPN_Final"}, Table.SelectColumns(EU, {"UPNKey", "Enabled", "Department", "Title"}), {"UPNKey"}, "E", JoinKind.LeftOuter),
    X0 = Table.ExpandTableColumn(M0, "E", {"Enabled", "Department", "Title"}, {"Source_Enabled", "Source_Department", "Source_Title"}),

    // Lookup tables, narrowed to the hires' own accounts.
    // Entra roles listed by display name instead of email are converted using the user export (only when the name is unique).
    DispMap = Table.SelectRows(Table.Group(EU, {"DKey"}, {{"N", each Table.RowCount(_), Int64.Type}, {"MapUPN", each _{0}[UPNKey], type text}}), each [N] = 1),
    RolesK = Table.AddColumn(Entra_Roles, "DKeyR", each NK([UPN])),
    RolesJ = Table.ExpandTableColumn(Table.NestedJoin(RolesK, {"DKeyR"}, DispMap, {"DKey"}, "D", JoinKind.LeftOuter), "D", {"MapUPN"}),
    RolesA = Table.AddColumn(RolesJ, "Acct", each if Text.Contains([UPN], "@") or [MapUPN] = null then [UPN] else [MapUPN], type text),
    Roles = InScope(RolesA, "Acct"),
    AzU = InScope(Table.SelectRows(Azure_All, each [PrincipalType] = "user"), "UPN"),
    GA = Table.AddColumn(Table.SelectRows(Azure_All, each [PrincipalType] = "group"), "GroupKey", each H[Lower]([Principal])),
    GMh = InScope(Group_Members, "UPN"),
    GMk = Table.AddColumn(GMh, "GroupKey", each H[Lower]([Group])),
    J = Table.NestedJoin(GA, {"GroupKey"}, GMk, {"GroupKey"}, "M", JoinKind.Inner),
    Via = Table.Buffer(Table.ExpandTableColumn(Table.RemoveColumns(J, {"UPN"}), "M", {"UPN"})),
    Fmt = (r) => r[Role] & (if r[AssignmentState] = "Eligible" then " (Eligible)" else "") & " @ " & (if r[Scope] = null then "" else List.Last(Text.Split(r[Scope], "/"))) & " [" & (if r[SubscriptionId] = "Above subscription (MG/root)" then "MG/root" else r[File_Label]) & "]",

    // 3) Roles, Azure access and groups across ALL of the person's accounts. Items from a secondary account end with {account}.
    Info = Table.AddColumn(X0, "I", each
        let p = [Source_UPN_Final], accts = [Accts],
            L = (u) => if u = p then "" else " {" & u & "}",
            J2 = (lst, f) => Text.Combine(List.Distinct(List.Transform(lst, f)), "; "),
            rr  = Table.ToRecords(Table.SelectRows(Roles, (r) => List.Contains(accts, r[Acct]))),
            act = List.Select(rr, (r) => not Text.Contains(H[Lower](r[Assignment]), "elig")),
            eli = List.Select(rr, (r) => Text.Contains(H[Lower](r[Assignment]), "elig")),
            az  = Table.ToRecords(Table.SelectRows(AzU, (r) => List.Contains(accts, r[UPN]))),
            via = Table.ToRecords(Table.SelectRows(Via, (r) => List.Contains(accts, r[UPN]))),
            gr  = Table.ToRecords(Table.SelectRows(GMh, (r) => List.Contains(accts, r[UPN])))
        in [
            Other_Accounts = Text.Combine(List.Transform(List.RemoveItems(accts, {p}),
                    (a) => a & (if Record.FieldOrDefault(EnabledMap, a, "") = "false" then " (disabled)" else if Record.HasFields(EnabledMap, a) then "" else " (not in user export)")), "; "),
            Account_Count = List.Count(accts),
            Karna_Groups = J2(gr, (r) => r[Group] & L(r[UPN])),
            Karna_Group_Count = List.Count(List.Distinct(List.Transform(gr, (r) => r[Group]))),
            Entra_Active_Roles = J2(act, (r) => r[Role] & L(r[Acct])),
            Entra_Eligible_Roles = J2(eli, (r) => r[Role] & L(r[Acct])),
            Azure_Direct_Assignments = List.Count(List.Distinct(List.Transform(az, (r) => r[UPN] & "|" & Text.From(r[Role]) & "|" & Text.From(r[Scope])))),
            Azure_Direct_Roles = J2(az, (r) => Fmt(r) & L(r[UPN])),
            Azure_Via_Group = J2(via, (r) => Fmt(r) & " via " & r[Principal] & L(r[UPN])),
            Review_Notes = Text.Combine(List.Select({
                    if List.Contains({"Exact", "Confirmed (manual)", "No Karna account (confirmed)"}, [Match_Status]) then "" else "Main account not confirmed (" & [Match_Status] & ")",
                    let sh = List.Select(accts, (a) => List.Contains(Shared, a))
                    in if List.IsEmpty(sh) then "" else "Also linked to another hire: " & Text.Combine(sh, ", ") & " - confirm owner"
                }, (x) => x <> ""), " | ")
        ]),
    X = Table.ExpandRecordColumn(Table.RemoveColumns(Info, {"Accts"}), "I",
        {"Other_Accounts", "Account_Count", "Karna_Groups", "Karna_Group_Count", "Entra_Active_Roles", "Entra_Eligible_Roles",
         "Azure_Direct_Assignments", "Azure_Direct_Roles", "Azure_Via_Group", "Review_Notes"}),

    Flag = Table.AddColumn(X, "Admin_Review_Required", each
        let az = H[Lower]([Azure_Direct_Roles]) & " " & H[Lower]([Azure_Via_Group])
        in if H[Lower]([Entra_Active_Roles]) <> "" or H[Lower]([Entra_Eligible_Roles]) <> "" or H[Lower]([Other_Accounts]) <> "" or H[Lower]([Review_Notes]) <> ""
              or Text.Contains(az, "owner") or Text.Contains(az, "contributor") or Text.Contains(az, "user access administrator") then "Yes" else "No", type text),
    Result = List.Accumulate({"Decision", "Target_Role", "Target_Groups", "Reviewer", "Review_Date"}, Flag, (t, c) => Table.AddColumn(t, c, each "", type text))
in
    Result
