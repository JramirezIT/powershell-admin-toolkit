#Requires -Modules Microsoft.Graph.Users, Microsoft.Graph.Groups
<#
.SYNOPSIS
    Copies one user's Entra ID group memberships to another user.
.DESCRIPTION
    Useful when a new hire needs the same access as a teammate. Groups that
    Microsoft Graph cannot edit directly are skipped and reported: dynamic
    groups, groups synced from on-premises AD, distribution lists and
    mail-enabled security groups.
.EXAMPLE
    .\Copy-EntraGroupMembership.ps1 -SourceUser alex@example.com -TargetUser sam@example.com -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$SourceUser,
    [Parameter(Mandatory)][string]$TargetUser
)
$ErrorActionPreference = 'Stop'

Connect-MgGraph -Scopes 'User.Read.All', 'GroupMember.ReadWrite.All' -NoWelcome

$source = Get-MgUser -UserId $SourceUser
$target = Get-MgUser -UserId $TargetUser
$targetGroupIds = @(Get-MgUserMemberOfAsGroup -UserId $target.Id -All).Id
$properties = 'id', 'displayName', 'groupTypes', 'mailEnabled', 'onPremisesSyncEnabled'

foreach ($group in Get-MgUserMemberOfAsGroup -UserId $source.Id -All -Property $properties) {
    $isMicrosoft365 = $group.GroupTypes -contains 'Unified'

    $result = if ($targetGroupIds -contains $group.Id) { 'Already a member' }
        elseif ($group.GroupTypes -contains 'DynamicMembership') { 'Skipped: dynamic group' }
        elseif ($group.OnPremisesSyncEnabled) { 'Skipped: change it in on-premises AD' }
        elseif ($group.MailEnabled -and -not $isMicrosoft365) { 'Skipped: change it in Exchange' }
        elseif ($PSCmdlet.ShouldProcess($TargetUser, "Add to '$($group.DisplayName)'")) {
            try {
                New-MgGroupMember -GroupId $group.Id -DirectoryObjectId $target.Id
                'Added'
            }
            catch { "Failed: $($_.Exception.Message)" }
        }
        else { 'Not changed' }

    [pscustomobject]@{ Group = $group.DisplayName; Result = $result }
}
