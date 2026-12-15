<#
  Find-ContractNotices
  Finds every notice-related requirement in a folder of contracts (.docx, .doc, .docm, .rtf, .pdf)
  and writes two CSVs: one row per matching paragraph, and one row per file with its read status.

  - READ-ONLY: each file is opened read-only through Microsoft Word and closed without saving.
  - Runs locally. Nothing is sent anywhere. Works in Windows PowerShell 5.1 (ISE) without admin rights.
  - PDFs are read through Word's PDF conversion, so headings and line breaks may differ from the original.

  Usage (after pasting this whole file into ISE and pressing F5):
     Find-ContractNotices -Path 'C:\Migration\Contracts'
     Find-ContractNotices -Path 'C:\Migration\Contracts' -SuppressPdfPrompt   # if a PDF run stalls
     Find-ContractNotices -Path 'C:\Migration\Contracts' -SuppressPdfPrompt -ShowWord   # if it still stalls: see the prompt
#>

# Known clauses that create notice or reporting duties. Summaries are from the published FAR/DFARS text;
# always confirm against the version incorporated in the contract.
$script:KnownNoticeClauses = [ordered]@{
    '52.215-19'    = 'Ownership change: notify the ACO in writing within 30 days when an ownership change has occurred or is certain to occur that could change capitalized asset values.'
    '52.219-28'    = 'Small business rerepresentation: if represented as small, rerepresent in SAM and notify the CO in writing within 30 days after a novation agreement, or within 30 days after a merger or acquisition that does not require novation.'
    '52.204-13'    = 'SAM maintenance: give the CO at least 1 business day written notice before changing the legal name in SAM and follow FAR 42.12; notify the CO of a UEI change within 30 days.'
    '52.242-13'    = 'Bankruptcy: notify the CO in writing within 5 days of initiating bankruptcy proceedings.'
    '252.204-7012' = 'Cyber incidents: report to DoD through DIBNet within 72 hours of discovery; preserve images and data for at least 90 days.'
    '52.204-25'    = 'Covered telecom equipment: report to the CO (DoD: DIBNet) within 1 business day of identification; follow up within 10 business days.'
    '52.232-23'    = 'Assignment of Claims: assigning contract payments to a financing institution; see the clause for the required notice.'
    '52.217-8'     = 'Option to extend services: Government extension by written notice; periods are set in the contract.'
    '52.217-9'     = 'Option to extend the term: Government preliminary written notice of intent to extend; periods are set in the contract.'
    '42.12'        = 'Novation and change-of-name (FAR 42.12): transferring a Government contract requires Government recognition through a novation agreement.'
    '41 U.S.C. 6305' = 'Anti-assignment statute: a Government contract cannot be transferred to a third party without Government recognition (novation).'
}

# Category each known clause belongs to, so clauses listed only by number land in the right category.
$script:ClauseCategory = @{
    '52.215-19' = 'Assignment / change of ownership'; '42.12' = 'Assignment / change of ownership'; '41 U.S.C. 6305' = 'Assignment / change of ownership'
    '52.232-23' = 'Assignment / change of ownership'; '52.219-28' = 'SAM / size status'; '52.204-13' = 'SAM / size status'
    '52.242-13' = 'Bankruptcy / insolvency'; '252.204-7012' = 'Incident / security reporting'; '52.204-25' = 'Incident / security reporting'
    '52.217-8' = 'Termination / renewal notice'; '52.217-9' = 'Termination / renewal notice'
}

