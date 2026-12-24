#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Moves every Active Directory user from one sign-in domain to another.
.DESCRIPTION
    Changes only the domain part of the user principal name (UPN), so
    alex@old-company.com becomes alex@new-company.com. Email addresses are not changed.
    Use this for on-premises accounts, including accounts that sync to Entra ID.
    The output lists every old and new name. Save it to a CSV so the change can be reversed.
.EXAMPLE
    .\Set-ADUserUpnDomain.ps1 -OldDomain old-company.com -NewDomain new-company.com -WhatIf
.EXAMPLE
    .\Set-ADUserUpnDomain.ps1 -OldDomain old-company.com -NewDomain new-company.com -SearchBase 'OU=Pilot,DC=corp,DC=example' |
        Export-Csv .\upn-changes.csv -NoTypeInformation
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][ValidatePattern('^[a-z0-9.-]+\.[a-z]{2,}$')][string]$OldDomain,
    [Parameter(Mandatory)][ValidatePattern('^[a-z0-9.-]+\.[a-z]{2,}$')][string]$NewDomain,
    [string]$SearchBase
)
$ErrorActionPreference = 'Stop'

$forest = Get-ADForest
if (@($forest.UPNSuffixes) + @($forest.Domains) -notcontains $NewDomain) {
    throw "'$NewDomain' is not a UPN suffix in this forest. Add it in Active Directory Domains and Trusts first."
}

$query = @{ Filter = "UserPrincipalName -like '*@$OldDomain'" }
if ($SearchBase) { $query.SearchBase = $SearchBase }

foreach ($user in Get-ADUser @query) {
    $oldUpn = $user.UserPrincipalName
    $newUpn = '{0}@{1}' -f $oldUpn.Split('@')[0], $NewDomain

    $result = if ($PSCmdlet.ShouldProcess($oldUpn, "Change sign-in name to $newUpn")) {
        try {
            if (Get-ADUser -Filter "UserPrincipalName -eq '$($newUpn.Replace("'", "''"))'") { 'Skipped: name already in use' }
            else {
                Set-ADUser -Identity $user.DistinguishedName -UserPrincipalName $newUpn
                'Changed'
            }
        }
        catch { "Failed: $($_.Exception.Message)" }
    }
    else { 'Not changed' }

    [pscustomobject]@{ OldUpn = $oldUpn; NewUpn = $newUpn; Result = $result }
}
