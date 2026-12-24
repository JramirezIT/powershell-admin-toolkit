# PowerShell admin toolkit

[![Tests](https://github.com/JramirezIT/powershell-admin-toolkit/actions/workflows/tests.yml/badge.svg)](https://github.com/JramirezIT/powershell-admin-toolkit/actions/workflows/tests.yml)

PowerShell scripts for everyday Microsoft 365, Entra ID and Active Directory work. They are cleaned-up, general versions of scripts I have used as a systems engineer. Every name, domain and ID here is a placeholder.

## Scripts

| Script | What it does |
|---|---|
| [`Set-TenantPrimaryDomain`](EntraID/Set-TenantPrimaryDomain.ps1) | Moves a whole Microsoft 365 tenant from many domains to one, and keeps old addresses as aliases |
| [`Register-AutopilotDevice`](Endpoint/Register-AutopilotDevice.ps1) | Registers one PC or a whole list with Windows Autopilot, and waits for the result |
| [`Set-ADUserUpnDomain`](ActiveDirectory/Set-ADUserUpnDomain.ps1) | Moves every AD user's sign-in name to a new company domain |
| [`Copy-EntraGroupMembership`](EntraID/Copy-EntraGroupMembership.ps1) | Gives a new hire the same Entra ID groups as a teammate |
| [`Add-EnterpriseAppUser`](EntraID/Add-EnterpriseAppUser.ps1) | Assigns a CSV list of users to an enterprise app |
| [`Remove-RetiredADComputer`](ActiveDirectory/Remove-RetiredADComputer.ps1) | Removes retired PCs from AD and skips any seen recently |
| [`Copy-ADGroupMember`](ActiveDirectory/Copy-ADGroupMember.ps1) | Copies members from one AD group to another |
| [`Set-SharedMailboxDomain`](Exchange/Set-SharedMailboxDomain.ps1) | Moves shared mailboxes to a new email domain and keeps the old addresses working |
| [`Export-DeviceIdentity`](Endpoint/Export-DeviceIdentity.ps1) | Collects hardware ID, serial number and model into one CSV |

## How they are built

- **Preview first.** Every script that changes something supports `-WhatIf`.
- **Safe to run twice.** Work that is already done is reported and skipped.
- **One result per item.** Output is objects, so you can pipe it to `Export-Csv` and keep a record.
- **Tested on every change.** GitHub runs the [tests](tests/Toolkit.Tests.ps1) and a code quality check each time.
- **No secrets.** Sign-in is interactive through Microsoft Graph or Exchange Online.

## Example

```powershell
.\EntraID\Copy-EntraGroupMembership.ps1 -SourceUser alex@example.com -TargetUser sam@example.com -WhatIf
```

Each script has built-in help: `Get-Help .\EntraID\Copy-EntraGroupMembership.ps1 -Full`

## Requirements

- PowerShell 7, or Windows PowerShell 5.1 for everything except `Set-TenantPrimaryDomain`
- `Microsoft.Graph` for the Entra ID and Autopilot scripts
- `ExchangeOnlineManagement` for the Exchange script and `Set-TenantPrimaryDomain`
- RSAT Active Directory module for the AD scripts

Test in a lab or with `-WhatIf` before using these in production.

## License

MIT