# Paragraph categories. A paragraph can match more than one.
$script:NoticeCategories = [ordered]@{
    'Assignment / change of ownership' = '\bassign(ment|ments|s|able|ability)?\b(?!ed)|\bnovat(e|ion|ed)\b|\bchange (of|in) (control|ownership)\b|\bmerg(er|ers|e|ed|ing)\b|\b(is|be|been|being) acquired\b|\bacquired by\b|\bacquisition of (all|substantially all|a controlling|the (assets|stock|equity|business))\b|\bsuccessors?(-| )in(-| )interest\b|\bsuccessors and assigns\b|\bchange of name\b'
    'Termination / renewal notice'     = '\bterminat(e|es|ed|ion)\b|\bnon-?renew\w*|\brenew(al|als|ed|s)?\b|\boption to extend\b|\bextend the term\b|\bexpir(e|es|ed|ation)\b'
    'Key personnel'                    = '\bkey personnel\b|\bkey staff\b|\bsubstitut(e|ion|ions|ing) (of )?(key )?personnel\b|\bpersonnel substitut\w*'
    'Incident / security reporting'    = '\bcyber ?incident\b|\bsecurity incident\b|\bdata breach\b|\bbreach of (security|pii|data)\b|\bDIBNet\b|\bDD ?(Form ?)?254\b|\bfacility (security )?clearance\b|\bchanged conditions?\b|\bcovered telecommunications\b'
    'Bankruptcy / insolvency'          = '\bbankrupt\w*|\binsolven\w*|\breceivership\b'
    'SAM / size status'                = '\bSystem for Award Management\b|(?-i:\bSAM\b)|\brerepresent\w*|\bsize status\b|\bsmall business (status|representation)\b'
    'Notice provision (how and where)' = '^\W*(\d+(\.\d+)*\.?\s*)?(notices?|notifications?)\W*$|\bnotices?\b[^.]{0,100}\b(in writing|delivered|deemed|addressed|sent to|given to|by (certified|registered) mail|e-?mail)\b|\baddress(es)? for (all )?notices?\b|\bnotices? address(es)?\b'
}

# Words that make a category hit a notice obligation rather than an incidental mention.
$script:NoticeWords = '\bnotice\b|\bnotif(y|ies|ied|ication|ications)\b|\bin writing\b|\bwritten\b|\binform\b|\breport\b|\bdays?\b|\bhours?\b|\bconsent\b|\bapproval\b'
# Generic notice duty with a time frame (catches obligations outside the named categories).
$script:GenericNotice = '\b(notify|notification|written notice|prior notice|advance notice|shall inform|shall report|must report|must notify)\b'
$script:TimeFrame = '\b(\d{1,3}|one|two|three|four|five|six|seven|eight|nine|ten|fourteen|fifteen|twenty|thirty|forty[- ]five|sixty|ninety|one hundred twenty)\s*(\(\d{1,3}\)\s*)?(calendar |business |working )?(days?|hours?|weeks?|months?)\b'
$script:Recipients = '\b(administrative contracting officer|contracting officer''?s representative|contracting officer|ACO|COR|prime contractor|program manager|DIBNet|the government|the client|the customer|buyer|subcontracts? (administrator|manager)|surety)\b'
$script:ClauseRef = '\b(252\.\d{3}-\d{4}|52\.\d{3}-\d{1,3}|42\.12\d{0,2})\b|\b41\s*U\.?\s*S\.?\s*C\.?\s*(\u00A7\s*)?6305\b'
$script:HeadingPattern = '^\s*(?i:article|section|part|clause)\s+[\dIVXLA-Z]|^\s*\d+(\.\d+)*[\.\)]?\s+[A-Z]|^\s*[A-Z]\.\s+[A-Z]|^[A-Z0-9][A-Z0-9 ,&/\-\(\)\.'']{3,}$|^\s*(252|52)\.\d{3}-\d|^[A-Z][A-Za-z/&\-]+( (of|and|or|for|to|the|[A-Z][A-Za-z/&\-]+)){0,5}[\.:]?$'

function Get-DistinctMatches([string]$Text, [string]$Pattern) {
    $seen = New-Object System.Collections.Generic.List[string]
    foreach ($m in [regex]::Matches($Text, $Pattern, 'IgnoreCase')) {
        $v = ($m.Value -replace '\s+', ' ').Trim()
        if (-not ($seen | Where-Object { $_ -ieq $v })) { $seen.Add($v) }
    }
    return ($seen -join '; ')
}

