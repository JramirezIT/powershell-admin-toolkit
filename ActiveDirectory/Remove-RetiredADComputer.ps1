#Requires -Modules ActiveDirectory
<#
.SYNOPSIS
    Removes retired computers from Active Directory, using a CSV list.
.DESCRIPTION
    Reads a CSV with a Name column. A computer that has signed in recently is
    skipped, so a typo in the list cannot remove a machine still in use. One
    with no sign-in date is skipped too, since it may be newly added.
    Windows asks for confirmation before each removal unless -Confirm:$false
    is given.
.EXAMPLE
    .\Remove-RetiredADComputer.ps1 -CsvPath .\retired.csv -WhatIf
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)][string]$CsvPath,
    [ValidateRange(15, 3650)][int]$InactiveDays = 60
)
$ErrorActionPreference = 'Stop'
$cutoff = (Get-Date).AddDays(-$InactiveDays)

foreach ($name in (Import-Csv $CsvPath).Name) {
    $result = try {
        $computer = Get-ADComputer -Filter "Name -eq '$name'" -Properties LastLogonDate
        if (-not $computer) { 'Not found' }
        elseif (-not $computer.LastLogonDate) { 'Skipped: no sign-in date on record' }
        elseif ($computer.LastLogonDate -gt $cutoff) { "Skipped: last seen $($computer.LastLogonDate.ToString('yyyy-MM-dd'))" }
        elseif ($PSCmdlet.ShouldProcess($name, 'Remove from Active Directory')) {
            # Remove-ADObject also handles computers with child objects,
            # such as BitLocker recovery keys.
            Remove-ADObject -Identity $computer.DistinguishedName -Recursive -Confirm:$false
            'Removed'
        }
        else { 'Not changed' }
    }
    catch { "Failed: $($_.Exception.Message)" }

    [pscustomobject]@{ Computer = $name; Result = $result }
}
