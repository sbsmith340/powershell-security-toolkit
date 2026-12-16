<#
  Find-ContractDuplicates
  Finds duplicates, format copies, versions, and modifications among the contract files.
  Uses file hashes, file names, and the notice paragraphs already found by Find-ContractNotices
  (it does not open Word). Read-only, local only, Windows PowerShell 5.1 (ISE), no admin rights.

  Usage (after pasting this whole file into ISE and pressing F5):
     Find-ContractDuplicates -Path 'C:\Migration\Contracts'
#>

function Get-NameInfo([string]$FileName) {
    $base = [IO.Path]::GetFileNameWithoutExtension($FileName).ToLower() -replace '_', ' '   # underscores would defeat word matching
    $markers = @()
    $checks = [ordered]@{
        'executed' = '\b(fully[\s_-]*)?executed\b'
        'signed'   = '\bsigned\b|\bcountersigned\b'
        'final'    = '\bfinal\b'
        'draft'    = '\bdraft\b'
        'redline'  = '\bred[\s_-]?line\b|\btracked\b|\bcompare\b'
        'clean'    = '\bclean\b'
        'copy'     = '\bcopy\b|\(\d+\)\s*$'
    }
    foreach ($k in $checks.Keys) { if ($base -match $checks[$k]) { $markers += $k } }
    $ver = 0
    if ($base -match '(?:\bv|\bver(?:sion)?|\brev(?:ision)?)[\s_.-]*(\d{1,3})\b') { $ver = [int]$Matches[1]; $markers += "v$ver" }
    $mod = ''
    if ($base -match '\b(p0{2,4}\d{1,3})\b') { $mod = $Matches[1].ToUpper() }        # federal modification, e.g. P00001
    elseif ($base -match '\b(a0{2,4}\d{1,3})\b') { $mod = $Matches[1].ToUpper() }    # solicitation amendment, e.g. A00002
    elseif ($base -match '\bmod(?:ification)?[\s_#.-]*(\d{1,4})\b') { $mod = 'Mod ' + $Matches[1] }
    elseif ($base -match '\bamend(?:ment)?[\s_#.-]*(\d{1,4})\b') { $mod = 'Amendment ' + $Matches[1] }
    elseif ($base -match '\b(modification|amendment|change order|sf[\s_-]?30|bilateral mod|unilateral mod)\b') { $mod = $Matches[1] }
    # Name with version words, dates, and copy markers removed, used to match versions of the same document
    $norm = $base
    $norm = $norm -replace '\b(fully[\s_-]*)?executed\b|\bcounter-?signed\b|\bsigned\b|\bfinal\b|\bdraft\b|\bred[\s_-]?line\b|\btracked\b|\bcompare\b|\bclean\b|\bcopy\b', ' '
    $norm = $norm -replace '(?:\bv|\bver(?:sion)?|\brev(?:ision)?)[\s_.-]*\d{1,3}\b', ' '
    $norm = $norm -replace '\(\d+\)', ' '
    $norm = $norm -replace '\b\d{4}[-_.]\d{1,2}[-_.]\d{1,2}\b|\b\d{1,2}[-_.]\d{1,2}[-_.]\d{2,4}\b|\b20\d{6}\b', ' '
    $norm = ($norm -replace '[^a-z0-9]+', ' ').Trim()
    # Which file to treat as current: executed/signed > final > plain > copy > draft/redline
    $rank = 3
    if ($markers -contains 'executed' -or $markers -contains 'signed') { $rank = 5 }
    elseif ($markers -contains 'final') { $rank = 4 }
    elseif ($markers -contains 'draft' -or $markers -contains 'redline') { $rank = 1 }
    elseif ($markers -contains 'copy') { $rank = 2 }
    return [pscustomobject]@{ Norm = $norm; Markers = ($markers -join ', '); Version = $ver; Mod = $mod; Rank = $rank }
}

