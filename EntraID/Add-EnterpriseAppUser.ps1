#Requires -Modules Microsoft.Graph.Users, Microsoft.Graph.Applications
<#
.SYNOPSIS
    Assigns a list of users to an Entra ID enterprise application.
.DESCRIPTION
    Reads users from a CSV with a UserPrincipalName column and gives each one
    an app role. Users who already have the role are left alone.
.EXAMPLE
    .\Add-EnterpriseAppUser.ps1 -AppName 'Example App' -CsvPath .\users.csv -WhatIf
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$AppName,
    [Parameter(Mandatory)][string]$CsvPath,
    [string]$RoleName = 'User'
)
$ErrorActionPreference = 'Stop'

Connect-MgGraph -Scopes 'User.Read.All', 'Application.Read.All', 'AppRoleAssignment.ReadWrite.All' -NoWelcome

$filterName = $AppName.Replace("'", "''")
$app = @(Get-MgServicePrincipal -Filter "displayName eq '$filterName'")
if ($app.Count -ne 1) { throw "Expected one app named '$AppName' but found $($app.Count)." }

$role = @($app[0].AppRoles | Where-Object { $_.DisplayName -eq $RoleName -and $_.IsEnabled })
if ($role.Count -ne 1) { throw "Expected one enabled role named '$RoleName' but found $($role.Count)." }

$assigned = Get-MgServicePrincipalAppRoleAssignedTo -ServicePrincipalId $app[0].Id -All |
    Where-Object AppRoleId -eq $role[0].Id

foreach ($upn in (Import-Csv $CsvPath).UserPrincipalName) {
    $result = try {
        $user = Get-MgUser -UserId $upn
        if ($assigned.PrincipalId -contains $user.Id) { 'Already assigned' }
        elseif ($PSCmdlet.ShouldProcess($upn, "Assign to '$AppName' as '$RoleName'")) {
            $null = New-MgServicePrincipalAppRoleAssignedTo -ServicePrincipalId $app[0].Id `
                -PrincipalId $user.Id -ResourceId $app[0].Id -AppRoleId $role[0].Id
            'Assigned'
        }
        else { 'Not changed' }
    }
    catch { "Failed: $($_.Exception.Message)" }

    [pscustomobject]@{ User = $upn; Result = $result }
}
