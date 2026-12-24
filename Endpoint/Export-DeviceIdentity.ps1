<#
.SYNOPSIS
    Exports a PC's hardware ID, serial number, model and maker to a CSV.
.DESCRIPTION
    Run it on each PC with the same -Path, such as a file share, to build one
    inventory file.
.EXAMPLE
    .\Export-DeviceIdentity.ps1 -Path \\server\inventory\devices.csv
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Path)
$ErrorActionPreference = 'Stop'

# Windows PowerShell 5.1 writes a type header unless told not to. PowerShell 7 never does.
$csvOptions = @{ Path = $Path; Append = $true }
if ($PSVersionTable.PSVersion.Major -lt 6) { $csvOptions.NoTypeInformation = $true }

$product = Get-CimInstance -ClassName Win32_ComputerSystemProduct

[pscustomobject]@{
    ComputerName = $env:COMPUTERNAME
    UUID         = $product.UUID
    SerialNumber = $product.IdentifyingNumber
    Model        = $product.Name
    Vendor       = $product.Vendor
    Collected    = Get-Date -Format 'yyyy-MM-dd HH:mm'
} | Export-Csv @csvOptions
