# PowerShell admin toolkit

PowerShell scripts for everyday Microsoft 365, Entra ID and Active Directory work. They are cleaned-up, general versions of scripts I have used as a systems engineer. Every name, domain and ID here is a placeholder.

## Scripts

| Script | What it does |
|---|---|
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
- **No secrets.** Sign-in is interactive through Microsoft Graph or Exchange Online.

## Example

```powershell
.\EntraID\Copy-EntraGroupMembership.ps1 -SourceUser alex@example.com -TargetUser sam@example.com -WhatIf
```

Each script has built-in help: `Get-Help .\EntraID\Copy-EntraGroupMembership.ps1 -Full`

## Requirements

- PowerShell 7, or Windows PowerShell 5.1
- `Microsoft.Graph` for the Entra ID scripts
- `ExchangeOnlineManagement` for the Exchange script
- RSAT Active Directory module for the AD scripts

Test in a lab or with `-WhatIf` before using these in production.

## License

MIT
