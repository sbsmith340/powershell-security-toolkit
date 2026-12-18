# Find-ContractNotices

Finds notice requirements in a folder of contracts on a Windows laptop: Word and PDF (.docx .doc .docm .rtf .pdf), Outlook and other emails with their attachments (.msg .eml), spreadsheets (.xlsx .xls .xlsm) and text (.txt .csv). Every other file is listed as "Not searched: <type>" so the totals cover every file.
Read-only, Windows PowerShell 5.1 (ISE), no admin rights. Uses the installed Word, Excel and Outlook, and Windows' built-in mail component (CDO) for .eml; email attachments are copied to a temporary folder, read, and deleted.

Output (Documents\ContractNotices):
- Contract_Notice_Clauses_<stamp>.csv: one row per paragraph with a notice requirement.
  Columns: File, Folder, Paragraph, NearestHeadingAbove, Categories, ClauseNumbers, ClauseRequirement, TimeFrames, NotifyWho, Text, NextParagraph
- Contract_Files_Status_<stamp>.csv: one row per file (OK, Password protected, Could not open, No readable text, Error).

Categories: Assignment / change of ownership; Notice provision (how and where); Termination / renewal notice;
Key personnel; Incident / security reporting; Bankruptcy / insolvency; SAM / size status; Other notice obligation.

FAR/DFARS clauses that are only listed by number (52.215-19, 52.219-28, 52.204-13, 52.242-13, 252.204-7012,
52.204-25, 52.232-23, 52.217-8, 52.217-9, FAR 42.12, 41 U.S.C. 6305) are recognized and summarized in ClauseRequirement.
Summaries come from the published regulation text; confirm against the clause version in each contract.

This is a search aid, not legal review. Have contracts or legal staff confirm each requirement.

## Summarize-ContractNotices
Run after Find-ContractNotices (paste Summarize-ContractNotices.ps1 into ISE, F5, then `Summarize-ContractNotices`).
- Contract_Notice_Summary_ByContract_<stamp>.csv: one row per contract folder (top-level folder; loose files are their own contract).
- Contract_Notice_Summary_ByFile_<stamp>.csv: one row per file.
Each category column shows paragraph count, time frames, who to notify, clause numbers, and "See:" references to the exact file and paragraph.
Time frames and recipients are collected per paragraph; confirm against the referenced paragraph.

## Test-ContractNoticeCoverage (in Find-ContractNotices.ps1)
Checks the "no notice requirements" diagnosis after a search:
- Safety net: reopens files with no hits (or all files with -AllFiles) and lists every paragraph with obligation or
  notice-type wording the main search did not capture (broad on purpose). Reviewer marks IsRealObligation.
- Audit sample: random files (half no hits, half with hits; fixed seed) plus every unreadable file, for a person to read in full.
Outputs: Contract_Notice_Coverage_Candidates, Contract_Notice_Coverage_Files, Contract_Notice_Audit_Sample.

## Find-ContractDuplicates (Find-ContractDuplicates.ps1)
Flags exact duplicates (SHA-256), the same document in another format, versions (draft/final/signed/executed/v2/rev/dates/copy),
modifications and amendments (P00001, A00002, Mod 2, Amendment 3), and files with nearly identical notice language.
Suggests the current file in each group (executed/signed > final > plain > copy > draft/redline, then version, then newest).

## Find-ContractSecurityRequirements (Find-ContractSecurityRequirements.ps1)
Security and compliance requirements for the in-scope (transitioning) contracts only. Load Find-ContractNotices.ps1 first
(it supplies the file readers), then this file, then:
`Find-ContractSecurityRequirements -Path 'X:\' -Folders 'Folder A', 'Folder B' -SuppressPdfPrompt`
Only the listed top-level folders are read; each is a "Contract" in the outputs. Same read-only, local behavior.
PII/PHI: by default only agreement documents (PDF, Word, RTF) are opened. Emails and spreadsheets/text/other files are
listed as "Not opened ... (may hold PII/PHI)"; add -IncludeEmail or -IncludeDataFiles to read them. Outputs contain
contract wording: keep them in the Karna OneDrive output folder and share counts only.

Categories (a paragraph counts only if it also has requirement wording such as shall, must, comply, required):
HIPAA / health information; Privacy / PII; Cybersecurity / IT security; Incident / breach reporting;
Data handling / ownership / return; Confidentiality / nondisclosure; Records retention; Audit / inspection rights;
Personnel security / training; Accessibility (Section 508); Insurance / indemnification; Federal award / flow-down terms.
Common FAR/DFARS security clauses listed only by number (52.204-9, -21, -23, -25, -27, 52.224-1/-2/-3, 52.239-1,
52.215-2, 52.222-54, 52.203-12, 52.203-17, 52.209-6, 52.222-50, 252.204-7012) are recognized.
References (FAR/DFARS/HHSAR clauses, CFR, U.S.C., NIST SP 800-x, OMB circulars) are recorded on every row.

Outputs: Contract_Security_Requirements_<stamp>.csv (one row per paragraph, with ReviewerNotes column),
Contract_Security_Files_Status_<stamp>.csv, Contract_Security_Summary_ByContract_<stamp>.csv (paragraphs per category,
NOT FOUND where a category has no hits, plus all references). A search aid, not legal review.

## Test-ContractSecurityCoverage (in Find-ContractSecurityRequirements.ps1)
Safety net after Find-ContractSecurityRequirements: re-reads every 0-hit file (or all with -AllFiles) and lists every
paragraph with any security, compliance or notification wording not already captured (reviewer marks IsRealRequirement);
flags LOW TEXT files (under 1,500 characters read: possible scan or bad PDF conversion); pulls the latest
Find-ContractNotices findings for the same folders and lists in-scope files that search did not read.
Outputs: Contract_Security_Coverage_Candidates, Contract_Security_Coverage_Files, Contract_Security_Scope_Notice_Findings,
Contract_Security_Scope_Notice_NotCovered.
