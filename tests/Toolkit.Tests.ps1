# These tests use stand-in commands, so they never touch a real directory or tenant.
BeforeDiscovery {
    $scripts = Get-ChildItem "$PSScriptRoot/.." -Recurse -Filter *.ps1 | Where-Object Name -notlike '*.Tests.ps1' |
        ForEach-Object { @{ Name = $_.BaseName; Path = $_.FullName } }
}

BeforeAll {
    # Loads a script without its #Requires line, so the real modules aren't needed.
    function Get-Script($Path) {
        [scriptblock]::Create(((Get-Content "$PSScriptRoot/../$Path" -Raw) -replace '(?m)^#Requires.*$'))
    }
}

Describe '<Name>' -ForEach $scripts {
    It 'has no syntax errors' {
        $errors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
    }
    It 'has built-in help with an example' {
        Get-Content $Path -Raw | Should -Match '(?s)\.SYNOPSIS.+\.EXAMPLE'
    }
}

Describe 'Set-ADUserUpnDomain' {
    BeforeAll {
        function Get-ADForest { [pscustomobject]@{ UPNSuffixes = @('new.example'); Domains = @('corp.example') } }
        function Get-ADUser { param($Filter, $SearchBase) }
        function Set-ADUser { param($Identity, $UserPrincipalName) }
        $script = Get-Script 'ActiveDirectory/Set-ADUserUpnDomain.ps1'
        $domains = @{ OldDomain = 'old.example'; NewDomain = 'new.example' }

        Mock Get-ADUser {
            'alex', "pat.o'neil", 'taken' | ForEach-Object {
                [pscustomobject]@{ UserPrincipalName = "$_@old.example"; DistinguishedName = "CN=$_" }
            }
        }
        Mock Get-ADUser { } -ParameterFilter { $Filter -like '*-eq*' }
        Mock Get-ADUser { 'someone else' } -ParameterFilter { $Filter -like "*-eq 'taken@*" }
        Mock Set-ADUser { }
    }

    It 'changes only the domain, and skips names already in use' {
        $result = & $script @domains
        $result.NewUpn | Should -Be 'alex@new.example', "pat.o'neil@new.example", 'taken@new.example'
        $result.Result | Should -Be 'Changed', 'Changed', 'Skipped: name already in use'
        Should -Invoke Set-ADUser -Times 2 -Exactly
    }
    It 'changes nothing with -WhatIf' {
        (& $script @domains -WhatIf).Result | Should -Be 'Not changed', 'Not changed', 'Not changed'
        Should -Invoke Set-ADUser -Times 0 -Exactly
    }
    It 'stops if the new domain is not set up' {
        { & $script -OldDomain old.example -NewDomain missing.example } | Should -Throw '*not a UPN suffix*'
    }
}

