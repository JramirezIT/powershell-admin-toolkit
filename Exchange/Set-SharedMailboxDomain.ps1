#Requires -Modules ExchangeOnlineManagement
<#
.SYNOPSIS
    Moves shared mailboxes to a new primary email domain and keeps the old
    addresses as aliases.
.DESCRIPTION
    Built for rebrands and tenant consolidations. Every existing address is
    kept, so mail sent to an old address still arrives.
.EXAMPLE
    .\Set-SharedMailboxDomain.ps1 -OldDomain contoso.onmicrosoft.com -NewDomain example.com -WhatIf
.EXAMPLE
    .\Set-SharedMailboxDomain.ps1 -OldDomain contoso.com -NewDomain example.com -AliasDomain example.net -Exclude support@contoso.com
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)][string]$OldDomain,
    [Parameter(Mandatory)][string]$NewDomain,
    [string[]]$AliasDomain = @(),
    [string[]]$Exclude = @()
)
$ErrorActionPreference = 'Stop'

Connect-ExchangeOnline -ShowBanner:$false

foreach ($mailbox in Get-Mailbox -RecipientTypeDetails SharedMailbox -ResultSize Unlimited) {
    $oldPrimary = [string]$mailbox.PrimarySmtpAddress
    $localPart, $domain = $oldPrimary -split '@', 2

    if ($domain -ne $OldDomain) { continue }
    if ($Exclude -contains $oldPrimary) {
        [pscustomobject]@{ Mailbox = $oldPrimary; NewPrimary = ''; Result = 'Excluded' }
        continue
    }

    $newPrimary = "$localPart@$NewDomain"

    # Uppercase SMTP: marks the primary address. Lowercase smtp: marks an alias.
    $aliases = @($mailbox.EmailAddresses | ForEach-Object { [string]$_ -creplace '^SMTP:', 'smtp:' })
    $aliases += $AliasDomain | ForEach-Object { "smtp:$localPart@$_" }
    $addresses = @("SMTP:$newPrimary") + @($aliases |
            Where-Object { $_ -ne "smtp:$newPrimary" } | Sort-Object -Unique)

    $result = if ($PSCmdlet.ShouldProcess($oldPrimary, "Change primary address to $newPrimary")) {
        try {
            Set-Mailbox -Identity $mailbox.ExchangeGuid.ToString() -EmailAddresses $addresses
            'Updated'
        }
        catch { "Failed: $($_.Exception.Message)" }
    }
    else { 'Not changed' }

    [pscustomobject]@{ Mailbox = $oldPrimary; NewPrimary = $newPrimary; Result = $result }
}
