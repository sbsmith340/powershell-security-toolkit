<#
  Find-ContractSecurityRequirements
  Finds security and compliance requirements in the contracts that are transitioning, and only those.

  - Needs Find-ContractNotices.ps1 loaded first (it supplies the readers for Word, PDF, email, Excel and text).
  - READ-ONLY and local: every file is opened read-only and closed without saving. Nothing is sent anywhere.
  - Windows PowerShell 5.1 (ISE), no admin rights.
  - PII/PHI: by default only agreement documents (PDF, Word, RTF) are opened. Emails, spreadsheets and text files are
    listed as "Not opened" (use -IncludeEmail / -IncludeDataFiles to read them). Outputs hold contract wording and stay
    in the Karna OneDrive folder; share counts only. Console output shows file names only, no file contents.

  Usage (after pasting Find-ContractNotices.ps1 and then this file into ISE, F5 each):
     Find-ContractSecurityRequirements -Path 'X:\' -Folders 'SMFM Sepsis', 'MMWR' -SuppressPdfPrompt
     Find-ContractSecurityRequirements -Path 'X:\' -Folders (Get-Content 'C:\Migration\in-scope-folders.txt') -SuppressPdfPrompt
  -Folders are top-level folder names under -Path. Each one becomes a "Contract" in the outputs.
#>

# Requirement categories. A paragraph can match more than one.
$script:SecurityCategories = [ordered]@{
    'HIPAA / health information'        = '\bHIPAA\b|\bHITECH\b|\bprotected health information\b|(?-i:\bPHI\b)|(?-i:\bePHI\b)|\bbusiness associate\b|(?-i:\bBAA\b)|\b45\s*C\.?F\.?R\.?\s*(Parts?\s*)?16[04]\b'
    'Privacy / PII'                     = '\bpersonally identifiable information\b|(?-i:\bPII\b)|\bPrivacy Act\b|\bprivacy (impact|threshold) assessment\b|\bsystem of records\b|\bsensitive (personal )?information\b|\bde-?identif\w*|\bpersonal (data|information)\b'
    'Cybersecurity / IT security'       = '\bFISMA\b|\bNIST\b|\bSP\s*800-\d+|\bFedRAMP\b|\bcontrolled unclassified\b|(?-i:\bCUI\b)|\bauthori[sz]ation to operate\b|(?-i:\bATO\b)|\bsecurity (plan|controls?|assessment|requirements?|safeguards?|categori[sz]ation)\b|\bsystem security plan\b|\bencrypt\w*|\bFIPS\s*140|\bmulti-?factor\b|\bvulnerabilit\w*|\bcyber\s?security\b|\binformation security\b|\bsafeguard\w*\b[^.]{0,60}\b(information|data|systems?)\b|\bcovered (contractor )?information systems?\b'
    'Incident / breach reporting'       = '\bsecurity incident\b|\bcyber ?incident\b|\bdata breach\b|\bbreach\b[^.]{0,80}\b(report|notif\w*)\b|\b(report|notif\w*)\b[^.]{0,80}\bbreach\w*|\bincident (response|report\w*)\b|\bunauthori[sz]ed (access|disclosure|use)\b'
    'Data handling / ownership / return' = '\b(return|destroy|destruction|dispos(e|al|ition)|sanitiz\w*|purge)\b[^.]{0,80}\b(data|information|records|materials)\b|\b(data|information)\b[^.]{0,60}\b(owned by|property of|ownership)\b|\bdata (use|sharing) agreement\b|(?-i:\bDUA\b)|\brights in data\b|\bdata rights\b|\bdata (storage|location|residency)\b|\b(stored|hosted|maintained) (only )?(in|within) the (United States|U\.S\.)'
    'Confidentiality / nondisclosure'   = '\bconfidential(ity)?\b|\bnon-?disclosure\b|(?-i:\bNDA\b)|\bproprietary information\b'
    'Records retention'                 = '\bretain\w*\b[^.]{0,80}\brecords?\b|\brecords?\b[^.]{0,80}\bretain\w*|\bretention\b|\b2\s*C\.?F\.?R\.?\s*(§\s*)?200\.33[3-7]\b'
    'Audit / inspection rights'         = '\baudit\w*|\binspect(ion|ions)?\b|\bexamin\w+\b[^.]{0,40}\brecords\b|\baccess to (records|books)\b|\bsingle audit\b|\bOffice of Inspector General\b|(?-i:\bOIG\b)'
    'Personnel security / training'     = '\bbackground (check|investigation|screening)s?\b|\bsuitability\b|\bHSPD-?12\b|(?-i:\bPIV\b)|\bsecurity clearance\b|\bE-?Verify\b|\b(security|privacy|awareness) training\b|\btraining\b[^.]{0,60}\b(security|privacy|HIPAA)\b|\brules of behavior\b'
    'Accessibility (Section 508)'       = '\bSection 508\b|\b29\s*U\.?S\.?C\.?\s*(§\s*)?794d\b|\baccessib(le|ility)\b[^.]{0,60}\b(standard|requirement|disabilit|electronic|ICT|WCAG)\w*|\bWCAG\b'
    'Insurance / indemnification'       = '\binsurance\b|\bindemnif\w*|\bhold harmless\b|\blimitation of liability\b|\bcyber liability\b'
    'Federal award / flow-down terms'   = '\b2\s*C\.?F\.?R\.?\s*(Part\s*)?200\b|\bUniform Guidance\b|\b45\s*C\.?F\.?R\.?\s*(Part\s*)?75\b|\bflow(ed)?[- ]down\b|\bsubrecipient\b|\bdebar\w*|\bsuspen(ded|sion)\b[^.]{0,40}\b(debar|exclu|federal)\w*|\blobbying\b|\btrafficking in persons\b|\bwhistleblower\b|\bconflicts? of interest\b|\bhuman subjects\b|\bInstitutional Review Board\b|(?-i:\bIRB\b)|\bPaperwork Reduction Act\b|\bOMB (clearance|approval|control)\b|\bcovered telecommunications\b|\bKaspersky\b|\bByteDance\b|\bTikTok\b|\bgeneral terms and conditions\b'
}

