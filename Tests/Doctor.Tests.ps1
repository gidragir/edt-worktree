BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
    Import-Module (Get-EdtWtTestModulePath) -Force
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

    It 'клон на чужой ветке - error с командой switch' {
        New-EdtWtTestRepo -Root $script:R -Name 'p' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration' } | Out-Null
        Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'develop'; cf_project = 'src/cf'; extensions = @() } }
        $row = Test-EdtEnvironment | Where-Object { $_.Check -match 'ветка' -and $_.Status -eq 'error' }
        $row.Fix | Should -Match 'switch develop'
    }

    It 'новое расширение - warn с edt project ext' {
        New-EdtWtTestRepo -Root $script:R -Name 'p' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration'; 'src/cfe_ad' = 'Extension' } | Out-Null
        Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @() } }
        $row = Test-EdtEnvironment | Where-Object Fix -Match '^edt project ext p$'
        $row.Status | Should -Be 'warn'
    }

    It 'рабочее расширение отсутствует на диске - warn с -имя' {
        New-EdtWtTestRepo -Root $script:R -Name 'p' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration' } | Out-Null
        Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @('src/cfe_gone') } }
        $row = Test-EdtEnvironment | Where-Object Fix -Match '^edt project ext p -cfe_gone$'
        $row.Status | Should -Be 'warn'
    }

    It 'нет эталона - warn с edt warmup' {
        New-EdtWtTestRepo -Root $script:R -Name 'p' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration' } | Out-Null
        Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @() } }
        $row = Test-EdtEnvironment | Where-Object Fix -Eq 'edt warmup p'
        $row.Status | Should -Be 'warn'
    }

    It 'старый _reference_preprod - warn с пояснением про переименование' {
        New-EdtWtTestRepo -Root $script:R -Name 'p' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration' } | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:S 'p\_reference_preprod') -Force | Out-Null
        Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @() } }
        $row = Test-EdtEnvironment | Where-Object Fix -Eq 'edt warmup p'
        $row.Status | Should -Be 'warn'
        $row.Detail | Should -Match '_reference_preprod'
    }

    It 'нет клона - error' {
        Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @() } }
        @(Test-EdtEnvironment | Where-Object { $_.Check -match 'клон' -and $_.Status -eq 'error' }).Count | Should -BeGreaterThan 0
    }

    It 'нет проектов - warn с edt project add' {
        Set-DoctorConfig
        (Test-EdtEnvironment | Where-Object Fix -Eq 'edt project add').Status | Should -Be 'warn'
    }

    It 'несуществующий путь paths.* - error с edt setup' {
        Set-DoctorConfig
        Remove-Item -LiteralPath $script:W -Force
        $row = Test-EdtEnvironment | Where-Object { $_.Check -match 'worktrees_root' }
        $row.Status | Should -Be 'error'
        $row.Fix | Should -Be 'edt setup'
    }

    It 'EDT не найден - error' {
        Mock -ModuleName EdtWorktree Find-EdtWtCli { @() }
        Set-DoctorConfig
        (Test-EdtEnvironment | Where-Object Check -Match 'EDT$').Status | Should -Be 'error'
    }

    It 'JVM none - warn, иначе ok с причиной в Detail' {
        Set-DoctorConfig
        $ok = Test-EdtEnvironment | Where-Object Check -Match 'JVM'
        $ok.Status | Should -Be 'ok'
        $ok.Detail | Should -Match 'scan'
        $ok.Detail | Should -Match 'jvm\.dll'
        Mock -ModuleName EdtWorktree Resolve-EdtWtGuiJvm { [pscustomobject]@{ Path = $null; Reason = 'none' } }
        (Test-EdtEnvironment | Where-Object Check -Match 'JVM').Status | Should -Be 'warn'
    }

    It 'edt.vm_path без jvm.dll - warn с путём и edt config set' {
        $bad = Join-Path $script:Root 'nojdk'
        Set-DoctorConfig -Edt @{ vm_path = $bad }
        $row = Test-EdtEnvironment | Where-Object Check -Match 'vm_path'
        $row.Status | Should -Be 'warn'
        $row.Detail | Should -Match ([regex]::Escape($bad))
        $row.Fix | Should -Match 'edt config set edt\.vm_path'
    }

    It 'повреждённый конфиг - одна строка error, без исключения' {
        [IO.File]::WriteAllText($script:TestCfg.Path, '{ not json', [Text.UTF8Encoding]::new($false))
        $rows = @(Test-EdtEnvironment)
        $rows.Count | Should -Be 1
        $rows[0].Status | Should -Be 'error'
        $rows[0].Fix | Should -Match 'edt setup'
    }

    It 'сбой проверки проекта или JVM - строка error, без исключения' {
        New-EdtWtTestRepo -Root $script:R -Name 'p' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration' } | Out-Null
        Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @() } }
        Mock -ModuleName EdtWorktree Get-EdtWtUnusedExtensions { throw 'boom-ext' }
        Mock -ModuleName EdtWorktree Resolve-EdtWtGuiJvm { throw 'boom-jvm' }
        $rows = @(Test-EdtEnvironment)
        ($rows | Where-Object Detail -Match 'boom-ext').Status | Should -Be 'error'
        ($rows | Where-Object Detail -Match 'boom-jvm').Status | Should -Be 'error'
        @($rows | Where-Object Check -Match 'paths\.').Count | Should -Be 3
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
            function script:Get-PortRow { Test-EdtEnvironment | Where-Object Check -Like 'порт MCP*' }
        }

        It 'один порт у двух областей - warn с обеими областями и -McpPort auto' {
            Add-DoctorWs 'p\feature-a' 32911
            Add-DoctorWs 'q\feature-b' 32911
            Set-DoctorConfig
            $row = @(Get-PortRow)
            $row.Count | Should -Be 1
            $row[0].Check | Should -Be 'порт MCP 32911'
            $row[0].Status | Should -Be 'warn'
            $row[0].Detail | Should -Match ([regex]::Escape('p\feature-a, q\feature-b'))
            $row[0].Fix | Should -Match '-McpPort auto'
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

            $fix = @(Get-PortRow)[0].Fix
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

            $fix = @(Get-PortRow)[0].Fix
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

            @(Get-PortRow)[0].Fix | Should -BeExactly "cd `"$wt`"; edt open -McpPort auto"
        }

        It 'mcp.port_range <Range> - <Status>' -TestCases @(
            @{ Range = '99999-10'; Status = 'error' }
            @{ Range = '80-90'; Status = 'error' }
            @{ Range = '33000-32000'; Status = 'error' }
            @{ Range = 'abc'; Status = 'error' }
            @{ Range = '33000-33050'; Status = 'ok' }
        ) {
            param($Range, $Status)
            Set-DoctorConfig -Mcp @{ port_range = $Range }
            $row = Test-EdtEnvironment | Where-Object Check -Eq 'mcp.port_range'
            $row.Status | Should -Be $Status
            if ($Status -eq 'error') { $row.Fix | Should -BeExactly 'edt config set mcp.port_range null' }
        }
    }

    It 'всё в порядке - ни одного error, конфиг не меняется' {
        New-EdtWtTestRepo -Root $script:R -Name 'p' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration'; 'src/cfe_ad' = 'Extension' } | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:S 'p\_reference') -Force | Out-Null
        Set-DoctorConfig -Projects @{ p = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @('src/cfe_ad') } }
        $before = Get-Content -Raw -LiteralPath $script:TestCfg.Path
        $rows = @(Test-EdtEnvironment)
        @($rows | Where-Object Status -Eq 'error').Count | Should -Be 0
        $rows[0].PSObject.Properties.Name | Should -Be @('Check', 'Status', 'Detail', 'Fix')
        Get-Content -Raw -LiteralPath $script:TestCfg.Path | Should -Be $before
    }
}
