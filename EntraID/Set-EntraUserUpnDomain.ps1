#Requires -Modules Microsoft.Graph.Authentication, Microsoft.Graph.Users, Microsoft.Graph.Identity.DirectoryManagement
<#
.SYNOPSIS
    Moves every cloud-only Entra ID user from one sign-in domain to another.
.DESCRIPTION
    Changes only the domain part of the user principal name (UPN). Accounts that sync from
    Active Directory are skipped, because their name has to be changed there.
    The account running the script is skipped too, so it can't sign itself out halfway.
    The output lists every old and new name. Save it to a CSV so the change can be reversed.
.EXAMPLE
    .\Set-EntraUserUpnDomain.ps1 -OldDomain old-company.com -NewDomain new-company.com -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][ValidatePattern('^[a-z0-9.-]+\.[a-z]{2,}$')][string]$OldDomain,
    [Parameter(Mandatory)][ValidatePattern('^[a-z0-9.-]+\.[a-z]{2,}$')][string]$NewDomain
)
$ErrorActionPreference = 'Stop'

Connect-MgGraph -Scopes 'User.ReadWrite.All', 'Domain.Read.All' -NoWelcome

if (-not (Get-MgDomain -DomainId $NewDomain).IsVerified) {
    throw "'$NewDomain' is not verified in this tenant yet."
}

$query = @{
    Filter           = "endsWith(userPrincipalName,'@$OldDomain')"
    ConsistencyLevel = 'eventual'
    CountVariable    = 'total'
    Property         = 'id', 'userPrincipalName', 'onPremisesSyncEnabled'
    All              = $true
}
$me = (Get-MgContext).Account

foreach ($user in Get-MgUser @query) {
    $oldUpn = $user.UserPrincipalName
    $newUpn = '{0}@{1}' -f $oldUpn.Split('@')[0], $NewDomain

    $result = if ($user.OnPremisesSyncEnabled) { 'Skipped: change it in Active Directory' }
        elseif ($oldUpn -eq $me) { 'Skipped: this is the account running the script' }
        elseif ($PSCmdlet.ShouldProcess($oldUpn, "Change sign-in name to $newUpn")) {
            try {
                Update-MgUser -UserId $user.Id -UserPrincipalName $newUpn
                'Changed'
            }
            catch { "Failed: $($_.Exception.Message)" }
        }
        else { 'Not changed' }

    [pscustomobject]@{ OldUpn = $oldUpn; NewUpn = $newUpn; Result = $result }
}
