#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Copies the members of one Active Directory group into another.
.EXAMPLE
    .\Copy-ADGroupMember.ps1 -SourceGroup 'SEC-Finance' -TargetGroup 'SEC-Finance-Reports' -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$SourceGroup,
    [Parameter(Mandatory)][string]$TargetGroup
)
$ErrorActionPreference = 'Stop'

$existing = @(Get-ADGroupMember -Identity $TargetGroup).DistinguishedName

foreach ($member in Get-ADGroupMember -Identity $SourceGroup) {
    $result = if ($existing -contains $member.DistinguishedName) { 'Already a member' }
        elseif ($PSCmdlet.ShouldProcess($member.Name, "Add to '$TargetGroup'")) {
            try {
                Add-ADGroupMember -Identity $TargetGroup -Members $member.DistinguishedName
                'Added'
            }
            catch { "Failed: $($_.Exception.Message)" }
        }
        else { 'Not changed' }

    [pscustomobject]@{ Member = $member.Name; Result = $result }
}
