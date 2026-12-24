#Requires -Modules Microsoft.Graph.Authentication
<#
.SYNOPSIS
    Registers Windows PCs with Autopilot, so Intune sets them up at the next reset or first start.
.DESCRIPTION
    Registers the PC it runs on, or a whole list from a CSV. It waits for Intune to finish each
    import and reports the result, so a failed PC is not missed.

    Sign in yourself, or use an app registration with a certificate to run it unattended, such as
    from a deployment tool. There is no client secret to leak from a script or a log.
.PARAMETER CsvPath
    A CSV with the columns SerialNumber and HardwareHash. Leave it out to register this PC,
    which needs an administrator prompt.
.PARAMETER GroupTag
    Optional Autopilot group tag, used to give different teams different setups.
.EXAMPLE
    .\Register-AutopilotDevice.ps1 -GroupTag Sales

    Registers this PC.
.EXAMPLE
    .\Register-AutopilotDevice.ps1 -CsvPath .\new-laptops.csv -GroupTag Sales -WhatIf
.EXAMPLE
    .\Register-AutopilotDevice.ps1 -TenantId $tenant -ClientId $app -CertificateThumbprint $thumbprint

    Registers this PC unattended.
.NOTES
    Does a similar job to David Brook's unattended enrollment script, which I adapted at work:
    https://euc365.com/post/enrol-devices-to-autopilot-unattended/
#>
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Interactive')]
param(
    [string]$CsvPath,
    [string]$GroupTag,
    [int]$TimeoutMinutes = 15,
    [int]$PollSeconds = 10,
    [Parameter(Mandatory, ParameterSetName = 'Unattended')][string]$TenantId,
    [Parameter(Mandatory, ParameterSetName = 'Unattended')][string]$ClientId,
    [Parameter(Mandatory, ParameterSetName = 'Unattended')][string]$CertificateThumbprint
)
$ErrorActionPreference = 'Stop'
$uri = 'https://graph.microsoft.com/v1.0/deviceManagement/importedWindowsAutopilotDeviceIdentities'

if ($CsvPath) { $devices = @(Import-Csv $CsvPath) }
else {
    $detail = Get-CimInstance -Namespace root/cimv2/mdm/dmmap -ClassName MDM_DevDetail_Ext01 -Filter "InstanceID='Ext' AND ParentID='./DevDetail'"
    $devices = @([pscustomobject]@{
            SerialNumber = (Get-CimInstance -ClassName Win32_BIOS).SerialNumber
            HardwareHash = $detail.DeviceHardwareData
        })
}

if ($PSCmdlet.ParameterSetName -eq 'Unattended') {
    Connect-MgGraph -TenantId $TenantId -ClientId $ClientId -CertificateThumbprint $CertificateThumbprint -NoWelcome
}
else { Connect-MgGraph -Scopes 'DeviceManagementServiceConfig.ReadWrite.All' -NoWelcome }

# Send every PC first, then wait for them together.
$sent = foreach ($device in $devices) {
    $import = $null
    $result = if (-not $device.HardwareHash) { 'Failed: no hardware hash' }
        elseif ($PSCmdlet.ShouldProcess($device.SerialNumber, 'Register with Autopilot')) {
            try {
                $body = @{ serialNumber = $device.SerialNumber; hardwareIdentifier = $device.HardwareHash }
                if ($GroupTag) { $body.groupTag = $GroupTag }
                $import = Invoke-MgGraphRequest -Method POST -Uri $uri -Body ($body | ConvertTo-Json) -ContentType 'application/json'
                'Waiting'
            }
            catch { "Failed: $($_.Exception.Message)" }
        }
        else { 'Not changed' }
    [pscustomobject]@{ SerialNumber = $device.SerialNumber; ImportId = $import.id; Result = $result }
}

$deadline = (Get-Date).AddMinutes($TimeoutMinutes)
while (($waiting = @($sent | Where-Object Result -eq 'Waiting')) -and (Get-Date) -lt $deadline) {
    Start-Sleep -Seconds $PollSeconds
    foreach ($item in $waiting) {
        try {
            $state = (Invoke-MgGraphRequest -Method GET -Uri "$uri/$($item.ImportId)").state
            if ($state.deviceImportStatus -eq 'complete') { $item.Result = 'Registered' }
            elseif ($state.deviceImportStatus -eq 'error') { $item.Result = "Failed: $($state.deviceErrorName) ($($state.deviceErrorCode))" }
        }
        catch { Write-Verbose "Will check $($item.SerialNumber) again: $($_.Exception.Message)" }
    }
}
$sent | Where-Object Result -eq 'Waiting' | ForEach-Object { $_.Result = "Still importing after $TimeoutMinutes minutes" }

$sent | Select-Object SerialNumber, Result
