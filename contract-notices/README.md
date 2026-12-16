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
