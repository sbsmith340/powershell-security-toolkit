// Column_Guide: what each Access_Register column means and who fills it in.
let
    Result = #table(type table [Column = text, Meaning = text, Filled_By = text], {
        {"Match_Status", "How the hire was matched to their main Karna account: Exact, Ambiguous, Likely (review), Possible (review), No match, Confirmed (manual), No Karna account (confirmed)", "Automatic"},
        {"Source_UPN_Final", "The person's main Karna sign-in (email); when several match, the plain account is chosen over suffix accounts like _adp", "Automatic"},
        {"Candidates", "Possible Karna accounts when more than one matched; put the right one in a 'Karna UPN' column on the hire list", "Automatic"},
        {"Source_Enabled", "Whether the main Karna account is enabled", "Automatic"},
        {"Source_Department", "Department on the main Karna account", "Automatic"},
        {"Source_Title", "Job title on the main Karna account", "Automatic"},
        {"Other_Accounts", "Other Karna accounts the same person owns, active or (disabled), e.g. jolson_adp@ or jolson_dp@; matched on first initial + last name + suffix, or listed in an 'Other Karna Accounts' column on the hire list", "Automatic"},
        {"Account_Count", "Total Karna accounts for this person (main + other)", "Automatic"},
        {"Karna_Groups", "Every Karna group across all their accounts; items from another account end with {account}", "Automatic"},
        {"Karna_Group_Count", "Number of distinct Karna groups", "Automatic"},
        {"Entra_Active_Roles", "Entra admin roles held right now, across all their accounts; {account} shows which one", "Automatic"},
        {"Entra_Eligible_Roles", "Entra admin roles they can activate through PIM, across all their accounts", "Automatic"},
        {"Azure_Direct_Assignments", "Number of Azure roles assigned directly to any of their accounts", "Automatic"},
        {"Azure_Direct_Roles", "Azure roles assigned directly, active and (Eligible): Role @ resource [subscription file] {account}", "Automatic"},
        {"Azure_Via_Group", "Azure roles received through group membership", "Automatic"},
        {"Review_Notes", "Why this row needs a human check: main account not confirmed, or an account linked to more than one hire", "Automatic"},
        {"Admin_Review_Required", "Yes if they hold any admin-level role, have a separate admin account, or have a Review_Note; needs explicit approval", "Automatic"},
        {"Decision", "What happens to this person's Karna access: Migrate as-is / Migrate reduced / Do not migrate / Needs review", "Reviewer"},
        {"Target_Role", "The JBS role they should have after the move (Entra or Azure); 'None' for standard users", "Reviewer"},
        {"Target_Groups", "JBS groups to add them to; compare with 'JBS permissions and groups assigned'", "Reviewer"},
        {"Reviewer", "Name of the manager or owner who approved the Decision", "Reviewer"},
        {"Review_Date", "Date the Decision was approved", "Reviewer"}
    })
in
    Result