Describe 'Set-TenantPrimaryDomain' {
    BeforeAll {
        function Connect-MgGraph { param($Scopes, [switch]$NoWelcome) }
        function Connect-ExchangeOnline { param([switch]$ShowBanner) }
        function Get-MgContext { [pscustomobject]@{ Account = 'admin@north.example' } }
        function Get-MgDomain {
            param([switch]$All)
            'main.example', 'north.example', 'south.example', 'corp.onmicrosoft.com' |
                ForEach-Object { [pscustomobject]@{ Id = $_; IsVerified = $true } }
        }
        function Get-MgUser { param([switch]$All, $Property) $people }
        function Get-EXOMailbox {
            param($ResultSize, $Properties)
            $people | Where-Object Mail | ForEach-Object {
                [pscustomobject]@{ ExternalDirectoryObjectId = $_.Id; EmailAddresses = $_.Mail }
            }
        }
        function Get-Recipient {
            param($ResultSize)
            Get-EXOMailbox
            [pscustomobject]@{ ExternalDirectoryObjectId = 'group'; EmailAddresses = @('SMTP:billing@main.example') }
        }
        function Set-Mailbox { param($Identity, $EmailAddresses) }
        function Update-MgUser { param($UserId, $UserPrincipalName) }
        function New-Person($Id, $Upn, $Mail, $Synced) {
            [pscustomobject]@{ Id = $Id; UserPrincipalName = $Upn; UserType = 'Member'; OnPremisesSyncEnabled = $Synced; Mail = $Mail }
        }
        $people = @(
            New-Person 'alex' 'alex@north.example' @('SMTP:alex.r@south.example', 'smtp:old@south.example', 'SIP:alex@north.example')
            New-Person 'kim' 'Kim@north.example' @('SMTP:kim@north.example')
            New-Person 'pat' 'pj@north.example' @('SMTP:pj@north.example', 'smtp:pat.jones@main.example')
            New-Person 'lee' 'lee@north.example' @('SMTP:lee@north.example', 'smtp:l1@main.example', 'smtp:l2@main.example')
            New-Person 'done' 'done@main.example' @('SMTP:done@main.example')
            New-Person 'sam1' 'sam@north.example' @('SMTP:sam@north.example')
            New-Person 'sam2' 'sam@south.example' @('SMTP:sam@south.example')
            New-Person 'bill' 'billing@south.example' @('SMTP:billing@south.example')
            New-Person 'sync' 'synced@north.example' @('SMTP:synced@north.example') $true
            New-Person 'admin' 'admin@north.example'
        )
        $script = Get-Script 'EntraID/Set-TenantPrimaryDomain.ps1'
        $report = Join-Path $TestDrive 'report.csv'
        Mock Set-Mailbox { }
        Mock Update-MgUser { }
    }

    It 'moves people from every old domain and leaves the rest alone' {
        $result = & $script -PrimaryDomain main.example -ReportPath $report
        $byUser = @{}; $result | ForEach-Object { $byUser[$_.OldUpn] = $_.Result }
        $byUser['alex@north.example'] | Should -Be 'Changed'
        $byUser['synced@north.example'] | Should -Be 'Skipped: change it in Active Directory'
        $byUser['admin@north.example'] | Should -Be 'Skipped: this is the account running the script'
        $byUser.Keys | Should -Not -Contain 'done@main.example'
        Should -Invoke Update-MgUser -Times 3 -Exactly
        Should -Invoke Update-MgUser -Times 1 -Exactly -ParameterFilter { $UserId -eq 'alex' -and $UserPrincipalName -eq 'alex.r@main.example' }
    }
    It 'picks an address the person already has on the main domain' {
        $null = & $script -PrimaryDomain main.example -ReportPath $report
        Should -Invoke Set-Mailbox -Times 1 -Exactly -ParameterFilter {
            $Identity -eq 'pat' -and ($EmailAddresses -join ' ') -ceq 'SMTP:pat.jones@main.example smtp:pj@north.example'
        }
    }
    It 'asks for a review when there is no clear address to pick' {
        $result = & $script -PrimaryDomain main.example -ReportPath $report
        ($result | Where-Object Result -like 'Review*').OldUpn | Should -Be 'lee@north.example'
    }
    It 'keeps every old address as an alias' {
        $null = & $script -PrimaryDomain main.example -ReportPath $report
        Should -Invoke Set-Mailbox -Times 1 -Exactly -ParameterFilter {
            $Identity -eq 'alex' -and ($EmailAddresses -join ' ') -ceq 'SMTP:alex.r@main.example smtp:alex.r@south.example smtp:old@south.example SIP:alex@north.example smtp:alex@north.example'
        }
    }
    It 'changes nobody when two people, or a group, want the same address' {
        $result = & $script -PrimaryDomain main.example -ReportPath $report
        ($result | Where-Object Result -like 'Clash*').OldUpn | Should -Be 'sam@north.example', 'sam@south.example', 'billing@south.example'
    }
    It 'uses the name map to settle a clash' {
        'OldUpn,NewName', 'sam@south.example,sam2' | Set-Content "$TestDrive/map.csv"
        $null = & $script -PrimaryDomain main.example -NameMapPath "$TestDrive/map.csv" -ReportPath $report
        Should -Invoke Update-MgUser -Times 1 -Exactly -ParameterFilter { $UserPrincipalName -eq 'sam@main.example' }
        Should -Invoke Update-MgUser -Times 1 -Exactly -ParameterFilter { $UserPrincipalName -eq 'sam2@main.example' }
    }
    It 'changes nothing with -WhatIf, but still writes the plan' {
        $null = & $script -PrimaryDomain main.example -ReportPath "$TestDrive/plan.csv" -WhatIf
        Should -Invoke Update-MgUser -Times 0 -Exactly
        Should -Invoke Set-Mailbox -Times 0 -Exactly
        (Import-Csv "$TestDrive/plan.csv" | Where-Object Id -eq 'alex').Result | Should -Be 'Planned'
    }
    It 'can undo a run from its report' {
        $null = & $script -PrimaryDomain main.example -ReportPath $report
        $result = & $script -RestoreFrom $report
        $result.User | Should -Be 'alex@north.example', 'Kim@north.example', 'pj@north.example'
        Should -Invoke Update-MgUser -Times 1 -Exactly -ParameterFilter { $UserPrincipalName -eq 'alex@north.example' }
        Should -Invoke Set-Mailbox -Times 1 -Exactly -ParameterFilter { $EmailAddresses[0] -ceq 'SMTP:alex.r@south.example' }
    }
    It 'stops if the main domain is not verified' {
        { & $script -PrimaryDomain missing.example -ReportPath $report } | Should -Throw '*not verified*'
    }
}