# Wording that makes a category hit a requirement rather than a passing mention.
$script:ObligationWords = '\b(shall|must|will|agrees?|required|requires?|requirements?|responsible|compl(y|ies|iance|iant)|ensure|maintain|adhere|in accordance with|subject to|obligat\w*|prohibit\w*|may not|not be permitted)\b'

# Clause and regulation references, recorded on every matching paragraph.
$script:SecurityRefPattern = '\b(252\.\d{3}-\d{4}|352\.\d{3}-\d{1,3}|52\.\d{3}-\d{1,3})\b|\b\d{1,2}\s*C\.?F\.?R\.?\s*(Parts?\s*|§\s*)?\d+(\.\d+)?\b|\b\d{1,2}\s*U\.?S\.?C\.?\s*(§\s*)?\d+\w*\b|\bNIST\s*SP\s*800-\d+\w*|\bSP\s*800-\d+\w*|\bHSPD-?12\b|\bOMB\s*(Circular\s*)?A-\d+\b'

# FAR/DFARS clauses commonly seen for security and compliance, recognized when listed only by number.
# Short titles; confirm the version incorporated in the contract.
$script:KnownSecurityClauses = [ordered]@{
    '52.204-9'     = @('Personnel security / training',  'Personal Identity Verification of Contractor Personnel (HSPD-12/PIV).')
    '52.204-21'    = @('Cybersecurity / IT security',    'Basic Safeguarding of Covered Contractor Information Systems (15 basic controls).')
    '52.204-23'    = @('Federal award / flow-down terms','Prohibition on Kaspersky Lab covered articles; report within 1 business day.')
    '52.204-25'    = @('Federal award / flow-down terms','Prohibition on covered telecommunications equipment (Huawei, ZTE, etc.); report within 1 business day.')
    '52.204-27'    = @('Federal award / flow-down terms','Prohibition on ByteDance covered applications (TikTok) on IT used for the contract.')
    '52.224-1'     = @('Privacy / PII',                  'Privacy Act Notification.')
    '52.224-2'     = @('Privacy / PII',                  'Privacy Act: design, operation or maintenance of a system of records.')
    '52.224-3'     = @('Personnel security / training',  'Privacy Training: initial and annual privacy training for staff handling PII.')
    '52.239-1'     = @('Cybersecurity / IT security',    'Privacy or Security Safeguards.')
    '52.215-2'     = @('Audit / inspection rights',      'Audit and Records: Government access to records; retention per FAR 4.703.')
    '52.222-54'    = @('Personnel security / training',  'Employment Eligibility Verification (E-Verify).')
    '52.203-12'    = @('Federal award / flow-down terms','Limitation on Payments to Influence Certain Federal Transactions (lobbying).')
    '52.203-17'    = @('Federal award / flow-down terms','Contractor employee whistleblower rights.')
    '52.209-6'     = @('Federal award / flow-down terms','Protecting the Government''s interest when subcontracting with debarred or suspended contractors.')
    '52.222-50'    = @('Federal award / flow-down terms','Combating Trafficking in Persons.')
    '252.204-7012' = @('Incident / breach reporting',    'Safeguarding Covered Defense Information and Cyber Incident Reporting (NIST SP 800-171; report within 72 hours).')
}