function Get-FileSha256([string]$FullName) {
    # Normal hash first; paths over ~260 characters fail there, so retry through the long-path (\\?\) form.
    try { return (Get-FileHash -LiteralPath $FullName -Algorithm SHA256 -ErrorAction Stop).Hash } catch { }
    $lp = $(if ($FullName.StartsWith('\\')) { '\\?\UNC\' + $FullName.Substring(2) } else { '\\?\' + $FullName })
    $fs = $null; $sha = $null
    try {
        $fs = [System.IO.File]::OpenRead($lp)
        $sha = [System.Security.Cryptography.SHA256]::Create()
        return ([System.BitConverter]::ToString($sha.ComputeHash($fs)) -replace '-', '')
    } catch { return '' }
    finally { if ($fs) { $fs.Dispose() }; if ($sha) { $sha.Dispose() } }
}

function Find-ContractDuplicates {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$ClausesCsv,
        [string]$OutFolder = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'ContractNotices'),
        [double]$SimilarityThreshold = 0.8,   # share of identical notice paragraphs for "same notice language"
        [int]$MinParagraphs = 3               # files need at least this many notice paragraphs to be compared by content
    )
    $ErrorActionPreference = 'Stop'
    if (-not (Test-Path -LiteralPath $Path)) { throw "Folder not found: $Path" }
    $Path = (Resolve-Path -LiteralPath $Path).ProviderPath
    if ($Path.Length -gt 3) { $Path = $Path.TrimEnd('\', '/') }   # keep a drive root like X:\ intact
    if (-not $ClausesCsv) { $ClausesCsv = (Get-ChildItem -LiteralPath $OutFolder -Filter 'Contract_Notice_Clauses_*.csv' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1).FullName }

    # Every file, as in Find-ContractNotices: only Office temp files and Windows system files are left out
    $files = @(Get-ChildItem -LiteralPath $Path -Recurse -File |
        Where-Object { -not ($_.Name -like '~$*' -or @('thumbs.db', 'desktop.ini', '.ds_store') -contains $_.Name.ToLower()) } | Sort-Object FullName)
    Write-Host "Hashing $($files.Count) files..."

    $items = @()
    $i = 0
    foreach ($f in $files) {
        $i++
        Write-Progress -Activity 'Hashing contract files' -Status $f.Name -PercentComplete ([int](100 * $i / $files.Count))
        $rel = ''; if ($f.DirectoryName.Length -gt $Path.Length) { $rel = $f.DirectoryName.Substring($Path.Length).TrimStart('\', '/') }
        $n = Get-NameInfo $f.Name
        $items += [pscustomobject]@{
            Id = $i - 1; File = $f.Name; Folder = $rel
            Contract = $(if ($rel) { ($rel -split '[\\/]')[0] } else { $f.Name })
            Type = $f.Extension.TrimStart('.').ToUpper(); SizeKB = [math]::Round($f.Length / 1KB)
            Modified = $f.LastWriteTime.ToString('yyyy-MM-dd'); Hash = (Get-FileSha256 $f.FullName); PathLength = $f.FullName.Length
            Norm = $n.Norm; Markers = $n.Markers; Version = $n.Version; Mod = $n.Mod; Rank = $n.Rank; LastWrite = $f.LastWriteTime
        }
    }
    Write-Progress -Activity 'Hashing contract files' -Completed

    # Union-find over related files
    $parent = @{}; foreach ($it in $items) { $parent[$it.Id] = $it.Id }
    function Find-Root($x) { while ($parent[$x] -ne $x) { $parent[$x] = $parent[$parent[$x]]; $x = $parent[$x] }; return $x }
    $link = @{}   # Id -> list of "relation|otherId|score"
    function Add-Link($a, $b, [string]$rel, $score) {
        $ra = Find-Root $a; $rb = Find-Root $b; if ($ra -ne $rb) { $parent[$ra] = $rb }
        foreach ($p in @(@($a, $b), @($b, $a))) {
            if (-not $link.ContainsKey($p[0])) { $link[$p[0]] = @() }
            $link[$p[0]] += [pscustomobject]@{ Rel = $rel; Other = $p[1]; Score = $score }
        }
    }

    # 1) Exact duplicates (same bytes)
    foreach ($g in ($items | Where-Object { $_.Hash } | Group-Object Hash | Where-Object Count -gt 1)) {
        $m = @($g.Group); for ($k = 1; $k -lt $m.Count; $k++) { Add-Link $m[0].Id $m[$k].Id 'Exact duplicate' 1 }
    }
    # 2) Same name, different format and 3) versions: same normalized name within the same contract, not modifications
    foreach ($g in ($items | Where-Object { -not $_.Mod -and $_.Norm } | Group-Object Contract, Norm | Where-Object Count -gt 1)) {
        $m = @($g.Group)
        for ($a = 0; $a -lt $m.Count; $a++) { for ($b = $a + 1; $b -lt $m.Count; $b++) {
            if ($m[$a].Hash -and $m[$a].Hash -eq $m[$b].Hash) { continue }
            $ma = ($m[$a].Markers -replace '(^|, )copy', '').Trim(', '); $mb = ($m[$b].Markers -replace '(^|, )copy', '').Trim(', ')
            $rel = $(if ($m[$a].Type -ne $m[$b].Type -and $ma -eq $mb) { 'Same document, different format' } else { 'Version of same document' })
            Add-Link $m[$a].Id $m[$b].Id $rel ''
        } }
    }
    # 4) Same notice language (content), using paragraphs found by Find-ContractNotices
    $contentCompared = $false
    if ($ClausesCsv -and (Test-Path -LiteralPath $ClausesCsv)) {
        $contentCompared = $true
        $sets = @{}
        foreach ($c in (Import-Csv -LiteralPath $ClausesCsv)) {
            $k = "$($c.Folder)|$($c.File)"
            if (-not $sets.ContainsKey($k)) { $sets[$k] = New-Object 'System.Collections.Generic.HashSet[string]' }
            $t = ($c.Text.ToLower() -replace '[^a-z0-9]+', ' ').Trim()
            if ($t.Length -ge 40) { [void]$sets[$k].Add($t) }
        }
        $cand = @($items | Where-Object { $sets.ContainsKey("$($_.Folder)|$($_.File)") -and $sets["$($_.Folder)|$($_.File)"].Count -ge $MinParagraphs })
        for ($a = 0; $a -lt $cand.Count; $a++) {
            $sa = $sets["$($cand[$a].Folder)|$($cand[$a].File)"]
            for ($b = $a + 1; $b -lt $cand.Count; $b++) {
                if ($cand[$a].Hash -and $cand[$a].Hash -eq $cand[$b].Hash) { continue }
                $sb = $sets["$($cand[$b].Folder)|$($cand[$b].File)"]
                $inter = 0; foreach ($t in $sa) { if ($sb.Contains($t)) { $inter++ } }
                $union = $sa.Count + $sb.Count - $inter
                $score = $(if ($union) { [math]::Round($inter / $union, 2) } else { 0 })
                if ($score -ge $SimilarityThreshold) { Add-Link $cand[$a].Id $cand[$b].Id 'Same notice language' $score }
            }
        }
    } else { Write-Warning "No clauses CSV found, so content comparison was skipped (names and hashes still checked)." }

    # Group ids and the suggested current file per group: executed/signed > final > none > draft/redline, then version, then newest, then PDF
    $groups = @{}
    foreach ($it in $items) { $r = Find-Root $it.Id; if (-not $groups.ContainsKey($r)) { $groups[$r] = @() }; $groups[$r] += $it }
    $gid = 0; $groupOf = @{}; $current = @{}
    foreach ($r in ($groups.Keys | Sort-Object)) {
        $m = @($groups[$r]); if ($m.Count -lt 2) { continue }
        $gid++
        foreach ($x in $m) { $groupOf[$x.Id] = $gid }
        $best = $m | Sort-Object @{Expression = { $_.Rank }; Descending = $true }, @{Expression = { $_.Version }; Descending = $true }, @{Expression = { $_.LastWrite }; Descending = $true }, @{Expression = { $_.Type -eq 'PDF' }; Descending = $true } | Select-Object -First 1
        $current[$gid] = $best.Id
    }

    $out = foreach ($it in $items) {
        $rels = @(); $relTo = @(); $score = ''
        if ($link.ContainsKey($it.Id)) {
            foreach ($l in $link[$it.Id]) {
                if ($rels -notcontains $l.Rel) { $rels += $l.Rel }
                $o = $items[$l.Other]; $relTo += $(if ($o.Folder) { "$($o.Folder)\$($o.File)" } else { $o.File })
                if ($l.Score -ne '' -and $l.Rel -eq 'Same notice language') { $score = $l.Score }
            }
        }
        $g = $(if ($groupOf.ContainsKey($it.Id)) { $groupOf[$it.Id] } else { '' })
        [pscustomobject][ordered]@{
            Contract = $it.Contract; Folder = $it.Folder; File = $it.File; Type = $it.Type; SizeKB = $it.SizeKB; Modified = $it.Modified
            Modification = $it.Mod; NameMarkers = $it.Markers
            Relation = $(if ($rels.Count) { $rels -join '; ' } elseif ($it.Mod) { 'Modification / amendment' } else { 'Unique' })
            RelatedTo = (@($relTo | Select-Object -Unique) -join '; '); NoticeSimilarity = $score
            GroupId = $g; GroupSize = $(if ($g) { @($groups[(Find-Root $it.Id)]).Count } else { '' })
            SuggestedCurrent = $(if (-not $g) { '' } elseif ($current[$g] -eq $it.Id) { 'Yes' } else { 'No' })
            Hash = $(if ($it.Hash) { $it.Hash.Substring(0, 12) } else { '' })
            Note = $(if (-not $it.Hash) { "Could not read file to compare contents (path is $($it.PathLength) characters); name and notice-text checks still applied" } else { '' })
        }
    }

    New-Item -ItemType Directory -Path $OutFolder -Force | Out-Null
    $csv = Join-Path $OutFolder ("Contract_Duplicates_Versions_{0}.csv" -f (Get-Date -Format 'yyyyMMdd_HHmm'))
    $out | Sort-Object Contract, GroupId, File | Export-Csv -LiteralPath $csv -NoTypeInformation -Encoding UTF8

    $o = @($out)
    $grouped = @($o | Where-Object GroupId)
    $exactExtra = 0; foreach ($g in ($items | Where-Object { $_.Hash } | Group-Object Hash | Where-Object Count -gt 1)) { $exactExtra += $g.Count - 1 }
    Write-Host ""
    Write-Host "Files: $($o.Count)"
    Write-Host ("  Exact duplicate copies (extra files)    : {0}" -f $exactExtra)
    Write-Host ("  Same document in another format         : {0}" -f @($o | Where-Object { $_.Relation -match 'different format' }).Count)
    Write-Host ("  Versions of the same document           : {0}" -f @($o | Where-Object { $_.Relation -match 'Version of same' }).Count)
    Write-Host ("  Same notice language (likely versions)  : {0}" -f @($o | Where-Object { $_.Relation -match 'notice language' }).Count)
    Write-Host ("  Modifications / amendments              : {0}" -f @($o | Where-Object { $_.Modification }).Count)
    Write-Host ("  Files in a duplicate/version group      : {0} in {1} groups ({2} suggested current, {3} older or extra copies)" -f $grouped.Count, $gid, @($grouped | Where-Object SuggestedCurrent -eq 'Yes').Count, @($grouped | Where-Object SuggestedCurrent -eq 'No').Count)
    Write-Host ("  Unique files                            : {0}" -f @($o | Where-Object Relation -eq 'Unique').Count)
    Write-Host ("  Could not read to compare contents      : {0}  (see Note column)" -f @($o | Where-Object Note).Count)
    if (-not $contentCompared) { Write-Host "  (content comparison skipped)" }
    Write-Host "Report: $csv"
}
