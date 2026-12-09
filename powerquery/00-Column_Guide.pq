// Column_Guide: what each Access_Register column means and who fills it in.
let
    Result = #table(type table [Column = text, Meaning = text, Filled_By = text], {
        {"Match_Status", "How the hire was matched to a Karna account: Exact, Ambiguous, Likely (review), Possible (review), No match, Confirmed (manual)", "Automatic"},
        {"Source_UPN_Final", "The Karna sign-in (email) used for every lookup in this row", "Automatic"},
        {"Candidates", "Possible Karna accounts when more than one matched; put the right one in a 'Karna UPN' column on the hire list", "Automatic"},
        {"Source_Enabled", "Whether the Karna account is currently enabled", "Automatic"},
        {"Source_Department", "Department on the Karna account", "Automatic"},
        {"Source_Title", "Job title on the Karna account", "Automatic"},
        {"Karna_Groups", "Every Karna group the person belongs to (blank until a _UserGroups_ or _GroupMembers_ file is added)", "Automatic"},
        {"Karna_Group_Count", "Number of Karna groups the person belongs to", "Automatic"},
        {"Entra_Active_Roles", "Entra admin roles the person holds right now", "Automatic"},
        {"Entra_Eligible_Roles", "Entra admin roles the person can activate through PIM", "Automatic"},
        {"Azure_Direct_Assignments", "Number of Azure roles assigned directly to the person", "Automatic"},
        {"Azure_Direct_Roles", "Azure roles assigned directly: Role @ resource [subscription file]", "Automatic"},
        {"Azure_Via_Group", "Azure roles received through group membership (blank until group member files are added)", "Automatic"},
        {"Admin_Review_Required", "Yes if the person holds any admin-level Entra or Azure role; needs explicit approval before anything carries over", "Automatic"},
        {"Decision", "What happens to this person's Karna access: Migrate as-is / Migrate reduced / Do not migrate / Needs review", "Reviewer"},
        {"Target_Role", "The JBS role they should have after the move (Entra or Azure); 'None' for standard users", "Reviewer"},
        {"Target_Groups", "JBS groups to add them to (department, app access, Azure access); compare with 'JBS permissions and groups assigned'", "Reviewer"},
        {"Reviewer", "Name of the manager or owner who approved the Decision", "Reviewer"},
        {"Review_Date", "Date the Decision was approved", "Reviewer"}
    })
in
    Result