function Test-SecurityCommandsLoaded {
    $need = 'Get-ContractParts', 'New-ReaderContext', 'Close-ReaderContext', 'Get-ReadState', 'Split-ContractParagraphs', 'Get-DistinctMatches', 'Test-ContractFileListed', 'Set-PdfPromptOff', 'Restore-PdfPrompt'
    $missing = @($need | Where-Object { -not (Get-Command $_ -ErrorAction SilentlyContinue) })
    if ($missing.Count) { throw "Load Find-ContractNotices.ps1 first (paste it into ISE and press F5). Missing: $($missing -join ', ')" }
}

function Get-SecurityHits {
    # Pure text analysis: one object per paragraph that carries a security or compliance requirement.
    param([string]$Text, [string]$FileName = '', [string]$Folder = '', [int]$MaxTextLength = 1500)
    $paras = Split-ContractParagraphs $Text
    $heading = ''
    $headingPattern = '^\s*(?i:article|section|part|clause)\s+[\dIVXLA-Z]|^\s*\d+(\.\d+)*[\.\)]?\s+[A-Z]|^\s*[A-Z]\.\s+[A-Z]|^[A-Z0-9][A-Z0-9 ,&/\-\(\)\.'']{3,}$'
    $timeFrame = '\b(\d{1,3}|one|two|three|five|seven|ten|fifteen|thirty|sixty|ninety)\s*(\(\d{1,3}\)\s*)?(calendar |business |working )?(days?|hours?|weeks?|months?|years?)\b'
    $hits = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $paras.Count; $i++) {
        $p = $paras[$i]
        $isHeading = ($p.Length -le 120) -and ($p -cmatch $headingPattern)
        if ($isHeading) { $heading = $p; continue }   # a heading alone is not a requirement; it labels the next ones
        $cats = New-Object System.Collections.Generic.List[string]
        $isObligation = $p -match $script:ObligationWords
        foreach ($name in $script:SecurityCategories.Keys) {
            if ($isObligation -and $p -match $script:SecurityCategories[$name]) { $cats.Add($name) }
        }
        $known = New-Object System.Collections.Generic.List[string]
        foreach ($k in $script:KnownSecurityClauses.Keys) {
            if ($p -match ('(?<![\d.])' + [regex]::Escape($k) + '(?!\d)')) {
                $known.Add("$k`: " + $script:KnownSecurityClauses[$k][1])
                $kc = $script:KnownSecurityClauses[$k][0]
                if (-not $cats.Contains($kc)) { $cats.Add($kc) }
            }
        }
        if ($cats.Count -eq 0) { continue }
        $body = $p; if ($body.Length -gt $MaxTextLength) { $body = $body.Substring(0, $MaxTextLength) + '...' }
        $hits.Add([pscustomobject][ordered]@{
            Contract            = $(if ($Folder) { ($Folder -split '[\\/]')[0] } else { $FileName })
            File                = $FileName
            Folder              = $Folder
            Paragraph           = $i + 1
            NearestHeadingAbove = $heading
            Categories          = ($cats -join '; ')
            References          = (Get-DistinctMatches $p $script:SecurityRefPattern)
            KnownClauses        = ($known -join ' | ')
            TimeFrames          = (Get-DistinctMatches $p $timeFrame)
            Text                = $body
            ReviewerNotes       = ''
        })
    }
    return ,([object[]]$hits.ToArray())
}