function Get-NoticeHits {
    # Pure text analysis: returns one object per paragraph that carries a notice requirement.
    param([string]$Text, [string]$FileName = '', [string]$Folder = '', [int]$MaxTextLength = 1500)
    $norm = $Text -replace [char]7, "`r" -replace [char]12, "`r" -replace [char]11, ' ' -replace "`n", "`r"
    $paras = @($norm -split "`r" | ForEach-Object { ($_ -replace '\s+', ' ').Trim() } | Where-Object { $_ -ne '' })
    $heading = ''
    $hits = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $paras.Count; $i++) {
        $p = $paras[$i]
        $isHeading = ($p.Length -le 120) -and ($p -cmatch $script:HeadingPattern)
        if ($isHeading) { $heading = $p }

        $cats = New-Object System.Collections.Generic.List[string]
        $hasNoticeWord = $p -match $script:NoticeWords
        foreach ($name in $script:NoticeCategories.Keys) {
            if ($p -match $script:NoticeCategories[$name]) {
                # Category words alone are not enough unless the paragraph is a short heading or clause line.
                if ($hasNoticeWord -or ($isHeading -and $name -eq 'Notice provision (how and where)')) { $cats.Add($name) }
            }
        }
        $clauses = Get-DistinctMatches $p $script:ClauseRef
        $known = New-Object System.Collections.Generic.List[string]
        foreach ($k in $script:KnownNoticeClauses.Keys) {
            $kp = '(?<![\d.])' + [regex]::Escape($k).Replace('\ ', '\s*') + '(?![\d])'
            if ($k -eq '42.12') { $kp = '\b42\.12(0\d)?\b|\bsubpart 42\.12\b' }
            if ($k -eq '41 U.S.C. 6305') { $kp = '\b41\s*U\.?\s*S\.?\s*C\.?\s*(\u00A7\s*)?6305\b' }
            if ($p -match $kp) {
                $known.Add("$k`: " + $script:KnownNoticeClauses[$k])
                $kc = $script:ClauseCategory[$k]
                if ($kc -and -not $cats.Contains($kc)) { $cats.Add($kc) }
            }
        }
        $times = Get-DistinctMatches $p $script:TimeFrame
        if ($cats.Count -eq 0 -and ($p -match $script:GenericNotice) -and $times) { $cats.Add('Other notice obligation') }
        if ($cats.Count -eq 0) { continue }

        $next = ''
        if ($i + 1 -lt $paras.Count) { $next = $paras[$i + 1]; if ($next.Length -gt 500) { $next = $next.Substring(0, 500) + '...' } }
        $body = $p; if ($body.Length -gt $MaxTextLength) { $body = $body.Substring(0, $MaxTextLength) + '...' }
        $hits.Add([pscustomobject][ordered]@{
            File                = $FileName
            Folder              = $Folder
            Paragraph           = $i + 1
            NearestHeadingAbove = $(if ($isHeading) { '' } else { $heading })
            Categories          = ($cats -join '; ')
            ClauseNumbers       = $clauses
            ClauseRequirement   = ($known -join ' | ')
            TimeFrames          = $times
            NotifyWho           = (Get-DistinctMatches $p $script:Recipients)
            Text                = $body
            NextParagraph       = $next
        })
    }
    return ,([object[]]$hits.ToArray())   # plain array: @() on a List[object] throws 'Argument types do not match'
}

