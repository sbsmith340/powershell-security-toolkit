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
    'Assignment / change of ownership' = '\bassign(ment|ments|s|able|ability)?\b(?!ed)|\bnovat(e|ion|ed)\b|\bchange (of|in) (control|ownership)\b|\bmerg(er|ers|e|ed|ing)\b|\b(is|be|been|being) acquired\b|\bacquired by\b|\bacquisition of (all|substantially all|a controlling|the (assets|stock|equity|business))\b|\bsuccessors?(-| )in(-| )interest\b|\bsuccessors and assigns\b|\bchange of name\b|\b(corporate|ownership) structure\b'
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
$script:GenericNotice = '\b(notify|notification|written notice|prior notice|advance notice|(shall|must|will|agrees? to)( promptly| immediately)? (inform|advise|report|notify|disclose))\b'
# A deadline can be a number ("30 days") or a word ("promptly", "prior to")
$script:DeadlineWords = '\b(promptly|immediately|prior to|in advance|no later than|as soon as|before)\b'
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

function Split-ContractParagraphs([string]$Text) {
    # Word text uses \r for paragraphs, BEL (7) for table cells, 11 for line breaks, 12 for page breaks
    $norm = $Text -replace [char]7, "`r" -replace [char]12, "`r" -replace [char]11, ' ' -replace "`n", "`r"
    return ,([object[]]@($norm -split "`r" | ForEach-Object { ($_ -replace '\s+', ' ').Trim() } | Where-Object { $_ -ne '' }))
}

function Get-NoticeHits {
    # Pure text analysis: returns one object per paragraph that carries a notice requirement.
    param([string]$Text, [string]$FileName = '', [string]$Folder = '', [int]$MaxTextLength = 1500)
    $paras = Split-ContractParagraphs $Text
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
        if ($cats.Count -eq 0 -and ($p -match $script:GenericNotice) -and ($times -or $p -match $script:DeadlineWords)) { $cats.Add('Other notice obligation') }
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

function Set-PdfPromptOff {
    # Turns off Word's "Word will now convert your PDF" message (current user only, no admin) and returns the old value.
    $key = 'HKCU:\Software\Microsoft\Office\16.0\Word\Options'
    if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
    $old = (Get-ItemProperty -Path $key -Name 'DisableConvertPdfWarning' -ErrorAction SilentlyContinue).DisableConvertPdfWarning
    Set-ItemProperty -Path $key -Name 'DisableConvertPdfWarning' -Value 1 -Type DWord
    return [pscustomobject]@{ Key = $key; Old = $old }
}
function Restore-PdfPrompt($State) {
    if (-not $State) { return }
    if ($null -eq $State.Old) { Remove-ItemProperty -Path $State.Key -Name 'DisableConvertPdfWarning' -ErrorAction SilentlyContinue }
    else { Set-ItemProperty -Path $State.Key -Name 'DisableConvertPdfWarning' -Value $State.Old -Type DWord }
}
function New-WordReader([bool]$Visible) {
    $w = New-Object -ComObject Word.Application
    $w.Visible = $Visible
    $w.DisplayAlerts = 0          # no pop-ups, including the PDF conversion message
    return $w
}
function Close-WordReader($Word) {
    if ($Word) { try { $Word.Quit(0) } catch { }; try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($Word) } catch { } }
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
}
function Read-ContractText($Word, [string]$FullName) {
    # Opens read-only and closes without saving. A dummy password makes protected files fail fast instead of prompting.
    $text = $null; $errText = ''; $doc = $null
    try {
        $doc = $Word.Documents.Open($FullName, $false, $true, $false, 'x-no-password-x', 'x-no-password-x')
        $text = $doc.Content.Text
    } catch {
        $errText = $_.Exception.Message
        try {   # files downloaded from the web may only open in Protected View
            $pv = $Word.ProtectedViewWindows.Open($FullName, $false, 'x-no-password-x', $false)
            $text = $pv.Document.Content.Text
            $pv.Close()
            $errText = ''
        } catch { }
    } finally {
        if ($doc) { try { $doc.Close(0) } catch { } }
    }
    return [pscustomobject]@{ Text = $text; Error = $errText }
}
function Get-ReadState($Read) {
    if ($null -eq $Read.Text -and $Read.Error -like 'Not searched*') { return $Read.Error }
    if ($null -eq $Read.Text) { if ($Read.Error -match 'password') { return 'Password protected' } else { return 'Could not open' } }
    if ($Read.Text.Trim().Length -lt 50) { return 'No readable text (scanned image or empty)' }
    return 'OK'
}

