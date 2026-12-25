BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
    Import-Module (Get-EdtWtTestModulePath) -Force
    $script:m = Get-Module EdtWorktree
    function script:Invoke-Doctor { & $script:m { Test-EdtEnvironment } }
}

AfterAll {
    Exit-EdtWtTestConfig -State $script:TestCfg
}

Describe 'Test-EdtEnvironment (edt doctor)' {
    BeforeEach {
        $script:Root = Join-Path $script:TestCfg.Root ([guid]::NewGuid().ToString('N'))
        $script:R = Join-Path $script:Root 'repos'
        $script:W = Join-Path $script:Root 'wt'
        $script:S = Join-Path $script:Root 'ws'
        New-Item -ItemType Directory -Path $script:R, $script:W, $script:S -Force | Out-Null
        Mock -ModuleName EdtWorktree Find-EdtWtCli { @([pscustomobject]@{ Version = '2024.2'; Path = 'C:\fake\1cedtcli.exe'; Folder = 'C:\fake' }) }
        Mock -ModuleName EdtWorktree Resolve-EdtWtGuiJvm { [pscustomobject]@{ Path = 'C:\jdk\bin\server\jvm.dll'; Reason = 'scan' } }
        Mock -ModuleName EdtWorktree Start-Process { throw 'doctor не запускает процессы' }
        Mock -ModuleName EdtWorktree Save-EdtWtConfig { throw 'doctor не пишет конфиг' }
    }

    function script:Set-DoctorConfig {
        param([hashtable]$Projects = @{}, [hashtable]$Edt = @{}, [hashtable]$Mcp = @{})
        $cfg = [ordered]@{
            version  = 3
            paths    = [ordered]@{ repos_root = $script:R; worktrees_root = $script:W; workspaces_root = $script:S }
            edt      = $Edt
            mcp      = $Mcp
            projects = $Projects
        }
        [IO.File]::WriteAllText($script:TestCfg.Path, ($cfg | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))
    }

    It 'клон на чужой ветке - Fail с командой switch' {
        New-EdtWtTestRepo -Root $script:R -Name 'p' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration' } | Out-Null
        Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'develop'; cf_project = 'src/cf'; extensions = @() } }
        $row = Invoke-Doctor | Where-Object { $_.Name -match 'ветка' -and $_.Status -eq 'Fail' }
        $row.Hint | Should -Match 'switch develop'
    }

    It 'проект без ref_branch и cf_project получает дефолт pre-prod (B13)' {
        New-EdtWtTestRepo -Root $script:R -Name 'p' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration' } | Out-Null
        Set-DoctorConfig -Projects @{ p = @{} }
        $row = Invoke-Doctor | Where-Object { $_.Name -match 'ветка' }
        $row.Status | Should -Be 'Fail'
        $row.Detail | Should -Match 'pre-prod'
        $row.Hint | Should -Match 'switch pre-prod'
    }

    It 'новое расширение - Warn с edt project ext' {
        New-EdtWtTestRepo -Root $script:R -Name 'p' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration'; 'src/cfe_ad' = 'Extension' } | Out-Null
        Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @() } }
        $row = Invoke-Doctor | Where-Object Hint -Match '^edt project ext p$'
        $row.Status | Should -Be 'Warn'
    }

    It 'рабочее расширение отсутствует на диске - Warn с -имя' {
        New-EdtWtTestRepo -Root $script:R -Name 'p' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration' } | Out-Null
        Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @('src/cfe_gone') } }
        $row = Invoke-Doctor | Where-Object Hint -Match '^edt project ext p -cfe_gone$'
        $row.Status | Should -Be 'Warn'
    }

    It 'нет эталона - Warn с edt warmup' {
        New-EdtWtTestRepo -Root $script:R -Name 'p' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration' } | Out-Null
        Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @() } }
        $row = Invoke-Doctor | Where-Object Hint -Eq 'edt warmup p'
        $row.Status | Should -Be 'Warn'
    }

    It 'нет клона - Fail' {
        Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @() } }
        @(Invoke-Doctor | Where-Object { $_.Name -match 'клон' -and $_.Status -eq 'Fail' }).Count | Should -BeGreaterThan 0
    }

    It 'нет проектов - Warn с edt project add' {
        Set-DoctorConfig
        (Invoke-Doctor | Where-Object Hint -Eq 'edt project add').Status | Should -Be 'Warn'
    }

    It 'несуществующий путь paths.* - Fail с edt setup' {
        Set-DoctorConfig
        Remove-Item -LiteralPath $script:W -Force
        $row = Invoke-Doctor | Where-Object { $_.Name -match 'worktrees_root' }
        $row.Status | Should -Be 'Fail'
        $row.Hint | Should -Be 'edt setup'
    }

    It 'EDT не найден - Fail' {
        Mock -ModuleName EdtWorktree Find-EdtWtCli { @() }
        Set-DoctorConfig
        (Invoke-Doctor | Where-Object Name -Match 'EDT$').Status | Should -Be 'Fail'
    }

    It 'JVM none - Warn, иначе Ok с причиной в Detail' {
        Set-DoctorConfig
        $ok = Invoke-Doctor | Where-Object Name -Match 'JVM'
        $ok.Status | Should -Be 'Ok'
        $ok.Detail | Should -Match 'scan'
        $ok.Detail | Should -Match 'jvm\.dll'
        Mock -ModuleName EdtWorktree Resolve-EdtWtGuiJvm { [pscustomobject]@{ Path = $null; Reason = 'none' } }
        (Invoke-Doctor | Where-Object Name -Match 'JVM').Status | Should -Be 'Warn'
    }

    It 'edt.vm_path без jvm.dll - Warn с путём и edt config set' {
        $bad = Join-Path $script:Root 'nojdk'
        Set-DoctorConfig -Edt @{ vm_path = $bad }
        $row = Invoke-Doctor | Where-Object Name -Match 'vm_path'
        $row.Status | Should -Be 'Warn'
        $row.Detail | Should -Match ([regex]::Escape($bad))
        $row.Hint | Should -Match 'edt config set edt\.vm_path'
    }

    It 'повреждённый конфиг - одна строка Fail, без исключения' {
        [IO.File]::WriteAllText($script:TestCfg.Path, '{ not json', [Text.UTF8Encoding]::new($false))
        $rows = @(Invoke-Doctor)
        $rows.Count | Should -Be 1
        $rows[0].Status | Should -Be 'Fail'
        $rows[0].Hint | Should -Match 'edt setup'
    }

    It 'сбой проверки проекта или JVM - строка Fail, без исключения' {
        New-EdtWtTestRepo -Root $script:R -Name 'p' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration' } | Out-Null
        Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @() } }
        Mock -ModuleName EdtWorktree Get-EdtWtUnusedExtensions { throw 'boom-ext' }
        Mock -ModuleName EdtWorktree Resolve-EdtWtGuiJvm { throw 'boom-jvm' }
        $rows = @(Invoke-Doctor)
        ($rows | Where-Object Detail -Match 'boom-ext').Status | Should -Be 'Fail'
        ($rows | Where-Object Detail -Match 'boom-jvm').Status | Should -Be 'Fail'
        @($rows | Where-Object Name -Match 'paths\.').Count | Should -Be 3
    }

    Context 'порты MCP' {
        BeforeEach {
            Mock -ModuleName EdtWorktree Test-EdtWtMcpEndpoint { throw 'doctor не ходит в сеть' }
            Mock -ModuleName EdtWorktree Get-EdtWtPortOwner { throw 'doctor не ходит в сеть' }

            function script:Add-DoctorWs([string]$Name, $Port) {
                $ws = Join-Path $script:S $Name
                New-Item -ItemType Directory -Force -Path $ws | Out-Null
                if ($Port) { & (Get-Module EdtWorktree) { param($w, $p) Set-EdtWtMcpPort -WorkspaceDir $w -Port $p } $ws $Port }
            }
            function script:Get-PortRow { Invoke-Doctor | Where-Object Name -Like 'порт MCP*' }
        }

        It 'один порт у двух областей - Warn с обеими областями и -McpPort auto' {
            Add-DoctorWs 'p\feature-a' 32911
            Add-DoctorWs 'q\feature-b' 32911
            Set-DoctorConfig
            $row = @(Get-PortRow)
            $row.Count | Should -Be 1
            $row[0].Name | Should -Be 'порт MCP 32911'
            $row[0].Status | Should -Be 'Warn'
            $row[0].Detail | Should -Match ([regex]::Escape('p\feature-a, q\feature-b'))
            $row[0].Hint | Should -Match '-McpPort auto'
        }

        It 'разные порты, области без порта и эталоны _reference - без предупреждения' {
            Add-DoctorWs 'p\feature-a' 32911
            Add-DoctorWs 'p\feature-b' 32912
            Add-DoctorWs 'p\feature-c' $null
            Add-DoctorWs 'p\feature-d' $null
            Add-DoctorWs 'p\_reference' 32911
            Add-DoctorWs 'p\_reference.failed' 32911
            Set-DoctorConfig
            @(Get-PortRow).Count | Should -Be 0
        }

        It 'Fix выполним: edt open с настоящей веткой открывает существующий worktree' {
            $repo = (New-EdtWtTestRepo -Root $script:R -Name 'p' -Projects @{ 'src/cf' = 'Configuration' }).RepoPath
            $wt = Join-Path $script:W 'p\feature-T-1'
            $out = & git -C $repo worktree add -q -b feature/T-1 $wt 2>&1
            if ($LASTEXITCODE -ne 0) { throw "git worktree add: $out" }
            Add-DoctorWs 'p\feature-T-1' 32911
            Add-DoctorWs 'q\x' 32911
            Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @() } }

            $fix = @(Get-PortRow)[0].Hint
            $fix | Should -BeExactly 'edt open p feature/T-1 -McpPort auto'

            $script:OpenedIn = $null
            Mock -ModuleName EdtWorktree Invoke-EdtWorktreeOpen { $script:OpenedIn = (Get-Location).Path }
            Mock -ModuleName EdtWorktree New-EdtWtWorktree { throw 'новый worktree создаваться не должен' }
            & ([scriptblock]::Create($fix))
            $script:OpenedIn | Should -Be $wt
            Should -Invoke Invoke-EdtWorktreeOpen -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $McpPort -eq 'auto' }
        }

        It 'ветка без слеша: Fix выполняется из каталога worktree (edt open добавил бы префикс)' {
            $repo = (New-EdtWtTestRepo -Root $script:R -Name 'p' -Projects @{ 'src/cf' = 'Configuration' }).RepoPath
            $wt = Join-Path $script:W 'p\hot fix'
            $out = & git -C $repo worktree add -q -b hotfix $wt 2>&1
            if ($LASTEXITCODE -ne 0) { throw "git worktree add: $out" }
            Add-DoctorWs 'p\hotfix' 32911
            Add-DoctorWs 'q\x' 32911
            Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @() } }

            $fix = @(Get-PortRow)[0].Hint
            $fix | Should -BeExactly "cd `"$wt`"; edt open -McpPort auto"

            $script:OpenedIn = $null
            Mock -ModuleName EdtWorktree Invoke-EdtWorktreeOpen { $script:OpenedIn = (Get-Location).Path }
            Push-Location
            try { & ([scriptblock]::Create($fix)) } finally { Pop-Location }
            $script:OpenedIn | Should -Be $wt
        }

        It 'отсоединённый HEAD: область названа по каталогу, Fix - из этого каталога' {
            $repo = (New-EdtWtTestRepo -Root $script:R -Name 'p' -Projects @{ 'src/cf' = 'Configuration' }).RepoPath
            $wt = Join-Path $script:W 'p\review'
            $out = & git -C $repo worktree add -q --detach $wt 2>&1
            if ($LASTEXITCODE -ne 0) { throw "git worktree add: $out" }
            Add-DoctorWs 'p\review' 32911
            Add-DoctorWs 'q\x' 32911
            Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @() } }

            @(Get-PortRow)[0].Hint | Should -BeExactly "cd `"$wt`"; edt open -McpPort auto"
        }

        It 'mcp.port_range <Range> - <Status>' -TestCases @(
            @{ Range = '99999-10'; Status = 'Fail' }
            @{ Range = '80-90'; Status = 'Fail' }
            @{ Range = '33000-32000'; Status = 'Fail' }
            @{ Range = 'abc'; Status = 'Fail' }
            @{ Range = '33000-33050'; Status = 'Ok' }
        ) {
            param($Range, $Status)
            Set-DoctorConfig -Mcp @{ port_range = $Range }
            $row = Invoke-Doctor | Where-Object Name -Eq 'mcp.port_range'
            $row.Status | Should -Be $Status
            if ($Status -eq 'Fail') { $row.Hint | Should -BeExactly 'edt config set mcp.port_range null' }
        }
    }

    It 'всё в порядке - ни одного Fail, конфиг не меняется' {
        New-EdtWtTestRepo -Root $script:R -Name 'p' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration'; 'src/cfe_ad' = 'Extension' } | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:S 'p\_reference') -Force | Out-Null
        Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @('src/cfe_ad') } }
        $before = Get-Content -Raw -LiteralPath $script:TestCfg.Path
        $rows = @(Invoke-Doctor)
        @($rows | Where-Object Status -Eq 'Fail').Count | Should -Be 0
        $rows[0].PSObject.Properties.Name | Should -Be @('Name', 'Status', 'Detail', 'Hint')
        Get-Content -Raw -LiteralPath $script:TestCfg.Path | Should -Be $before
    }
}
