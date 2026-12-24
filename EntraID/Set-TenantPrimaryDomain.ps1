#Requires -Version 7.4
#Requires -Modules Microsoft.Graph.Authentication, Microsoft.Graph.Users, Microsoft.Graph.Identity.DirectoryManagement, ExchangeOnlineManagement
<#
.SYNOPSIS
    Moves everyone in a Microsoft 365 tenant to one main domain and keeps their old addresses as aliases.
.DESCRIPTION
    A company that grows by acquisition often ends up with people signing in under many
    different domains in one tenant, with a pile of aliases behind each account. This script
    cleans that up. For each cloud-only user it:

      1. Searches the sign-in name (UPN) and every alias, and picks the right address to keep.
      2. Makes that the primary email address, and keeps every other address as an alias.
      3. Changes the sign-in name to match.

    It picks the address in this order: the name map, an address the person already has on the
    main domain, their current email name, then their sign-in name.

    Before changing anything, it checks every new address against the whole tenant. If two people
    would end up with the same address, neither is changed and both are reported. Anyone with
    several main-domain addresses and no clear match is reported for review too.

    Every run writes a CSV with the old and new values. Use that file with -RestoreFrom to undo a run.

    Skipped and reported: accounts that sync from Active Directory (use Set-ADUserUpnDomain.ps1
    for those), and the account running the script.
.PARAMETER PrimaryDomain
    The domain everyone should end up on.
.PARAMETER OldDomain
    The domains to move people away from. Leave it out to use every other verified domain,
    apart from onmicrosoft.com.
.PARAMETER NameMapPath
    Optional CSV that settles clashes and reviews. Columns: OldUpn, NewName.
    Example row: sam.lee@north-clinic.example, sam.lee2
.PARAMETER ReportPath
    Where to save the CSV report.
.PARAMETER RestoreFrom
    A report from an earlier run. Puts back the old sign-in names and addresses.
.EXAMPLE
    .\Set-TenantPrimaryDomain.ps1 -PrimaryDomain main-company.com -WhatIf

    Changes nothing, and writes the full plan to a CSV for review.
.EXAMPLE
    .\Set-TenantPrimaryDomain.ps1 -PrimaryDomain main-company.com -OldDomain north-clinic.example -NameMapPath .\clashes.csv

    Moves one acquired company at a time.
.EXAMPLE
    .\Set-TenantPrimaryDomain.ps1 -RestoreFrom .\domain-report.csv
#>
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Move')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Move')][string]$PrimaryDomain,
    [Parameter(ParameterSetName = 'Move')][string[]]$OldDomain,
    [Parameter(ParameterSetName = 'Move')][string]$NameMapPath,
    [Parameter(Mandatory, ParameterSetName = 'Restore')][string]$RestoreFrom,
    [string]$ReportPath = ".\domain-report-$(Get-Date -Format 'yyyyMMdd-HHmmss').csv"
)
$ErrorActionPreference = 'Stop'

Connect-MgGraph -Scopes 'User.ReadWrite.All', 'Domain.Read.All' -NoWelcome
Connect-ExchangeOnline -ShowBanner:$false

#region Undo an earlier run
if ($RestoreFrom) {
    foreach ($row in Import-Csv $RestoreFrom | Where-Object Result -match '^(Changed|Failed)') {
        $result = if ($PSCmdlet.ShouldProcess($row.NewAddress, "Restore $($row.OldUpn)")) {
            try {
                if ($row.OldAddresses) { Set-Mailbox -Identity $row.Id -EmailAddresses ($row.OldAddresses -split ';') }
                Update-MgUser -UserId $row.Id -UserPrincipalName $row.OldUpn
                'Restored'
            }
            catch { "Failed: $($_.Exception.Message)" }
        }
        else { 'Not changed' }
        [pscustomobject]@{ User = $row.OldUpn; Result = $result }
    }
    return
}
#endregion

#region Check the domains
$verified = (Get-MgDomain -All | Where-Object IsVerified).Id
if ($verified -notcontains $PrimaryDomain) { throw "'$PrimaryDomain' is not verified in this tenant yet." }

if (-not $OldDomain) { $OldDomain = $verified | Where-Object { $_ -ne $PrimaryDomain -and $_ -notlike '*.onmicrosoft.com' } }
$OldDomain = @($OldDomain | Where-Object { $_ -ne $PrimaryDomain })
if (-not $OldDomain) { throw 'There are no other domains to move people from.' }
#endregion