Describe 'Remove-RetiredADComputer' {
    BeforeAll {
        function Get-ADComputer { param($Filter, $Properties) }
        function Remove-ADObject { param($Identity, [switch]$Recursive, [switch]$Confirm) }
        Mock Remove-ADObject { }
        Mock Get-ADComputer {
            $lastSeen = @{ OLD = (Get-Date).AddDays(-200); RECENT = (Get-Date).AddDays(-3); NEW = $null }
            $name = $Filter -replace ".*'(.*)'", '$1'
            if ($lastSeen.ContainsKey($name)) {
                [pscustomobject]@{ DistinguishedName = "CN=$name"; LastLogonDate = $lastSeen[$name] }
            }
        }
        'Name', 'OLD', 'RECENT', 'NEW', 'MISSING' | Set-Content TestDrive:/pcs.csv
    }

    It 'removes only PCs that have been inactive long enough' {
        $result = & (Get-Script 'ActiveDirectory/Remove-RetiredADComputer.ps1') -CsvPath TestDrive:/pcs.csv -Confirm:$false
        $result.Result[0] | Should -Be 'Removed'
        $result.Result[1] | Should -BeLike 'Skipped: last seen*'
        $result.Result[2] | Should -Be 'Skipped: no sign-in date on record'
        $result.Result[3] | Should -Be 'Not found'
        Should -Invoke Remove-ADObject -Times 1 -Exactly -ParameterFilter { $Identity -eq 'CN=OLD' }
    }
}

Describe 'Register-AutopilotDevice' {
    BeforeAll {
        function Connect-MgGraph { param($Scopes, $TenantId, $ClientId, $CertificateThumbprint, [switch]$NoWelcome) }
        function Invoke-MgGraphRequest { param($Method, $Uri, $Body, $ContentType) }
        $script = Get-Script 'Endpoint/Register-AutopilotDevice.ps1'
        'SerialNumber,HardwareHash', 'GOOD,aGFzaA==', 'BAD,aGFzaA==', 'EMPTY,' | Set-Content "$TestDrive/pcs.csv"
        Mock Start-Sleep { }
        Mock Invoke-MgGraphRequest { @{ id = ($Body | ConvertFrom-Json).serialNumber } } -ParameterFilter { $Method -eq 'POST' }
        Mock Invoke-MgGraphRequest {
            if ($Uri -like '*/GOOD') { @{ state = @{ deviceImportStatus = 'complete' } } }
            else { @{ state = @{ deviceImportStatus = 'error'; deviceErrorCode = 806; deviceErrorName = 'ZtdDeviceAlreadyAssigned' } } }
        } -ParameterFilter { $Method -eq 'GET' }
    }

    It 'reports the real result for each PC' {
        $result = & $script -CsvPath "$TestDrive/pcs.csv" -GroupTag Sales
        $result.Result | Should -Be 'Registered', 'Failed: ZtdDeviceAlreadyAssigned (806)', 'Failed: no hardware hash'
        Should -Invoke Invoke-MgGraphRequest -Times 2 -Exactly -ParameterFilter { $Method -eq 'POST' -and $Body -match 'Sales' }
    }
    It 'gives up waiting after the time limit' {
        (& $script -CsvPath "$TestDrive/pcs.csv" -TimeoutMinutes 0).Result[0] | Should -Be 'Still importing after 0 minutes'
    }
    It 'registers nothing with -WhatIf' {
        $null = & $script -CsvPath "$TestDrive/pcs.csv" -WhatIf
        Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly
    }
}