# ---------------- File types ----------------
$script:WordExt  = @('.docx', '.doc', '.docm', '.rtf', '.pdf')
$script:ExcelExt = @('.xlsx', '.xls', '.xlsm')
$script:TextExt  = @('.txt', '.csv')
$script:MailExt  = @('.msg', '.eml')
$script:ImageExt = @('.png', '.jpg', '.jpeg', '.gif', '.bmp', '.tif', '.tiff')   # email attachments of these types are logos/signatures: skipped
$script:SkipNames = @('thumbs.db', 'desktop.ini', '.ds_store')

function Test-ContractFileListed([System.IO.FileInfo]$File) {
    # Every file is listed except Office temp files and Windows system files
    return -not ($File.Name -like '~$*' -or $script:SkipNames -contains $File.Name.ToLower())
}
function Read-AllTextSafe([string]$FullName) {
    try { return [System.IO.File]::ReadAllText($FullName) } catch { }
    $lp = $(if ($FullName.StartsWith('\\')) { '\\?\UNC\' + $FullName.Substring(2) } else { '\\?\' + $FullName })
    return [System.IO.File]::ReadAllText($lp)
}
function New-ReaderContext([bool]$Visible) {
    $t = Join-Path ([System.IO.Path]::GetTempPath()) ('ContractNotices_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $t -Force | Out-Null
    return @{ Word = $null; Excel = $null; Outlook = $null; Visible = $Visible; Temp = $t }
}
function Get-OfficeApp($Ctx, [string]$Name) {
    if ($Ctx[$Name]) { return $Ctx[$Name] }
    switch ($Name) {
        'Word'    { $Ctx.Word = New-WordReader $Ctx.Visible }
        'Excel'   { $x = New-Object -ComObject Excel.Application; $x.Visible = $Ctx.Visible; $x.DisplayAlerts = $false; $x.AskToUpdateLinks = $false; $Ctx.Excel = $x }
        'Outlook' { $Ctx.Outlook = New-Object -ComObject Outlook.Application }
    }
    return $Ctx[$Name]
}
function Close-ReaderContext($Ctx) {
    if (-not $Ctx) { return }
    if ($Ctx.Word) { Close-WordReader $Ctx.Word }
    if ($Ctx.Excel) { try { $Ctx.Excel.Quit() } catch { }; try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($Ctx.Excel) } catch { } }
    if ($Ctx.Outlook) { try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($Ctx.Outlook) } catch { } }   # Outlook is not closed: you may be using it
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    if ($Ctx.Temp -and (Test-Path -LiteralPath $Ctx.Temp)) { Remove-Item -LiteralPath $Ctx.Temp -Recurse -Force -ErrorAction SilentlyContinue }
}
function Read-ExcelText($Excel, [string]$FullName) {
    # Every sheet, read-only, one line per row with cells separated by " | "
    $text = $null; $errText = ''; $wb = $null
    try {
        # FileName, UpdateLinks, ReadOnly, Format, Password, WriteResPassword, IgnoreReadOnlyRecommended
        $wb = $Excel.Workbooks.Open($FullName, 0, $true, 5, 'x-no-password-x', 'x-no-password-x', $true)
        $sb = New-Object System.Text.StringBuilder
        foreach ($ws in $wb.Worksheets) {
            [void]$sb.Append('Sheet: ' + $ws.Name + "`r")
            $v = $ws.UsedRange.Value2
            if ($v -is [System.Array] -and $v.Rank -eq 2) {
                for ($r = $v.GetLowerBound(0); $r -le $v.GetUpperBound(0); $r++) {
                    $cells = @(for ($c = $v.GetLowerBound(1); $c -le $v.GetUpperBound(1); $c++) { $x = $v[$r, $c]; if ($null -ne $x -and "$x" -ne '') { "$x" } })
                    if ($cells.Count) { [void]$sb.Append(($cells -join ' | ') + "`r") }
                }
            } elseif ($null -ne $v -and "$v" -ne '') { [void]$sb.Append("$v`r") }
        }
        $text = $sb.ToString()
    } catch { $errText = $_.Exception.Message }
    finally { if ($wb) { try { $wb.Close($false) } catch { } } }
    return [pscustomobject]@{ Text = $text; Error = $errText }
}
function Get-SingleText($Ctx, [string]$FullName, [string]$Ext) {
    if ($script:WordExt -contains $Ext)  { return Read-ContractText (Get-OfficeApp $Ctx 'Word') $FullName }
    if ($script:ExcelExt -contains $Ext) { return Read-ExcelText (Get-OfficeApp $Ctx 'Excel') $FullName }
    if ($script:TextExt -contains $Ext)  {
        try { return [pscustomobject]@{ Text = (Read-AllTextSafe $FullName); Error = '' } }
        catch { return [pscustomobject]@{ Text = $null; Error = $_.Exception.Message } }
    }
    return [pscustomobject]@{ Text = $null; Error = "Not searched: $Ext file" }
}
function ConvertFrom-HtmlText([string]$Html) {
    if (-not $Html) { return '' }
    $t = $Html -replace '(?is)<(style|script)[^>]*>.*?</\1>', ' ' -replace '(?i)<br\s*/?>|</p>|</div>|</tr>|</li>', "`r" -replace '<[^>]+>', ' '
    return [System.Net.WebUtility]::HtmlDecode($t)
}
function Add-AttachmentPart($Ctx, [System.Collections.Generic.List[object]]$Parts, [string]$Name, [scriptblock]$Save) {
    # $Save writes the attachment to the path it is given
    $ext = [System.IO.Path]::GetExtension($Name).ToLower()
    if ($script:ImageExt -contains $ext) { return }
    if (-not (($script:WordExt + $script:ExcelExt + $script:TextExt) -contains $ext)) {
        $Parts.Add([pscustomobject]@{ Part = $Name; Text = $null; Error = "Not searched: $ext attachment" }); return
    }
    $tmp = Join-Path $Ctx.Temp ([guid]::NewGuid().ToString('N').Substring(0, 8) + $ext)
    try {
        & $Save $tmp
        $r = Get-SingleText $Ctx $tmp $ext
        $Parts.Add([pscustomobject]@{ Part = $Name; Text = $r.Text; Error = $r.Error })
    } catch { $Parts.Add([pscustomobject]@{ Part = $Name; Text = $null; Error = $_.Exception.Message }) }
    finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}
function Read-MsgParts($Ctx, [string]$FullName) {
    $parts = New-Object System.Collections.Generic.List[object]; $mi = $null
    try {
        $mi = (Get-OfficeApp $Ctx 'Outlook').Session.OpenSharedItem($FullName)
        $hdr = "Subject: $($mi.Subject)`rFrom: $($mi.SenderName)`rTo: $($mi.To)`rSent: $($mi.SentOn)`r"
        $parts.Add([pscustomobject]@{ Part = ''; Text = $hdr + [string]$mi.Body; Error = '' })
        for ($i = 1; $i -le $mi.Attachments.Count; $i++) {
            $a = $mi.Attachments.Item($i)
            Add-AttachmentPart $Ctx $parts ([string]$a.FileName) ({ param($p) $a.SaveAsFile($p) }.GetNewClosure())
        }
    } catch {
        if ($parts.Count -eq 0) { $parts.Add([pscustomobject]@{ Part = ''; Text = $null; Error = $_.Exception.Message }) }
        else { $parts.Add([pscustomobject]@{ Part = '(remaining attachments)'; Text = $null; Error = $_.Exception.Message }) }
    } finally { if ($mi) { try { $mi.Close(1) } catch { } } }   # 1 = discard, never save
    return ,([object[]]$parts.ToArray())
}
function Read-EmlParts($Ctx, [string]$FullName) {
    $parts = New-Object System.Collections.Generic.List[object]; $stm = $null
    try {
        # Windows' built-in mail component (CDO) parses the message and its attachments
        $stm = New-Object -ComObject ADODB.Stream
        $stm.Open(); $stm.LoadFromFile($FullName)
        $msg = New-Object -ComObject CDO.Message
        $msg.DataSource.OpenObject($stm, '_Stream')
        $body = [string]$msg.TextBody; if (-not $body.Trim()) { $body = ConvertFrom-HtmlText ([string]$msg.HTMLBody) }
        $hdr = "Subject: $($msg.Subject)`rFrom: $($msg.From)`rTo: $($msg.To)`rSent: $($msg.SentOn)`r"
        $parts.Add([pscustomobject]@{ Part = ''; Text = $hdr + $body; Error = '' })
        for ($i = 1; $i -le $msg.Attachments.Count; $i++) {
            $bp = $msg.Attachments.Item($i)
            Add-AttachmentPart $Ctx $parts ([string]$bp.FileName) ({ param($p) $bp.SaveToFile($p) }.GetNewClosure())
        }
    } catch {
        if ($parts.Count -eq 0) {   # fall back to the raw message text (headers and plain-text body)
            try { $parts.Add([pscustomobject]@{ Part = ''; Text = (Read-AllTextSafe $FullName); Error = 'Read as raw text (attachments not opened)' }) }
            catch { $parts.Add([pscustomobject]@{ Part = ''; Text = $null; Error = $_.Exception.Message }) }
        } else { $parts.Add([pscustomobject]@{ Part = '(remaining attachments)'; Text = $null; Error = $_.Exception.Message }) }
    } finally { if ($stm) { try { $stm.Close() } catch { } } }
    return ,([object[]]$parts.ToArray())
}
function Get-ContractParts($Ctx, [string]$FullName) {
    # One part per readable piece: the file itself, plus each email attachment
    $ext = [System.IO.Path]::GetExtension($FullName).ToLower()
    if ($ext -eq '.msg') { return Read-MsgParts $Ctx $FullName }
    if ($ext -eq '.eml') { return Read-EmlParts $Ctx $FullName }
    $r = Get-SingleText $Ctx $FullName $ext
    return ,([object[]]@([pscustomobject]@{ Part = ''; Text = $r.Text; Error = $r.Error }))
}
function Get-PartFileName([string]$File, [string]$Part) { if ($Part) { return "$File :: $Part" } else { return $File } }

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
    $Path = (Resolve-Path -LiteralPath $Path).ProviderPath
    if ($Path.Length -gt 3) { $Path = $Path.TrimEnd('\', '/') }   # keep a drive root like X:\ intact
    New-Item -ItemType Directory -Path $OutFolder -Force | Out-Null
    $stamp = Get-Date -Format 'yyyyMMdd_HHmm'
    $hitsCsv = Join-Path $OutFolder "Contract_Notice_Clauses_$stamp.csv"
    $statusCsv = Join-Path $OutFolder "Contract_Files_Status_$stamp.csv"

    $files = @(Get-ChildItem -LiteralPath $Path -Recurse -File | Where-Object { Test-ContractFileListed $_ } | Sort-Object FullName)
    if ($files.Count -eq 0) { throw "No files found under $Path" }
    Write-Host "Found $($files.Count) files. Word, Excel and Outlook are started hidden as needed..."

    $allHits = New-Object System.Collections.Generic.List[object]
    $status = New-Object System.Collections.Generic.List[object]
    $ctx = $null; $pdfState = $null
    try {
        if ($SuppressPdfPrompt) { $pdfState = Set-PdfPromptOff }
        $ctx = New-ReaderContext ([bool]$ShowWord)
        $n = 0
        foreach ($f in $files) {
            $n++
            Write-Progress -Activity 'Reading contracts' -Status "$n of $($files.Count): $($f.Name)" -PercentComplete ([int](100 * $n / $files.Count))
            $rel = ''
            if ($f.DirectoryName.Length -gt $Path.Length) { $rel = $f.DirectoryName.Substring($Path.Length).TrimStart('\', '/') }
            $ext = $f.Extension.ToLower()
            $parts = @()
            try { $parts = Get-ContractParts $ctx $f.FullName }   # one file's failure is recorded and the run continues
            catch { $parts = @([pscustomobject]@{ Part = ''; Text = $null; Error = $_.Exception.Message }) }
            foreach ($pt in $parts) {
                $name = Get-PartFileName $f.Name $pt.Part
                $text = $pt.Text; $errText = [string]$pt.Error; $hits = @()
                $state = 'Error'
                try {
                    $state = Get-ReadState $pt
                    if ($state -eq 'OK') {
                        $hits = Get-NoticeHits -Text $text -FileName $name -Folder $rel -MaxTextLength $MaxTextLength
                        foreach ($h in $hits) { $allHits.Add($h) }
                    }
                } catch { $state = 'Error'; $errText = $_.Exception.Message; $hits = @() }
                $type = $(if ($pt.Part) { [System.IO.Path]::GetExtension($pt.Part).TrimStart('.').ToUpper() + ' (attachment)' } else { $ext.TrimStart('.').ToUpper() })
                $status.Add([pscustomobject][ordered]@{
                    File = $name; Folder = $rel; Type = $type; Status = $state
                    Characters = $(if ($text) { $text.Length } else { 0 }); NoticeParagraphs = @($hits).Count; Error = $errText
                })
                Write-Host ("{0,4}/{1}  {2,-60} {3,-28} {4} hits" -f $n, $files.Count, $name, $state, @($hits).Count)
            }
        }
    } finally {
        Write-Progress -Activity 'Reading contracts' -Completed
        Close-ReaderContext $ctx      # closes Word and Excel, releases Outlook, deletes temporary attachment copies
        Restore-PdfPrompt $pdfState   # put the setting back the way it was
    }

    $allHits | Export-Csv -LiteralPath $hitsCsv -NoTypeInformation -Encoding UTF8
    $status  | Export-Csv -LiteralPath $statusCsv -NoTypeInformation -Encoding UTF8
    $problem = @($status | Where-Object { $_.Status -ne 'OK' }).Count
    Write-Host ""
    $attach = @($status | Where-Object { $_.File -like '* :: *' }).Count
    Write-Host "Files: $($files.Count)   Email attachments read separately: $attach   Status rows: $($status.Count)"
    Write-Host "Not OK (manual review): $problem   Notice paragraphs found: $($allHits.Count)"
    $status | Group-Object Status | Sort-Object Count -Descending | ForEach-Object { Write-Host ("  {0,-45} {1}" -f $_.Name, $_.Count) }
    Write-Host "Clauses:  $hitsCsv"
    Write-Host "Status:   $statusCsv"
}

function Test-ContractNoticeCoverage {
    <#
      Checks the "no notice requirements" diagnosis.
      1) Safety net: reopens files the search found nothing in (or all files with -AllFiles) and lists every paragraph
         with any obligation or notice-type wording that the main search did not already capture. Broad on purpose.
      2) Audit sample: picks files at random (half with no hits, half with hits) for a person to read in full,
         plus every file that could not be read.
      Read-only, local only. Usage: Test-ContractNoticeCoverage -Path 'C:\Migration\Contracts'
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$OutFolder = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'ContractNotices'),
        [string]$ClausesCsv,
        [string]$StatusCsv,
        [int]$SampleSize = 10,
        [int]$Seed = 20261215,          # same seed = same sample if run again
        [switch]$AllFiles,
        [switch]$SuppressPdfPrompt,
        [switch]$ShowWord
    )
    $ErrorActionPreference = 'Stop'
    if (-not (Test-Path -LiteralPath $Path)) { throw "Folder not found: $Path" }
    $Path = (Resolve-Path -LiteralPath $Path).ProviderPath
    if ($Path.Length -gt 3) { $Path = $Path.TrimEnd('\', '/') }   # keep a drive root like X:\ intact
    if (-not $ClausesCsv) { $ClausesCsv = (Get-ChildItem -LiteralPath $OutFolder -Filter 'Contract_Notice_Clauses_*.csv' | Sort-Object LastWriteTime | Select-Object -Last 1).FullName }
    if (-not $StatusCsv)  { $StatusCsv  = (Get-ChildItem -LiteralPath $OutFolder -Filter 'Contract_Files_Status_*.csv'   | Sort-Object LastWriteTime | Select-Object -Last 1).FullName }
    if (-not $ClausesCsv -or -not $StatusCsv) { throw "Run Find-ContractNotices first: its CSVs were not found in $OutFolder" }
    $status = @(Import-Csv -LiteralPath $StatusCsv)
    $clauses = @(Import-Csv -LiteralPath $ClausesCsv)
    $flagged = @{}; $catsByFile = @{}
    foreach ($c in $clauses) {
        $flagged["$($c.Folder)|$($c.File)|$($c.Paragraph)"] = $true
        $k = "$($c.Folder)|$($c.File)"; if (-not $catsByFile.ContainsKey($k)) { $catsByFile[$k] = @() }
        $catsByFile[$k] += ($c.Categories -split '; ')
    }

    # Broad net: obligation wording together with a notice-type topic, or a strong notice word on its own
    $obligation = '\b(shall|must|will|agrees? to|(is|are) required to|required to)\b'
    $topic = '\b(notices?|notif\w*|inform\w*|advis\w*|report\w*|consent\w*|approv\w*|assign\w*|transfer\w*|terminat\w*|cancel\w*|written|in writing|submit\w*|disclos\w*|novat\w*|successors?|change (of|in) (control|ownership|name))\b'
    $strong = '\b(notice|notify|notification|consent|novation|assignment|terminate|termination)\b'

    $targets = @($status | Where-Object { $_.Status -eq 'OK' -and ($AllFiles -or [int]$_.NoticeParagraphs -eq 0) })
    Write-Host "Safety-net check of $($targets.Count) files or attachments (search: $ClausesCsv)"
    $cand = New-Object System.Collections.Generic.List[object]
    $fileRes = New-Object System.Collections.Generic.List[object]
    # Group the targets by the physical file they come from, so each file is opened once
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
                Write-Progress -Activity 'Safety-net check' -Status "$n of $($targets.Count): $($t.File)" -PercentComplete ([int](100 * $n / [math]::Max(1, $targets.Count)))
                $partName = $(if ($t.File -like '* :: *') { ($t.File -split ' :: ', 2)[1] } else { '' })
                $found = 0; $paraCount = 0; $result = ''
                try {
                    if ($openErr) { $result = $openErr }
                    else {
                        $pt = @($parts | Where-Object { $_.Part -eq $partName }) | Select-Object -First 1
                        if (-not $pt) { $result = 'Not checked: attachment not found in the file' }
                        else {
                            $state = Get-ReadState $pt
                            if ($state -ne 'OK') { $result = "Not checked: $state" }
                            else {
                                $paras = Split-ContractParagraphs $pt.Text
                                $paraCount = $paras.Count
                                for ($i = 0; $i -lt $paras.Count; $i++) {
                                    $p = $paras[$i]
                                    if ($flagged.ContainsKey("$($t.Folder)|$($t.File)|$($i + 1)")) { continue }
                                    if (($p -match $obligation -and $p -match $topic) -or ($p -match $strong)) {
                                        $found++
                                        $body = $p; if ($body.Length -gt 800) { $body = $body.Substring(0, 800) + '...' }
                                        $cand.Add([pscustomobject][ordered]@{
                                            Contract = $(if ($t.Folder) { ($t.Folder -split '[\\/]')[0] } else { $phys })
                                            File = $t.File; Folder = $t.Folder; Paragraph = $i + 1
                                            FileHadHits = $(if ([int]$t.NoticeParagraphs -gt 0) { 'Yes' } else { 'No' })
                                            MatchedWords = (Get-DistinctMatches $p "$strong|$topic")
                                            Text = $body
                                            IsRealObligation = ''   # reviewer fills in: Yes / No
                                        })
                                    }
                                }
                                $result = $(if ($found) { "Review $found paragraph(s)" } else { 'No obligation-type wording found' })
                            }
                        }
                    }
                } catch { $result = "Error: $($_.Exception.Message)" }
                $fileRes.Add([pscustomobject][ordered]@{ File = $t.File; Folder = $t.Folder; Paragraphs = $paraCount; Candidates = $found; Result = $result })
                Write-Host ("{0,4}/{1}  {2,-60} {3}" -f $n, $targets.Count, $t.File, $result)
            }
        }
    } finally {
        Write-Progress -Activity 'Safety-net check' -Completed
        Close-ReaderContext $ctx
        Restore-PdfPrompt $pdfState
    }

    # Audit sample: half from files with no hits, half from files with hits, plus every unreadable file
    $rng = [System.Random]::new($Seed)
    $okFiles = @($status | Where-Object Status -eq 'OK')
    $zero = @($okFiles | Where-Object { [int]$_.NoticeParagraphs -eq 0 } | Sort-Object { $rng.Next() })
    $hit  = @($okFiles | Where-Object { [int]$_.NoticeParagraphs -gt 0 } | Sort-Object { $rng.Next() })
    $nz = [math]::Min([math]::Ceiling($SampleSize / 2), $zero.Count); $nh = [math]::Min($SampleSize - $nz, $hit.Count)
    $sample = New-Object System.Collections.Generic.List[object]
    function Add-Sample($s, [string]$group) {
        $k = "$($s.Folder)|$($s.File)"
        $sample.Add([pscustomobject][ordered]@{
            Group = $group; Contract = $(if ($s.Folder) { ($s.Folder -split '[\\/]')[0] } else { $s.File }); File = $s.File; Folder = $s.Folder
            ToolFoundParagraphs = $s.NoticeParagraphs
            ToolCategories = $(if ($catsByFile.ContainsKey($k)) { (@($catsByFile[$k] | Select-Object -Unique) -join '; ') } else { '' })
            ReviewerFoundObligations = ''; MissedByTool = ''; ReviewedBy = ''; ReviewDate = ''
        })
    }
    for ($i = 0; $i -lt $nz; $i++) { Add-Sample $zero[$i] 'Sample: tool found nothing' }
    for ($i = 0; $i -lt $nh; $i++) { Add-Sample $hit[$i] 'Sample: tool found notices' }
    foreach ($s in @($status | Where-Object Status -ne 'OK')) { Add-Sample $s "Not readable ($($s.Status)): read in full" }

    $stamp = Get-Date -Format 'yyyyMMdd_HHmm'
    $candCsv = Join-Path $OutFolder "Contract_Notice_Coverage_Candidates_$stamp.csv"
    $filesCsv = Join-Path $OutFolder "Contract_Notice_Coverage_Files_$stamp.csv"
    $sampleCsv = Join-Path $OutFolder "Contract_Notice_Audit_Sample_$stamp.csv"
    $cand | Export-Csv -LiteralPath $candCsv -NoTypeInformation -Encoding UTF8
    $fileRes | Export-Csv -LiteralPath $filesCsv -NoTypeInformation -Encoding UTF8
    $sample | Export-Csv -LiteralPath $sampleCsv -NoTypeInformation -Encoding UTF8

    $withCand = @($fileRes | Where-Object { [int]$_.Candidates -gt 0 }).Count
    $clean = @($fileRes | Where-Object Result -eq 'No obligation-type wording found').Count
    $notChecked = @($fileRes | Where-Object { $_.Result -like 'Not checked*' -or $_.Result -like 'Error*' -or $_.Result -like 'File not found*' }).Count
    Write-Host ""
    Write-Host "Safety net: $($fileRes.Count) files checked"
    Write-Host "  No obligation-type wording at all : $clean"
    Write-Host "  Have paragraphs to review         : $withCand files, $($cand.Count) paragraphs"
    Write-Host "  Could not be checked              : $notChecked"
    Write-Host "Audit sample: $nz files with no hits + $nh with hits, plus $(@($status | Where-Object Status -ne 'OK').Count) unreadable files"
    Write-Host "Candidates: $candCsv"
    Write-Host "Per file:   $filesCsv"
    Write-Host "Sample:     $sampleCsv"
}