# Picks the one address a person should keep, from their sign-in name and all of their aliases.
function Get-MainAddress($Upn, $Primary, $Addresses) {
    if ($nameMap.ContainsKey($Upn)) { return "$($nameMap[$Upn])@$PrimaryDomain" }

    $preferred = @($Primary, $Upn | Where-Object { $_ } | ForEach-Object { "$(($_ -split '@')[0])@$PrimaryDomain" })
    $onMainDomain = @($Addresses -match '^smtp:' -replace '^smtp:' | Where-Object { $_ -like "*@$PrimaryDomain" })

    foreach ($address in $preferred) {
        if ($onMainDomain -contains $address) { return $address }
    }
    if ($onMainDomain.Count -eq 1) { return $onMainDomain[0] }
    if ($onMainDomain.Count -eq 0) { return $preferred[0] }
    # Several main-domain addresses and no clear match: return nothing, so a person decides.
}

#region Read the tenant
$nameMap = @{}
if ($NameMapPath) { Import-Csv $NameMapPath | ForEach-Object { $nameMap[$_.OldUpn] = $_.NewName } }

$users = Get-MgUser -All -Property id, userPrincipalName, userType, onPremisesSyncEnabled
$mailboxes = @{}
Get-EXOMailbox -ResultSize Unlimited -Properties EmailAddresses, ExternalDirectoryObjectId |
    ForEach-Object { $mailboxes[$_.ExternalDirectoryObjectId] = $_ }

# Who owns each address today, including groups, contacts and sign-in names.
$owner = @{}
foreach ($recipient in Get-Recipient -ResultSize Unlimited) {
    foreach ($address in $recipient.EmailAddresses -match '^smtp:') {
        $owner[($address -replace '^smtp:')] = $recipient.ExternalDirectoryObjectId
    }
}
foreach ($user in $users) { $owner[$user.UserPrincipalName] = $user.Id }

$runningAs = (Get-MgContext).Account
#endregion

#region Plan every change before making any
$plan = foreach ($user in $users | Where-Object UserType -ne 'Guest') {
    $upn = $user.UserPrincipalName
    $mailbox = $mailboxes[$user.Id]
    $oldPrimary = if ($mailbox) { @($mailbox.EmailAddresses -cmatch '^SMTP:')[0] -replace '^SMTP:' }

    # Leave people alone if both their sign-in name and their email are already right.
    if ($OldDomain -notcontains ($upn -split '@')[1] -and $OldDomain -notcontains ("$oldPrimary" -split '@')[1]) { continue }

    $newAddress = Get-MainAddress -Upn $upn -Primary $oldPrimary -Addresses $mailbox.EmailAddresses

    [pscustomobject]@{
        Id           = $user.Id
        OldUpn       = $upn
        OldPrimary   = $oldPrimary
        NewAddress   = $newAddress
        OldAddresses = $mailbox.EmailAddresses -join ';'
        Result       = if ($user.OnPremisesSyncEnabled) { 'Skipped: change it in Active Directory' }
            elseif ($upn -eq $runningAs) { 'Skipped: this is the account running the script' }
            elseif (-not $newAddress) { 'Review: has several main-domain addresses' }
            else { 'Ready' }
    }
}

# Two people from different companies can share a name, so look for clashes in the plan and the tenant.
$claims = @{}
foreach ($item in $plan | Where-Object NewAddress) { $claims[$item.NewAddress] += 1 }

foreach ($item in $plan | Where-Object Result -eq 'Ready') {
    $address = $item.NewAddress
    if ($claims[$address] -gt 1 -or ($owner.ContainsKey($address) -and $owner[$address] -ne $item.Id)) {
        $item.Result = "Clash: more than one owner for $address"
    }
}
#endregion

#region Make the changes
foreach ($item in $plan | Where-Object Result -eq 'Ready') {
    if (-not $PSCmdlet.ShouldProcess($item.OldUpn, "Move to $($item.NewAddress) and keep old addresses as aliases")) {
        $item.Result = 'Planned'
        continue
    }
    try {
        if ($item.OldPrimary) {
            # Capital SMTP marks the primary address. Lowercase smtp marks an alias.
            $aliases = @($item.OldAddresses -split ';' -creplace '^SMTP:', 'smtp:') + "smtp:$($item.OldUpn)" |
                Where-Object { $_ -ne "smtp:$($item.NewAddress)" } | Select-Object -Unique -CaseInsensitive
            Set-Mailbox -Identity $item.Id -EmailAddresses (@("SMTP:$($item.NewAddress)") + $aliases)
        }
        Update-MgUser -UserId $item.Id -UserPrincipalName $item.NewAddress
        $item.Result = 'Changed'
    }
    catch { $item.Result = "Failed: $($_.Exception.Message)" }
}
#endregion

# The report is written even with -WhatIf, so the plan can be reviewed first.
$plan | Export-Csv -Path $ReportPath -WhatIf:$false
$plan | Select-Object OldUpn, OldPrimary, NewAddress, Result
Write-Verbose "Report saved to $ReportPath"
