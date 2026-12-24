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

Describe 'Set-EntraUserUpnDomain' {
    BeforeAll {
        function Connect-MgGraph { param($Scopes, [switch]$NoWelcome) }
        function Get-MgContext { [pscustomobject]@{ Account = 'admin@old.example' } }
        function Get-MgDomain { param($DomainId) [pscustomobject]@{ IsVerified = $DomainId -eq 'new.example' } }
        function Get-MgUser {
            param($Filter, $ConsistencyLevel, $CountVariable, $Property, [switch]$All)
            [pscustomobject]@{ Id = 1; UserPrincipalName = 'alex@old.example'; OnPremisesSyncEnabled = $null }
            [pscustomobject]@{ Id = 2; UserPrincipalName = 'synced@old.example'; OnPremisesSyncEnabled = $true }
            [pscustomobject]@{ Id = 3; UserPrincipalName = 'admin@old.example'; OnPremisesSyncEnabled = $null }
        }
        function Update-MgUser { param($UserId, $UserPrincipalName) }
        Mock Update-MgUser { }
        $script = Get-Script 'EntraID/Set-EntraUserUpnDomain.ps1'
    }

    It 'skips synced users and the account running it' {
        $result = & $script -OldDomain old.example -NewDomain new.example
        $result.Result | Should -Be 'Changed', 'Skipped: change it in Active Directory', 'Skipped: this is the account running the script'
        Should -Invoke Update-MgUser -Times 1 -Exactly -ParameterFilter { $UserPrincipalName -eq 'alex@new.example' }
    }
    It 'stops if the new domain is not verified' {
        { & $script -OldDomain old.example -NewDomain missing.example } | Should -Throw '*not verified*'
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