function Find-ContractSecurityRequirements {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        # Top-level folder names under -Path for the in-scope contracts. Nothing else is read.
        [Parameter(Mandatory = $true)][string[]]$Folders,
        [string]$OutFolder = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'ContractNotices'),
        [int]$MaxTextLength = 1500,
        [switch]$SuppressPdfPrompt,
        [switch]$ShowWord,
        # By default only agreement documents (PDF, Word, RTF) are opened. Emails, spreadsheets and text files can hold
        # PII/PHI, so they are listed but not opened unless these switches are given.
        [switch]$IncludeEmail,
        [switch]$IncludeDataFiles
    )
    $ErrorActionPreference = 'Stop'
    Test-SecurityCommandsLoaded
    $docExt   = '.pdf', '.docx', '.doc', '.docm', '.rtf'
    $emailExt = '.msg', '.eml'
    if (-not (Test-Path -LiteralPath $Path)) { throw "Folder not found: $Path" }
    $Path = (Resolve-Path -LiteralPath $Path).ProviderPath
    if ($Path.Length -gt 3) { $Path = $Path.TrimEnd('\', '/') }
    $Folders = @($Folders | ForEach-Object { $_.Trim().Trim('\', '/') } | Where-Object { $_ } | Select-Object -Unique)
    $missing = @($Folders | Where-Object { -not (Test-Path -LiteralPath (Join-Path $Path $_) -PathType Container) })
    if ($missing.Count) { throw "These folders were not found under ${Path}: $($missing -join '; '). Check the names with: Get-ChildItem '$Path' -Directory | Select-Object Name" }
    New-Item -ItemType Directory -Path $OutFolder -Force | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd_HHmm'
    $hitsCsv    = Join-Path $OutFolder "Contract_Security_Requirements_$stamp.csv"
    $statusCsv  = Join-Path $OutFolder "Contract_Security_Files_Status_$stamp.csv"
    $summaryCsv = Join-Path $OutFolder "Contract_Security_Summary_ByContract_$stamp.csv"

    $files = New-Object System.Collections.Generic.List[object]
    foreach ($fd in $Folders) {
        foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $Path $fd) -Recurse -File | Where-Object { Test-ContractFileListed $_ } | Sort-Object FullName)) { $files.Add($f) }
    }
    if ($files.Count -eq 0) { throw "No files found in the listed folders." }
    Write-Host "In scope: $($Folders.Count) folders, $($files.Count) files."

    $allHits = New-Object System.Collections.Generic.List[object]
    $status = New-Object System.Collections.Generic.List[object]
    $ctx = $null; $pdfState = $null
    try {
        if ($SuppressPdfPrompt) { $pdfState = Set-PdfPromptOff }
        $ctx = New-ReaderContext ([bool]$ShowWord)
        $n = 0
        foreach ($f in $files) {
            $n++
            Write-Progress -Activity 'Reading in-scope contracts' -Status "$n of $($files.Count): $($f.Name)" -PercentComplete ([int](100 * $n / $files.Count))
            $rel = ''
            if ($f.DirectoryName.Length -gt $Path.Length) { $rel = $f.DirectoryName.Substring($Path.Length).TrimStart('\', '/') }
            $parts = @()
            $ext = $f.Extension.ToLower()
            $allowed = ($docExt -contains $ext) -or ($IncludeEmail -and $emailExt -contains $ext) -or ($IncludeDataFiles -and -not ($docExt -contains $ext) -and -not ($emailExt -contains $ext))
            if (-not $allowed) {
                $why = $(if ($emailExt -contains $ext) { 'email' } else { 'data or other file' })
                $status.Add([pscustomobject][ordered]@{
                    Contract = ($rel -split '[\\/]')[0]; File = $f.Name; Folder = $rel; Status = "Not opened: $why (may hold PII/PHI)"
                    RequirementParagraphs = 0; Error = ''
                })
                continue
            }
            try { $parts = Get-ContractParts $ctx $f.FullName }
            catch { $parts = @([pscustomobject]@{ Part = ''; Text = $null; Error = $_.Exception.Message }) }
            foreach ($pt in $parts) {
                $name = $(if ($pt.Part) { "$($f.Name) :: $($pt.Part)" } else { $f.Name })
                $errText = [string]$pt.Error; $hits = @(); $state = 'Error'
                try {
                    $state = Get-ReadState $pt
                    if ($state -eq 'OK') {
                        $hits = Get-SecurityHits -Text $pt.Text -FileName $name -Folder $rel -MaxTextLength $MaxTextLength
                        foreach ($h in $hits) { $allHits.Add($h) }
                    }
                } catch { $state = 'Error'; $errText = $_.Exception.Message; $hits = @() }
                $status.Add([pscustomobject][ordered]@{
                    Contract = ($rel -split '[\\/]')[0]; File = $name; Folder = $rel; Status = $state
                    RequirementParagraphs = @($hits).Count; Error = $errText
                })
                Write-Host ("{0,4}/{1}  {2,-60} {3,-28} {4} hits" -f $n, $files.Count, $name, $state, @($hits).Count)
            }
        }
    } finally {
        Write-Progress -Activity 'Reading in-scope contracts' -Completed
        Close-ReaderContext $ctx
        Restore-PdfPrompt $pdfState
    }

    # One row per contract: paragraph count per category, or NOT FOUND so gaps stand out
    $summary = foreach ($fd in $Folders) {
        $st = @($status | Where-Object Contract -eq $fd)
        $h  = @($allHits | Where-Object Contract -eq $fd)
        $row = [ordered]@{
            Contract = $fd; Files = $st.Count
            Unreadable = @($st | Where-Object { $_.Status -ne 'OK' -and $_.Status -notlike 'Not opened*' }).Count
            NotOpened = @($st | Where-Object { $_.Status -like 'Not opened*' }).Count
            RequirementParagraphs = $h.Count
        }
        foreach ($c in $script:SecurityCategories.Keys) {
            $cnt = @($h | Where-Object { ($_.Categories -split '; ') -contains $c }).Count
            $row[$c] = $(if ($cnt) { $cnt } else { 'NOT FOUND' })
        }
        $row['References'] = (@($h | ForEach-Object { $_.References -split '; ' } | Where-Object { $_ } | Sort-Object -Unique) -join '; ')
        [pscustomobject]$row
    }

    $allHits | Export-Csv -LiteralPath $hitsCsv -NoTypeInformation -Encoding UTF8
    $status  | Export-Csv -LiteralPath $statusCsv -NoTypeInformation -Encoding UTF8
    $summary | Export-Csv -LiteralPath $summaryCsv -NoTypeInformation -Encoding UTF8

    Write-Host ""
    Write-Host "Files: $($files.Count)   Status rows: $($status.Count)   Requirement paragraphs: $($allHits.Count)"
    $status | Group-Object Status | Sort-Object Count -Descending | ForEach-Object { Write-Host ("  {0,-45} {1}" -f $_.Name, $_.Count) }
    Write-Host ""
    Write-Host "Paragraphs per category, by contract (0 = not found):"
    foreach ($s in $summary) {
        $parts = foreach ($c in $script:SecurityCategories.Keys) { $v = $s.$c; "{0}={1}" -f ($c -split ' ')[0], $(if ($v -eq 'NOT FOUND') { 0 } else { $v }) }
        Write-Host ("  {0}  [files {1}, unreadable {2}, not opened {3}]" -f $s.Contract, $s.Files, $s.Unreadable, $s.NotOpened)
        Write-Host ("    " + ($parts -join '  '))
    }
    Write-Host "Requirements: $hitsCsv"
    Write-Host "Status:       $statusCsv"
    Write-Host "Summary:      $summaryCsv"
}

function Test-ContractSecurityCoverage {
    <#
      Safety net for Find-ContractSecurityRequirements. Read-only, local only.
      1) Re-reads every file that had 0 hits (or every file with -AllFiles) and lists each paragraph with ANY security,
         compliance or notification wording that the search did not already capture. Broad on purpose.
      2) Flags files where very little text was read (possible scan, image pages or a bad PDF conversion).
      3) Pulls the notice-search findings (assignment, ownership change, notice, key personnel...) for the same folders
         from the latest Find-ContractNotices run, and lists in-scope files that run did not cover.
      Usage: Test-ContractSecurityCoverage -Path 'X:\' -SuppressPdfPrompt
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$OutFolder = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'ContractNotices'),
        [int]$LowTextCharacters = 1500,
        [switch]$AllFiles,
        [switch]$SuppressPdfPrompt,
        [switch]$ShowWord
    )
    $ErrorActionPreference = 'Stop'
    Test-SecurityCommandsLoaded
    if (-not (Test-Path -LiteralPath $Path)) { throw "Folder not found: $Path" }
    $Path = (Resolve-Path -LiteralPath $Path).ProviderPath
    if ($Path.Length -gt 3) { $Path = $Path.TrimEnd('\', '/') }
    $latest = { param($p) (Get-ChildItem -LiteralPath $OutFolder -Filter $p -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1).FullName }
    $statusCsv = & $latest 'Contract_Security_Files_Status_*.csv'
    $reqCsv    = & $latest 'Contract_Security_Requirements_*.csv'
    if (-not $statusCsv -or -not $reqCsv) { throw "Run Find-ContractSecurityRequirements first: its CSVs were not found in $OutFolder" }
    $status = @(Import-Csv -LiteralPath $statusCsv)
    $flagged = @{}
    foreach ($q in @(Import-Csv -LiteralPath $reqCsv)) { $flagged["$($q.Folder)|$($q.File)|$($q.Paragraph)"] = $true }
    $contracts = @($status | Select-Object -ExpandProperty Contract -Unique)

    # Broad net: any category wording (no obligation word needed) or any of these words
    $broad = '\b(secur\w*|privacy|private|confidential\w*|HIPAA|PHI|PII|personal (data|information)|health information|breach\w*|incident\w*|unauthori[sz]ed|safeguard\w*|protect\w*|encrypt\w*|data|records?|retain\w*|retention|audit\w*|inspect\w*|insur\w*|indemn\w*|liabilit\w*|compl(y|ies|iance)|regulat\w*|notice|notif\w*|report\w*|within \d+|in writing|written|consent|approv\w*|assign\w*|transfer\w*|terminat\w*|subcontract\w*|flow[- ]?down|access|disclos\w*|destroy\w*|return)\b'
    $catAll = (@($script:SecurityCategories.Values) | ForEach-Object { "(?:$_)" }) -join '|'

    $targets = @($status | Where-Object { $_.Status -eq 'OK' -and ($AllFiles -or [int]$_.RequirementParagraphs -eq 0) })
    Write-Host "Safety-net check of $($targets.Count) files (search: $reqCsv)"
    $cand = New-Object System.Collections.Generic.List[object]
    $fileRes = New-Object System.Collections.Generic.List[object]
    $groups = $targets | Group-Object { "$($_.Folder)|$((($_.File -split ' :: ', 2)[0]))" }
    $ctx = $null; $pdfState = $null
    try {
        if ($SuppressPdfPrompt) { $pdfState = Set-PdfPromptOff }
        $ctx = New-ReaderContext ([bool]$ShowWord)
        $n = 0
        foreach ($g in $groups) {
            $first = $g.Group[0]
            $phys = ($first.File -split ' :: ', 2)[0]
            $full = $(if ($first.Folder) { Join-Path (Join-Path $Path $first.Folder) $phys } else { Join-Path $Path $phys })
            $parts = $null; $openErr = ''
            try {
                if (-not (Test-Path -LiteralPath $full)) { $openErr = 'File not found (moved since the search?)' }
                else { $parts = Get-ContractParts $ctx $full }
            } catch { $openErr = "Error: $($_.Exception.Message)" }
            foreach ($t in $g.Group) {
                $n++
                Write-Progress -Activity 'Security safety-net check' -Status "$n of $($targets.Count)" -PercentComplete ([int](100 * $n / [math]::Max(1, $targets.Count)))
                $partName = $(if ($t.File -like '* :: *') { ($t.File -split ' :: ', 2)[1] } else { '' })
                $found = 0; $chars = 0; $paraCount = 0; $result = ''
                try {
                    if ($openErr) { $result = $openErr }
                    else {
                        $pt = @($parts | Where-Object { $_.Part -eq $partName }) | Select-Object -First 1
                        if (-not $pt) { $result = 'Not checked: attachment not found in the file' }
                        elseif ((Get-ReadState $pt) -ne 'OK') { $result = "Not checked: $(Get-ReadState $pt)" }
                        else {
                            $chars = $pt.Text.Length
                            $paras = Split-ContractParagraphs $pt.Text
                            $paraCount = $paras.Count
                            for ($i = 0; $i -lt $paras.Count; $i++) {
                                $p = $paras[$i]
                                if ($flagged.ContainsKey("$($t.Folder)|$($t.File)|$($i + 1)")) { continue }
                                if ($p.Length -lt 25) { continue }   # skip labels, page numbers, signature lines
                                if ($p -match $catAll -or $p -match $broad) {
                                    $found++
                                    $body = $p; if ($body.Length -gt 800) { $body = $body.Substring(0, 800) + '...' }
                                    $cand.Add([pscustomobject][ordered]@{
                                        Contract = $t.Contract; File = $t.File; Folder = $t.Folder; Paragraph = $i + 1
                                        MatchedWords = (Get-DistinctMatches $p "$broad|$catAll")
                                        Text = $body
                                        IsRealRequirement = ''   # reviewer fills in: Yes / No
                                    })
                                }
                            }
                            $result = $(if ($chars -lt $LowTextCharacters) { "LOW TEXT ($chars characters): open it and confirm it was read fully" }
                                        elseif ($found) { "Review $found paragraph(s)" } else { 'No security, compliance or notice wording' })
                        }
                    }
                } catch { $result = "Error: $($_.Exception.Message)" }
                $fileRes.Add([pscustomobject][ordered]@{ Contract = $t.Contract; File = $t.File; Folder = $t.Folder; Characters = $chars; Paragraphs = $paraCount; Candidates = $found; Result = $result })
            }
        }
    } finally {
        Write-Progress -Activity 'Security safety-net check' -Completed
        Close-ReaderContext $ctx
        Restore-PdfPrompt $pdfState
    }

    # Notice-search findings for the same folders
    $noticeRows = @(); $noticeMissing = @(); $noticeNote = ''
    $nClauses = & $latest 'Contract_Notice_Clauses_*.csv'
    $nStatus  = & $latest 'Contract_Files_Status_*.csv'
    if ($nClauses -and $nStatus) {
        $top = { param($f) ($f -split '[\\/]')[0] }
        $noticeRows = @(Import-Csv -LiteralPath $nClauses | Where-Object { $contracts -contains (& $top $_.Folder) } |
            Select-Object @{n='Contract';e={& $top $_.Folder}}, File, Folder, Paragraph, Categories, ClauseNumbers, TimeFrames, NotifyWho, Text)
        $covered = @{}
        foreach ($s in @(Import-Csv -LiteralPath $nStatus)) { if ($s.Status -eq 'OK') { $covered["$($s.Folder)|$($s.File)"] = $true } }
        $noticeMissing = @($status | Where-Object { $_.Status -eq 'OK' -and -not $covered.ContainsKey("$($_.Folder)|$($_.File)") } | Select-Object Contract, File, Folder)
        $noticeNote = "from $nClauses"
    } else { $noticeNote = 'NOT AVAILABLE: no Find-ContractNotices results found; run it on the same folder for notice duties' }

    $stamp = Get-Date -Format 'yyyyMMdd_HHmm'
    $candCsv   = Join-Path $OutFolder "Contract_Security_Coverage_Candidates_$stamp.csv"
    $filesCsv  = Join-Path $OutFolder "Contract_Security_Coverage_Files_$stamp.csv"
    $noticeCsv = Join-Path $OutFolder "Contract_Security_Scope_Notice_Findings_$stamp.csv"
    $missCsv   = Join-Path $OutFolder "Contract_Security_Scope_Notice_NotCovered_$stamp.csv"
    $cand | Export-Csv -LiteralPath $candCsv -NoTypeInformation -Encoding UTF8
    $fileRes | Export-Csv -LiteralPath $filesCsv -NoTypeInformation -Encoding UTF8
    $noticeRows | Export-Csv -LiteralPath $noticeCsv -NoTypeInformation -Encoding UTF8
    $noticeMissing | Export-Csv -LiteralPath $missCsv -NoTypeInformation -Encoding UTF8

    Write-Host ""
    Write-Host "Safety net: $($fileRes.Count) files re-read"
    Write-Host "  No security, compliance or notice wording : $(@($fileRes | Where-Object Result -eq 'No security, compliance or notice wording').Count)"
    Write-Host "  Have paragraphs to review                 : $(@($fileRes | Where-Object { [int]$_.Candidates -gt 0 }).Count) files, $($cand.Count) paragraphs"
    Write-Host "  LOW TEXT (open and check)                 : $(@($fileRes | Where-Object Result -like 'LOW TEXT*').Count)"
    Write-Host "  Could not be checked                      : $(@($fileRes | Where-Object { $_.Result -like 'Not checked*' -or $_.Result -like 'Error*' -or $_.Result -like 'File not found*' }).Count)"
    Write-Host "Not read by the search (read in full)       : $(@($status | Where-Object Status -ne 'OK').Count)"
    Write-Host ""
    Write-Host "Notice duties for these contracts ($noticeNote):"
    if ($nClauses -and $nStatus) {
        foreach ($c in $contracts) {
            $rows = @($noticeRows | Where-Object Contract -eq $c)
            $cats = @($rows | ForEach-Object { $_.Categories -split '; ' } | Where-Object { $_ } | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Count)" })
            Write-Host ("  {0}: {1} paragraphs   {2}" -f $c, $rows.Count, ($cats -join '  '))
        }
        Write-Host "  In-scope files the notice search did not read: $($noticeMissing.Count)"
    }
    Write-Host "Candidates:     $candCsv"
    Write-Host "Per file:       $filesCsv"
    Write-Host "Notice duties:  $noticeCsv"
    Write-Host "Not in notice search: $missCsv"
}
