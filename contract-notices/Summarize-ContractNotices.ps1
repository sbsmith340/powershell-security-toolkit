<#
  Summarize-ContractNotices
  Turns the output of Find-ContractNotices into leadership-ready tables:
    - Contract_Notice_Summary_ByContract_<stamp>.csv : one row per contract folder (top-level folder under the search path;
      files sitting directly in the search path are treated as their own contract)
    - Contract_Notice_Summary_ByFile_<stamp>.csv     : one row per file
  Local only, read-only on the inputs, Windows PowerShell 5.1 (ISE), no admin rights.

  Usage (after pasting this whole file into ISE and pressing F5):
     Summarize-ContractNotices                      # uses the newest CSVs in Documents\ContractNotices
#>

function Summarize-ContractNotices {
    [CmdletBinding()]
    param(
        [string]$ClausesCsv,
        [string]$StatusCsv,
        [string]$OutFolder = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'ContractNotices'),
        [int]$MaxRefs = 5
    )
    $ErrorActionPreference = 'Stop'
    if (-not $ClausesCsv) { $ClausesCsv = (Get-ChildItem -LiteralPath $OutFolder -Filter 'Contract_Notice_Clauses_*.csv' | Sort-Object LastWriteTime | Select-Object -Last 1).FullName }
    if (-not $StatusCsv)  { $StatusCsv  = (Get-ChildItem -LiteralPath $OutFolder -Filter 'Contract_Files_Status_*.csv'   | Sort-Object LastWriteTime | Select-Object -Last 1).FullName }
    if (-not $ClausesCsv -or -not $StatusCsv) { throw "Could not find the Find-ContractNotices output CSVs in $OutFolder" }
    Write-Host "Clauses: $ClausesCsv"
    Write-Host "Status:  $StatusCsv"

    $clauses = @(Import-Csv -LiteralPath $ClausesCsv)
    $status  = @(Import-Csv -LiteralPath $StatusCsv)

    # Category -> output column, in the order leadership will read them
    $cats = [ordered]@{
        'Assignment / change of ownership' = 'Assignment_ChangeOfOwnership'
        'Notice provision (how and where)' = 'NoticeAddress_Method'
        'Termination / renewal notice'     = 'Termination_Renewal'
        'Key personnel'                    = 'KeyPersonnel'
        'Incident / security reporting'    = 'IncidentReporting'
        'SAM / size status'                = 'SAM_SizeStatus'
        'Bankruptcy / insolvency'          = 'Bankruptcy'
        'Other notice obligation'          = 'OtherNotices'
    }

    function Join-Distinct([object[]]$Values, [string]$Sep = '; ', [int]$Max = 400) {
        $seen = @{}; $list = @()
        foreach ($v in $Values) {
            foreach ($part in ([string]$v -split [regex]::Escape($Sep))) {
                $t = $part.Trim()
                if ($t -and -not $seen.ContainsKey($t.ToLower())) { $seen[$t.ToLower()] = $true; $list += $t }
            }
        }
        $s = $list -join $Sep
        if ($s.Length -gt $Max) { $s = $s.Substring(0, $Max) + '...' }
        return $s
    }

    function Get-CategorySummary([object[]]$Rows, [string]$Cat, [bool]$WithFile) {
        $r = @($Rows | Where-Object { ($_.Categories -split '; ') -contains $Cat })
        if ($r.Count -eq 0) { return '' }
        $parts = @("Found in $($r.Count) paragraph(s)")
        $tf = Join-Distinct ($r | ForEach-Object { $_.TimeFrames });   if ($tf) { $parts += "Time frames: $tf" }
        $who = Join-Distinct ($r | ForEach-Object { $_.NotifyWho });   if ($who) { $parts += "Notify: $who" }
        $cl = Join-Distinct ($r | ForEach-Object { $_.ClauseNumbers }); if ($cl) { $parts += "Clauses: $cl" }
        $refs = @($r | Select-Object -First $MaxRefs | ForEach-Object { if ($WithFile) { "$($_.File) p$($_.Paragraph)" } else { "p$($_.Paragraph)" } })
        $more = $r.Count - $refs.Count
        $parts += ('See: ' + ($refs -join ', ') + $(if ($more -gt 0) { " (+$more more)" } else { '' }))
        return ($parts -join ' | ')
    }

    # Index clause rows by file key
    $byFile = @{}
    foreach ($c in $clauses) {
        $k = "$($c.Folder)|$($c.File)"
        if (-not $byFile.ContainsKey($k)) { $byFile[$k] = @() }
        $byFile[$k] += $c
    }

    # ---- One row per file ----
    $fileRows = @()
    foreach ($s in $status) {
        $rows = @(); $k = "$($s.Folder)|$($s.File)"; if ($byFile.ContainsKey($k)) { $rows = $byFile[$k] }
        $review = ''
        if ($s.Status -ne 'OK') { $review = "Manual review: $($s.Status)" }
        elseif ($rows.Count -eq 0) { $review = 'No notice language found (likely attachment or form)' }
        $o = [ordered]@{ Contract = $(if ($s.Folder) { ($s.Folder -split '[\\/]')[0] } else { $s.File }); File = $s.File; Folder = $s.Folder
                         Type = $s.Type; ReadStatus = $s.Status; NoticeParagraphs = $rows.Count; Review = $review }
        foreach ($cat in $cats.Keys) { $o[$cats[$cat]] = Get-CategorySummary $rows $cat $false }
        $o['KnownClauseRequirements'] = Join-Distinct ($rows | ForEach-Object { $_.ClauseRequirement }) ' | ' 2000
        $fileRows += [pscustomobject]$o
    }

    # ---- One row per contract (top-level folder) ----
    $contractRows = @()
    foreach ($g in ($fileRows | Group-Object Contract | Sort-Object Name)) {
        $files = @($g.Group)
        $rows = @(); foreach ($f in $files) { $k = "$($f.Folder)|$($f.File)"; if ($byFile.ContainsKey($k)) { $rows += $byFile[$k] } }
        $manual = @($files | Where-Object { $_.ReadStatus -ne 'OK' } | ForEach-Object { "$($_.File) ($($_.ReadStatus))" })
        $o = [ordered]@{
            Contract = $g.Name
            Files = $files.Count
            FilesRead = @($files | Where-Object { $_.ReadStatus -eq 'OK' }).Count
            FilesWithNoticeLanguage = @($files | Where-Object { [int]$_.NoticeParagraphs -gt 0 }).Count
            NoticeParagraphs = $rows.Count
            NeedsManualReview = ($manual -join '; ')
            Review = $(if ($rows.Count -eq 0 -and @($files | Where-Object { $_.ReadStatus -eq 'OK' }).Count -gt 0) { 'No notice language found in any readable file: confirm the main contract document is in this folder' } else { '' })
        }
        foreach ($cat in $cats.Keys) { $o[$cats[$cat]] = Get-CategorySummary $rows $cat $true }
        $o['KnownClauseRequirements'] = Join-Distinct ($rows | ForEach-Object { $_.ClauseRequirement }) ' | ' 2000
        $contractRows += [pscustomobject]$o
    }

    New-Item -ItemType Directory -Path $OutFolder -Force | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd_HHmm'
    $outC = Join-Path $OutFolder "Contract_Notice_Summary_ByContract_$stamp.csv"
    $outF = Join-Path $OutFolder "Contract_Notice_Summary_ByFile_$stamp.csv"
    $contractRows | Export-Csv -LiteralPath $outC -NoTypeInformation -Encoding UTF8
    $fileRows     | Export-Csv -LiteralPath $outF -NoTypeInformation -Encoding UTF8

    Write-Host ""
    $att = @($fileRows | Where-Object { $_.File -like '* :: *' }).Count
    Write-Host "Contracts: $($contractRows.Count)   Files: $($fileRows.Count - $att) (+ $att email attachments)   Notice paragraphs: $($clauses.Count)"
    foreach ($cat in $cats.Keys) {
        $n = @($contractRows | Where-Object { $_.($cats[$cat]) }).Count
        Write-Host ("  {0,-34} {1} contracts" -f $cat, $n)
    }
    Write-Host ("  {0,-34} {1} contracts" -f 'Needs manual review', @($contractRows | Where-Object { $_.NeedsManualReview }).Count)
    Write-Host ("  {0,-34} {1} contracts" -f 'No notice language (files read)', @($contractRows | Where-Object { $_.Review }).Count)
    Write-Host "By contract: $outC"
    Write-Host "By file:     $outF"
}