function Find-ContractNotices {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$OutFolder = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'ContractNotices'),
        [int]$MaxTextLength = 1500,
        # Turns off Word's "Word will now convert your PDF" message for this run only (your user settings, no admin), then restores it.
        [switch]$SuppressPdfPrompt,
        # Shows Word while it works, so any prompt (sign-in, PDF conversion) can be seen and answered. Don't type in that Word window.
        [switch]$ShowWord
    )
    $ErrorActionPreference = 'Stop'   # any unexpected failure stops the run instead of producing a misleading summary
    if (-not (Test-Path -LiteralPath $Path)) { throw "Folder not found: $Path" }
    $Path = (Resolve-Path -LiteralPath $Path).ProviderPath.TrimEnd('\', '/')
    New-Item -ItemType Directory -Path $OutFolder -Force | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd_HHmm'
    $hitsCsv = Join-Path $OutFolder "Contract_Notice_Clauses_$stamp.csv"
    $statusCsv = Join-Path $OutFolder "Contract_Files_Status_$stamp.csv"

    $files = @(Get-ChildItem -LiteralPath $Path -Recurse -File |
        Where-Object { $_.Extension -in '.docx', '.doc', '.docm', '.rtf', '.pdf' -and $_.Name -notlike '~$*' } |
        Sort-Object FullName)
    if ($files.Count -eq 0) { throw "No .docx, .doc, .docm, .rtf or .pdf files found under $Path" }
    Write-Host "Found $($files.Count) contract files. Starting Word (hidden)..."

    $allHits = New-Object System.Collections.Generic.List[object]
    $status = New-Object System.Collections.Generic.List[object]
    $word = $null
    $pdfKey = 'HKCU:\Software\Microsoft\Office\16.0\Word\Options'; $pdfOld = $null; $pdfSet = $false
    try {
        if ($SuppressPdfPrompt) {
            if (-not (Test-Path $pdfKey)) { New-Item -Path $pdfKey -Force | Out-Null }
            $pdfOld = (Get-ItemProperty -Path $pdfKey -Name 'DisableConvertPdfWarning' -ErrorAction SilentlyContinue).DisableConvertPdfWarning
            Set-ItemProperty -Path $pdfKey -Name 'DisableConvertPdfWarning' -Value 1 -Type DWord
            $pdfSet = $true
        }
        $word = New-Object -ComObject Word.Application
        $word.Visible = [bool]$ShowWord
        $word.DisplayAlerts = 0          # no pop-ups, including the PDF conversion message
        $n = 0
        foreach ($f in $files) {
            $n++
            Write-Progress -Activity 'Reading contracts' -Status "$n of $($files.Count): $($f.Name)" -PercentComplete ([int](100 * $n / $files.Count))
            $rel = ''
            if ($f.DirectoryName.Length -gt $Path.Length) { $rel = $f.DirectoryName.Substring($Path.Length).TrimStart('\', '/') }
            $text = $null; $state = 'OK'; $errText = ''
            $doc = $null; $hits = @()
          try {   # one file's failure is recorded and the run continues
            try {
                # FileName, ConfirmConversions, ReadOnly, AddToRecentFiles, PasswordDocument, PasswordTemplate.
                # A dummy password makes protected files fail fast instead of prompting.
                $doc = $word.Documents.Open($f.FullName, $false, $true, $false, 'x-no-password-x', 'x-no-password-x')
                $text = $doc.Content.Text
            } catch {
                $errText = $_.Exception.Message
                try {   # Files downloaded from the web may only open in Protected View
                    $pv = $word.ProtectedViewWindows.Open($f.FullName, $false, 'x-no-password-x', $false)
                    $text = $pv.Document.Content.Text
                    $pv.Close()
                    $errText = ''
                } catch { }
            } finally {
                if ($doc) { try { $doc.Close(0) } catch { } }
            }
            if ($null -eq $text) {
                $state = $(if ($errText -match 'password') { 'Password protected' } else { 'Could not open' })
            } elseif ($text.Trim().Length -lt 50) {
                $state = 'No readable text (scanned image?)'
            } else {
                $hits = Get-NoticeHits -Text $text -FileName $f.Name -Folder $rel -MaxTextLength $MaxTextLength
                foreach ($h in $hits) { $allHits.Add($h) }
            }
          } catch {
            $state = 'Error'; $errText = $_.Exception.Message; $hits = @()
          }
            $status.Add([pscustomobject][ordered]@{
                File = $f.Name; Folder = $rel; Type = $f.Extension.TrimStart('.').ToUpper(); Status = $state
                Characters = $(if ($text) { $text.Length } else { 0 }); NoticeParagraphs = @($hits).Count; Error = $errText
            })
            Write-Host ("{0,4}/{1}  {2,-60} {3,-28} {4} hits" -f $n, $files.Count, $f.Name, $state, @($hits).Count)
        }
    } finally {
        Write-Progress -Activity 'Reading contracts' -Completed
        if ($word) { try { $word.Quit(0) } catch { }; try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($word) } catch { } }
        [GC]::Collect(); [GC]::WaitForPendingFinalizers()
        if ($pdfSet) {   # put the setting back the way it was
            if ($null -eq $pdfOld) { Remove-ItemProperty -Path $pdfKey -Name 'DisableConvertPdfWarning' -ErrorAction SilentlyContinue }
            else { Set-ItemProperty -Path $pdfKey -Name 'DisableConvertPdfWarning' -Value $pdfOld -Type DWord }
        }
    }

    $allHits | Export-Csv -LiteralPath $hitsCsv -NoTypeInformation -Encoding UTF8
    $status  | Export-Csv -LiteralPath $statusCsv -NoTypeInformation -Encoding UTF8
    $problem = @($status | Where-Object { $_.Status -ne 'OK' }).Count
    Write-Host ""
    Write-Host "Files read: $($files.Count)   Problems: $problem   Notice paragraphs found: $($allHits.Count)"
    Write-Host "Clauses:  $hitsCsv"
    Write-Host "Status:   $statusCsv"
}
