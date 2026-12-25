BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
    $script:Root = $script:TestCfg.Root
    $script:PrevMark = $env:EDTWT_TEST_MARK
    $env:EDTWT_TEST_MARK = Join-Path $script:Root 'mark.txt'
    Import-Module (Get-EdtWtTestModulePath) -Force -DisableNameChecking

    $script:Repos = Join-Path $script:Root 'repos'
    $script:Wts = Join-Path $script:Root 'wt'
    $script:Wss = Join-Path $script:Root 'ws'
    $r = New-EdtWtTestRepo -Root $script:Repos -Name 'demo' -Branch 'main' -WithRemote -Projects @{
        'src/cf' = 'Configuration'; 'src/cfe_a' = 'Extension'; 'src/cfe_b' = 'Extension'
    }
    $script:Repo = $r.RepoPath
    # Второй клон не зарегистрирован.
    $script:Loose = (New-EdtWtTestRepo -Root $script:Repos -Name 'loose' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration' }).RepoPath

    $script:Seed = {
        InModuleScope EdtWorktree -Parameters @{ repos = $script:Repos; wts = $script:Wts; wss = $script:Wss } {
            param($repos, $wts, $wss)
            $c = Get-EdtWtConfig
            $c.paths.repos_root = $repos
            $c.paths.worktrees_root = $wts
            $c.paths.workspaces_root = $wss
            $c.projects.Clear()
            $def = [EdtProjectDef]::new()
            $def.name = 'demo'
            $def.ref_branch = 'main'
            $def.cf_project = 'src/cf'
            $def.extensions = [string[]]@('src/cfe_a')
            $c.projects['demo'] = $def
            Save-EdtWtConfig -Config $c | Out-Null
        }
    }
    & $script:Seed
}

AfterAll {
    $env:EDTWT_TEST_MARK = $script:PrevMark
    Exit-EdtWtTestConfig -State $script:TestCfg
}

Describe 'Диспетчер edt: проекты и конфиг' {
    BeforeEach {
        Mock -ModuleName EdtWorktree Get-EdtProject { @() }
        Mock -ModuleName EdtWorktree Add-EdtProject {}
        Mock -ModuleName EdtWorktree Set-EdtProjectExtension {}
        Mock -ModuleName EdtWorktree Set-EdtProject {}
        Mock -ModuleName EdtWorktree Remove-EdtProject {}
        Mock -ModuleName EdtWorktree Get-EdtConfig {}
        Mock -ModuleName EdtWorktree Set-EdtConfig {}
        Mock -ModuleName EdtWorktree Invoke-EdtSetup {}
        Mock -ModuleName EdtWorktree Test-EdtEnvironment { @() }
        Mock -ModuleName EdtWorktree Update-EdtSelf {}
        Mock -ModuleName EdtWorktree Uninstall-EdtWorktree {}
    }

    It 'project list [имя] -> Get-EdtProject' {
        Invoke-EdtCommand project list | Out-Null
        Should -Invoke Get-EdtProject -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { -not $Name }
        Invoke-EdtCommand project list demo | Out-Null
        Should -Invoke Get-EdtProject -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Name -eq 'demo' }
    }

    It 'project без подкоманды показывает список' {
        Invoke-EdtCommand project | Out-Null
        Should -Invoke Get-EdtProject -ModuleName EdtWorktree -Exactly 1
    }

    It 'project add передаёт расширения, ветку, конфигурацию и -Yes' {
        Invoke-EdtCommand project add demo -Extensions cfe_a,cfe_b -RefBranch develop -CfProject src/cf -Yes
        Should -Invoke Add-EdtProject -ModuleName EdtWorktree -Exactly 1 -ParameterFilter {
            $Name -eq 'demo' -and ($Extensions -join ',') -eq 'cfe_a,cfe_b' -and $RefBranch -eq 'develop' -and
            $CfProject -eq 'src/cf' -and $Confirm -eq $false
        }
    }

    It 'project add без имени регистрирует все клоны; --dry-run даёт -WhatIf' {
        Invoke-EdtCommand project add --dry-run
        Should -Invoke Add-EdtProject -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { -not $Name -and $WhatIf -eq $true }
    }

    It 'project ext без правок запускает диалог (Change не задан)' {
        Invoke-EdtCommand project ext demo
        Should -Invoke Set-EdtProjectExtension -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Name -eq 'demo' -and -not $Change }
    }

    It 'project ext: -Yes и --dry-run остаются ключами, а -cfe_a правкой' {
        Invoke-EdtCommand project ext demo -Yes +cfe_b -cfe_a --dry-run
        Should -Invoke Set-EdtProjectExtension -ModuleName EdtWorktree -Exactly 1 -ParameterFilter {
            $Name -eq 'demo' -and ($Change -join ',') -eq '+cfe_b,-cfe_a' -and $Confirm -eq $false -and $WhatIf -eq $true
        }
    }

    It 'project ext без проекта - ошибка' {
        { Invoke-EdtCommand project ext } | Should -Throw '*Использование*'
    }

    It 'project set / remove' {
        Invoke-EdtCommand project set demo -RefBranch pre-prod
        Should -Invoke Set-EdtProject -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Name -eq 'demo' -and $RefBranch -eq 'pre-prod' -and -not $CfProject }
        Invoke-EdtCommand project set demo --cf-project src/cf
        Should -Invoke Set-EdtProject -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $CfProject -eq 'src/cf' }
        Invoke-EdtCommand project remove demo -Yes
        Should -Invoke Remove-EdtProject -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Name -eq 'demo' -and $Confirm -eq $false }
    }

    It 'project set -McpName (оба стиля ключа)' {
        Invoke-EdtCommand project set demo -McpName edt-one
        Should -Invoke Set-EdtProject -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Name -eq 'demo' -and $McpName -eq 'edt-one' }
        Invoke-EdtCommand project set demo --mcp-name edt-two
        Should -Invoke Set-EdtProject -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $McpName -eq 'edt-two' }
    }

    It 'mcp [list] [проект] [-Json] -> Get-EdtMcpEndpoint + Write-EdtWtOutput' {
        Mock -ModuleName EdtWorktree Get-EdtMcpEndpoint { @() }
        Mock -ModuleName EdtWorktree Write-EdtWtOutput {}
        Invoke-EdtCommand mcp
        Invoke-EdtCommand mcp list
        Should -Invoke Get-EdtMcpEndpoint -ModuleName EdtWorktree -Exactly 2 -ParameterFilter { -not $ProjectName }
        Should -Invoke Write-EdtWtOutput -ModuleName EdtWorktree -Exactly 2 -ParameterFilter { -not $Json }
        Invoke-EdtCommand mcp demo
        Invoke-EdtCommand mcp list demo --json
        Should -Invoke Get-EdtMcpEndpoint -ModuleName EdtWorktree -Exactly 2 -ParameterFilter { $ProjectName -eq 'demo' }
        Should -Invoke Write-EdtWtOutput -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Json -and $CommandName -eq 'mcp list' }
    }

    It 'mcp sync [-Path] [-As] -> Sync-EdtMcpConfig' {
        Mock -ModuleName EdtWorktree Sync-EdtMcpConfig {}
        Invoke-EdtCommand mcp sync
        Should -Invoke Sync-EdtMcpConfig -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { -not $PSBoundParameters.ContainsKey('As') -and -not $WhatIf }
        Invoke-EdtCommand mcp sync -Path 'X:\a b' -As 1c-mcp-edt --dry-run
        Should -Invoke Sync-EdtMcpConfig -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Path -eq 'X:\a b' -and $As -eq '1c-mcp-edt' -and $WhatIf }
    }

    It 'mcp: чужие ключи и лишние аргументы отвергаются' {
        Mock -ModuleName EdtWorktree Get-EdtMcpEndpoint {}
        Mock -ModuleName EdtWorktree Sync-EdtMcpConfig {}
        { Invoke-EdtCommand mcp -Path x } | Should -Throw '*Неизвестный ключ*'
        { Invoke-EdtCommand mcp sync -Json } | Should -Throw '*Неизвестный ключ*'
        { Invoke-EdtCommand mcp list a b } | Should -Throw '*Лишние аргументы*'
        { Invoke-EdtCommand mcp sync demo } | Should -Throw '*Лишние аргументы*'
        Should -Invoke Get-EdtMcpEndpoint -ModuleName EdtWorktree -Exactly 0
        Should -Invoke Sync-EdtMcpConfig -ModuleName EdtWorktree -Exactly 0
    }

    It 'неизвестная подкоманда project - ошибка со списком' {
        { Invoke-EdtCommand project bogus } | Should -Throw '*list*add*set*ext*remove*'
    }

    It 'ключ не той подкоманды отвергается' {
        { Invoke-EdtCommand project list -RefBranch x } | Should -Throw '*Неизвестный ключ*'
        { Invoke-EdtCommand status -NoGui } | Should -Throw '*Неизвестный ключ*'
        { Invoke-EdtCommand warmup demo -Refresh } | Should -Throw '*Неизвестный ключ*'
    }

    It 'config show/path/set; значение, начинающееся с дефиса, не ключ' {
        Invoke-EdtCommand config | Out-Null
        Invoke-EdtCommand config show | Out-Null
        Should -Invoke Get-EdtConfig -ModuleName EdtWorktree -Exactly 2 -ParameterFilter { -not $Path }
        Invoke-EdtCommand config path | Out-Null
        Should -Invoke Get-EdtConfig -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Path }
        Invoke-EdtCommand config set edt.extra_vmargs -Dfoo=bar -Yes
        Should -Invoke Set-EdtConfig -ModuleName EdtWorktree -Exactly 1 -ParameterFilter {
            $Key -eq 'edt.extra_vmargs' -and $Value -eq '-Dfoo=bar' -and $Confirm -eq $false
        }
    }

    It 'config set без значения и config init - ошибки' {
        { Invoke-EdtCommand config set edt.max_heap } | Should -Throw '*Использование*'
        { Invoke-EdtCommand config init } | Should -Throw '*get*path*set*'
    }

    It 'setup передаёт только заданные пути и -NoProjects' {
        Invoke-EdtCommand setup -ReposRoot X:\r --no-projects --yes | Out-Null
        Should -Invoke Invoke-EdtSetup -ModuleName EdtWorktree -Exactly 1 -ParameterFilter {
            $ReposRoot -eq 'X:\r' -and -not $WorktreesRoot -and -not $WorkspacesRoot -and $NoProjects -and $Confirm -eq $false
        }
    }

    It 'doctor, self-update, uninstall' {
        Invoke-EdtCommand doctor | Out-Null
        Should -Invoke Test-EdtEnvironment -ModuleName EdtWorktree -Exactly 1
        Invoke-EdtCommand self-update
        Should -Invoke Update-EdtSelf -ModuleName EdtWorktree -Exactly 1
        Invoke-EdtCommand uninstall -Purge -Yes
        Should -Invoke Uninstall-EdtWorktree -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Purge -and $Confirm -eq $false }
    }

    It 'прежние команды init и ключи кучи отвергаются' {
        { Invoke-EdtCommand init } | Should -Throw
        { Invoke-EdtCommand open -GuiMaxHeap 12g } | Should -Throw '*Неизвестный ключ*'
    }

    It 'help печатает справку' {
        $text = (Invoke-EdtCommand help | Out-String)
        $text | Should -BeLike '*project*'
        $text | Should -BeLike '*setup*'
        $text | Should -BeLike '*doctor*'
        $text | Should -Not -Match 'GuiMaxHeap|-MaxHeap|-Validate|-Force|wt-|edt init'
    }
}

Describe 'Диспетчер edt: рабочие области' {
    BeforeEach {
        & $script:Seed
        Remove-Item -LiteralPath $env:EDTWT_TEST_MARK -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $script:Wts -Recurse -Force -ErrorAction SilentlyContinue
        Mock -ModuleName EdtWorktree Invoke-EdtWorktreeOpen { (Get-Location).Path | Set-Content -LiteralPath $env:EDTWT_TEST_MARK }
        Mock -ModuleName EdtWorktree Invoke-EdtWorktreeWarmup { (Get-Location).Path | Set-Content -LiteralPath $env:EDTWT_TEST_MARK }
        Mock -ModuleName EdtWorktree Invoke-EdtWorktreeAdd {}
        Mock -ModuleName EdtWorktree Invoke-EdtWorktreeClean {}
        Mock -ModuleName EdtWorktree Get-EdtWorktreeList { @() }
        Mock -ModuleName EdtWorktree Update-EdtWtReference { @() }
        Mock -ModuleName EdtWorktree Test-EdtWtInteractive { $false }
    }

    AfterAll {
        # Фикстурные worktree лежат во временном корне; ссылки на них из клона убирает prune.
        & git -C $script:Repo worktree prune 2>$null
    }

    It 'open: короткая ветка получает префикс, worktree создаётся, запуск в нём' {
        Invoke-EdtCommand open demo T-1 --no-gui 6>$null
        $wt = Join-Path (Join-Path $script:Wts 'demo') 'feature-T-1'
        Test-Path -LiteralPath $wt | Should -BeTrue
        (& git -C $wt rev-parse --abbrev-ref HEAD) | Should -Be 'feature/T-1'
        (Get-Content -LiteralPath $env:EDTWT_TEST_MARK -Raw).Trim() | Should -Be $wt
        Should -Invoke Invoke-EdtWorktreeOpen -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $NoGui -and -not $Refresh }
    }

    It 'open: -McpPort, -Wait, -Timeout доходят до Invoke-EdtWorktreeOpen (оба стиля)' {
        Invoke-EdtCommand open demo T-1 -McpPort 32950 -Wait -Timeout 900 6>$null
        Should -Invoke Invoke-EdtWorktreeOpen -ModuleName EdtWorktree -Exactly 1 -ParameterFilter {
            $McpPort -eq '32950' -and $Wait -and $Timeout -eq 900
        }
        Invoke-EdtCommand open demo T-1 --mcp-port auto --wait --timeout 5 6>$null
        Should -Invoke Invoke-EdtWorktreeOpen -ModuleName EdtWorktree -Exactly 1 -ParameterFilter {
            $McpPort -eq 'auto' -and $Wait -and $Timeout -eq 5
        }
        Invoke-EdtCommand open demo T-1 6>$null
        Should -Invoke Invoke-EdtWorktreeOpen -ModuleName EdtWorktree -Exactly 1 -ParameterFilter {
            -not $PSBoundParameters.ContainsKey('McpPort') -and -not $Wait -and -not $PSBoundParameters.ContainsKey('Timeout')
        }
    }

    It 'open с полным именем ветки и повтор: worktree переиспользуется' {
        Invoke-EdtCommand open demo bugfix/x 6>$null
        $wt = Join-Path (Join-Path $script:Wts 'demo') 'bugfix-x'
        (& git -C $wt rev-parse --abbrev-ref HEAD) | Should -Be 'bugfix/x'
        Mock -ModuleName EdtWorktree New-EdtWtWorktree { throw 'не должен вызываться' }
        Invoke-EdtCommand open demo bugfix/x -Refresh 6>$null
        (Get-Content -LiteralPath $env:EDTWT_TEST_MARK -Raw).Trim() | Should -Be $wt
        Should -Invoke Invoke-EdtWorktreeOpen -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Refresh }
    }

    It 'open --dry-run не создаёт worktree и не запускает IDE' {
        $null = Invoke-EdtCommand open demo T-2 --dry-run *>&1
        Test-Path -LiteralPath (Join-Path (Join-Path $script:Wts 'demo') 'feature-T-2') | Should -BeFalse
        Should -Invoke Invoke-EdtWorktreeOpen -ModuleName EdtWorktree -Exactly 0
    }

    It 'open: проект без ветки - ошибка; не проект - не зарегистрирован' {
        { Invoke-EdtCommand open demo } | Should -Throw '*Не указана ветка*'
        { Invoke-EdtCommand open nonexistent T-1 } | Should -Throw '*не зарегистрирован*'
    }

    It 'open без аргументов работает в текущем каталоге' {
        Push-Location -LiteralPath $script:Repo
        try { Invoke-EdtCommand open --no-gui --refresh 6>$null } finally { Pop-Location }
        (Get-Content -LiteralPath $env:EDTWT_TEST_MARK -Raw).Trim() | Should -Be $script:Repo
        Should -Invoke Invoke-EdtWorktreeOpen -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $NoGui -and $Refresh }
    }

    It 'незарегистрированный клон: без диалога ошибка с командой регистрации' {
        Mock -ModuleName EdtWorktree Add-EdtProject {}
        { Invoke-EdtCommand open loose T-1 } | Should -Throw '*edt project add loose*'
        { Invoke-EdtCommand warmup loose } | Should -Throw '*edt project add loose*'
        # Без аргументов ошибку даёт Get-EdtWtContext (внутри Invoke-EdtWorktreeOpen).
        { InModuleScope EdtWorktree -Parameters @{ loose = $script:Loose } { param($loose) Get-EdtWtContext -Path $loose } } | Should -Throw '*edt project add loose*'
        Push-Location -LiteralPath $script:Loose
        try { Invoke-EdtCommand open --no-gui 6>$null } finally { Pop-Location }
        Should -Invoke Add-EdtProject -ModuleName EdtWorktree -Exactly 0
    }

    It 'незарегистрированный клон: интерактивно вызывается Add-EdtProject -Name' {
        Mock -ModuleName EdtWorktree Test-EdtWtInteractive { $true }
        Mock -ModuleName EdtWorktree Add-EdtProject {
            InModuleScope EdtWorktree -Parameters @{ n = $Name } {
                param($n)
                $c = Get-EdtWtConfig
                $def = [EdtProjectDef]::new()
                $def.name = $n
                $def.ref_branch = 'main'
                $def.cf_project = 'src/cf'
                $def.extensions = [string[]]@()
                $c.projects[$n] = $def
                Save-EdtWtConfig -Config $c | Out-Null
            }
        }
        Invoke-EdtCommand warmup loose 6>$null
        Should -Invoke Add-EdtProject -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Name -eq 'loose' }
        Should -Invoke Invoke-EdtWorktreeWarmup -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $ProjectName -eq 'loose' }
        (Get-Content -LiteralPath $env:EDTWT_TEST_MARK -Raw).Trim() | Should -Be $script:Loose
    }

    It 'незарегистрированный клон: интерактивно open без аргументов тоже предлагает регистрацию' {
        Mock -ModuleName EdtWorktree Test-EdtWtInteractive { $true }
        Mock -ModuleName EdtWorktree Add-EdtProject {}
        Push-Location -LiteralPath $script:Loose
        try { Invoke-EdtCommand open --no-gui 6>$null } finally { Pop-Location }
        Should -Invoke Add-EdtProject -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Name -eq 'loose' }
    }

    It 'warmup с проектом запускается в клоне; лишний аргумент - ошибка' {
        Invoke-EdtCommand warmup demo 6>$null
        Should -Invoke Invoke-EdtWorktreeWarmup -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $ProjectName -eq 'demo' }
        (Get-Content -LiteralPath $env:EDTWT_TEST_MARK -Raw).Trim() | Should -Be $script:Repo
        { Invoke-EdtCommand warmup demo cfe_a } | Should -Throw '*Лишние аргументы*'
    }

    It 'warmup --skip-git передаётся в Invoke-EdtWorktreeWarmup' {
        Invoke-EdtCommand warmup demo --skip-git 6>$null
        Should -Invoke Invoke-EdtWorktreeWarmup -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $ProjectName -eq 'demo' -and $SkipGit }
    }

    It 'warmup без аргументов берёт проект текущего каталога (ProjectName не задан)' {
        Invoke-EdtCommand warmup 6>$null
        Should -Invoke Invoke-EdtWorktreeWarmup -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { -not $ProjectName }
    }

    It 'add с расширениями и --no-gui; без расширений - ошибка' {
        Invoke-EdtCommand add cfe_a cfe_b --no-gui
        Should -Invoke Invoke-EdtWorktreeAdd -ModuleName EdtWorktree -Exactly 1 -ParameterFilter {
            ($Extensions -join ',') -eq 'cfe_a,cfe_b' -and $NoGui
        }
        { Invoke-EdtCommand add } | Should -Throw '*расширения*'
    }

    It 'remove с проектом и веткой: полная ветка уходит в Clean (не имя папки)' {
        $wt = (Join-Path (Join-Path $script:Wts 'demo') 'feature-T-1')
        Invoke-EdtCommand open demo T-1 --no-gui 6>$null
        Invoke-EdtCommand remove demo T-1 -Yes 6>$null
        Should -Invoke Invoke-EdtWorktreeClean -ModuleName EdtWorktree -Exactly 1 -ParameterFilter {
            $Worktree -eq 'feature/T-1' -and $Confirm -eq $false
        }
        (Get-Content -LiteralPath $env:EDTWT_TEST_MARK -Raw).Trim() | Should -Be $wt
    }

    It 'remove только с веткой: нормализация префиксом, текущий каталог' {
        Invoke-EdtCommand remove T-9 --dry-run
        Should -Invoke Invoke-EdtWorktreeClean -ModuleName EdtWorktree -Exactly 1 -ParameterFilter {
            $Worktree -eq 'feature/T-9' -and $WhatIf -eq $true
        }
        Invoke-EdtCommand remove bugfix/y
        Should -Invoke Invoke-EdtWorktreeClean -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Worktree -eq 'bugfix/y' }
    }

    It 'remove без аргументов - текущий worktree; проект без ветки - ошибка' {
        Invoke-EdtCommand remove
        Should -Invoke Invoke-EdtWorktreeClean -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { -not $Worktree }
        { Invoke-EdtCommand remove demo } | Should -Throw '*Не указана ветка*'
    }

    It 'remove несуществующего worktree - ошибка' {
        { Invoke-EdtCommand remove demo T-404 } | Should -Throw '*Worktree не найден*'
    }

    It 'status (включая --json) и update' {
        Mock -ModuleName EdtWorktree Write-EdtWtOutput {}
        Invoke-EdtCommand status demo
        Should -Invoke Get-EdtWorktreeList -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $ProjectName -eq 'demo' }
        Should -Invoke Write-EdtWtOutput -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { -not $Json -and $CommandName -eq 'status' }
        Invoke-EdtCommand status demo --json
        Should -Invoke Get-EdtWorktreeList -ModuleName EdtWorktree -Exactly 2 -ParameterFilter { $ProjectName -eq 'demo' }
        Should -Invoke Write-EdtWtOutput -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Json -and $CommandName -eq 'status' }
        Invoke-EdtCommand update demo demo2 --skip-git
        Should -Invoke Update-EdtWtReference -ModuleName EdtWorktree -Exactly 1 -ParameterFilter {
            ($Project -join ',') -eq 'demo,demo2' -and $SkipGit
        }
    }
}

Describe 'Автодополнение edt' {
    BeforeAll {
        & $script:Seed
        $script:Complete = {
            param([string]$Line)
            @([System.Management.Automation.CommandCompletion]::CompleteInput($Line, $Line.Length, $null).CompletionMatches | ForEach-Object CompletionText)
        }
    }

    It 'подкоманды' {
        $r = & $script:Complete 'edt '
        $r | Sort-Object | Should -Be @('open', 'new', 'warmup', 'add', 'remove', 'status', 'mcp', 'update', 'vr', 'setup', 'project', 'config', 'doctor', 'self-update', 'uninstall', 'help' | Sort-Object)
    }

    It 'project -> list add set ext remove' {
        (& $script:Complete 'edt project ') | Should -Be @('list', 'add', 'set', 'ext', 'remove')
    }

    It 'config -> get path set и ключи для set' {
        (& $script:Complete 'edt config ') | Should -Be @('get', 'path', 'set')
        (& $script:Complete 'edt config set ') | Should -Contain 'paths.repos_root'
        (& $script:Complete 'edt config set edt.m') | Should -Be @('edt.max_heap')
    }

    It 'mcp -> list sync; проект после list; значения ключей не позиционные; mcp.port_range' {
        (& $script:Complete 'edt mcp ') | Should -Be @('list', 'sync')
        (& $script:Complete 'edt mcp list ') | Should -Be @('demo')
        (& $script:Complete 'edt open -McpPort auto -Timeout 5 ') | Should -Be @('demo')
        (& $script:Complete 'edt mcp -Path x -As y ') | Should -Be @('list', 'sync')
        (& $script:Complete 'edt project set -McpName z ') | Should -Be @('demo')
        (& $script:Complete 'edt config set mcp.') | Should -Be @('mcp.port_range')
    }

    It 'имена проектов после open, warmup, update, remove и project (подкоманды с проектом)' {
        foreach ($line in 'edt open ', 'edt warmup ', 'edt update ', 'edt remove ', 'edt project ext ', 'edt project set ', 'edt project remove ', 'edt project list ') {
            (& $script:Complete $line) | Should -Be @('demo') -Because $line
        }
    }

    It 'project add предлагает незарегистрированные клоны' {
        (& $script:Complete 'edt project add ') | Should -Be @('loose')
    }

    It 'после project ext и имени проекта: +имя для нерабочих и -имя для рабочих' {
        $r = & $script:Complete 'edt project ext demo +'
        $r | Should -Be @('+cfe_b')
        $all = & $script:Complete 'edt project ext demo '
        $all | Should -Contain '+cfe_b'
        $all | Should -Contain '-cfe_a'
        $all | Should -Not -Contain '+cfe_a'
    }

    It 'значение ключа не считается позиционным аргументом' {
        (& $script:Complete 'edt project add -RefBranch main ') | Should -Be @('loose')
    }
}

Describe 'Автодополнение edt: безопасность и ветки' {
    BeforeAll {
        $script:Complete = {
            param([string]$Line)
            @([System.Management.Automation.CommandCompletion]::CompleteInput($Line, $Line.Length, $null).CompletionMatches | ForEach-Object CompletionText)
        }
        $script:CfgFile = $env:EDT_CONFIG_PATH
    }

    AfterAll { & $script:Seed }

    It 'повреждённый конфиг: проекты не подсказываются, без исключения, файл не тронут' {
        [IO.File]::WriteAllText($script:CfgFile, '{ broken')
        $before = [IO.File]::ReadAllBytes($script:CfgFile)
        { & $script:Complete 'edt project ' } | Should -Not -Throw
        (& $script:Complete 'edt open ') | Should -Not -Contain 'demo'
        (& $script:Complete 'edt project add ') | Should -Not -Contain 'loose'
        [IO.File]::ReadAllBytes($script:CfgFile) | Should -Be $before
    }

    It 'конфиг старше v3: пусто, файл не тронут, .v2.bak нет' {
        [IO.File]::WriteAllText($script:CfgFile, '{"paths":{"projects_root":"X:\r"},"projects":{"demo":{}}}')
        $before = [IO.File]::ReadAllBytes($script:CfgFile)
        (& $script:Complete 'edt open ') | Should -Not -Contain 'demo'
        [IO.File]::ReadAllBytes($script:CfgFile) | Should -Be $before
        @(Get-ChildItem -LiteralPath (Split-Path $script:CfgFile) -Filter '*.v2.bak').Count | Should -Be 0
    }

    It 'конфиг отсутствует: пусто, файл не создаётся' {
        Remove-Item -LiteralPath $script:CfgFile -Force -ErrorAction SilentlyContinue
        (& $script:Complete 'edt open ') | Should -Not -Contain 'demo'
        Test-Path -LiteralPath $script:CfgFile | Should -BeFalse
    }

    It 'конфиг v3 работает как раньше' {
        & $script:Seed
        (& $script:Complete 'edt open ') | Should -Be @('demo')
    }

    It 'ветки: только имена, переживающие Resolve-EdtWtBranchName' {
        & $script:Seed
        foreach ($b in 'feature/T-5', 'develop', 'bugfix/y', 'feature/a/b') {
            & git -C $script:Repo branch $b 2>$null
        }
        $r = & $script:Complete 'edt open demo '
        $r | Should -Contain 'T-5'
        $r | Should -Contain 'bugfix/y'
        $r | Should -Contain 'feature/a/b'
        $r | Should -Not -Contain 'develop'
        $r | Should -Not -Contain 'main'
        $r | Should -Not -Contain 'feature/T-5'
        foreach ($name in $r) {
            $full = InModuleScope EdtWorktree -Parameters @{ n = $name } { param($n) Resolve-EdtWtBranchName -Name $n -Prefix 'feature/' }
            (& git -C $script:Repo branch --list $full) | Should -Not -BeNullOrEmpty -Because $name
        }
    }
}

Describe 'CLI bin/edt.ps1: коды возврата B6, --json и CI' {
    BeforeAll {
        $script:CliBin = Join-Path (Get-EdtWtTestModuleRoot) 'bin\edt.ps1'
        $script:CliTmp = Join-Path $script:Root 'cli_b6'
        New-Item -ItemType Directory -Force -Path $script:CliTmp | Out-Null
        $script:PrevConsoleEnc = [Console]::OutputEncoding
        [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)

        function Invoke-EdtCli {
            param(
                [Parameter(Mandatory)][string]$File,
                [string[]]$CliArgs = @(),
                [hashtable]$EnvOverrides = @{}
            )
            $errFile = Join-Path $script:CliTmp 'stderr.txt'
            $saved = @{}
            foreach ($k in $EnvOverrides.Keys) {
                $saved[$k] = [Environment]::GetEnvironmentVariable($k, 'Process')
                [Environment]::SetEnvironmentVariable($k, $EnvOverrides[$k], 'Process')
            }
            try {
                $stdout = (& pwsh -NoProfile -NonInteractive -File $File @CliArgs 2>$errFile | Out-String).Trim()
                $code = $LASTEXITCODE
                $stderr = (Test-Path -LiteralPath $errFile) ? ([IO.File]::ReadAllText($errFile).Trim()) : ''
                return [PSCustomObject]@{ Exit = $code; Out = $stdout; Err = $stderr }
            } finally {
                foreach ($k in $saved.Keys) {
                    [Environment]::SetEnvironmentVariable($k, $saved[$k], 'Process')
                }
            }
        }
    }

    AfterAll {
        [Console]::OutputEncoding = $script:PrevConsoleEnc
    }

    BeforeEach {
        & $script:Seed
    }

    It 'B6: коды возврата 0 (успех), 2 (EdtUsageException), 1 (runtime error и битый конфиг); ошибки в stderr' {
        $ok = Invoke-EdtCli -File $script:CliBin -CliArgs @('status', '--json')
        $ok.Exit | Should -Be 0
        $ok.Out | Should -BeExactly '[]'

        $badCmd = Invoke-EdtCli -File $script:CliBin -CliArgs @('unknown-cmd')
        $badCmd.Exit | Should -Be 2
        $badCmd.Out | Should -BeNullOrEmpty
        $badCmd.Err | Should -Not -BeNullOrEmpty

        $badFlag = Invoke-EdtCli -File $script:CliBin -CliArgs @('status', '-NoSuchFlag')
        $badFlag.Exit | Should -Be 2
        $badFlag.Out | Should -BeNullOrEmpty
        $badFlag.Err | Should -Not -BeNullOrEmpty

        # Битый конфиг - ошибка выполнения (1), не ошибка вызова (2).
        $corruptCfg = Join-Path $script:CliTmp 'corrupt_config.json'
        [IO.File]::WriteAllText($corruptCfg, '{ broken json', [Text.UTF8Encoding]::new($false))
        $corrupt = Invoke-EdtCli -File $script:CliBin -CliArgs @('status', '--json') -EnvOverrides @{ EDT_CONFIG_PATH = $corruptCfg }
        $corrupt.Exit | Should -Be 1
        $corrupt.Out | Should -BeNullOrEmpty
        $corrupt.Err | Should -Not -BeNullOrEmpty
    }

    It 'B6: отсутствие модуля даёт код 1, а не 2' {
        $isolated = Join-Path $script:CliTmp 'no_mod\bin'
        New-Item -ItemType Directory -Force -Path $isolated | Out-Null
        $binCopy = Join-Path $isolated 'edt.ps1'
        Copy-Item -LiteralPath $script:CliBin -Destination $binCopy -Force

        $errFile = Join-Path $script:CliTmp 'nomod_stderr.txt'
        $cmd = "`$env:PSModulePath = '$isolated'; & '$binCopy' status"
        $stdout = (& pwsh -NoProfile -Command $cmd 2>$errFile | Out-String).Trim()
        $code = $LASTEXITCODE
        $stderr = ([IO.File]::ReadAllText($errFile)).Trim()

        $code | Should -Be 1
        $stdout | Should -BeNullOrEmpty
        $stderr | Should -Not -BeNullOrEmpty
    }

    It 'B6: код 2 возвращается строго по типу [EdtUsageException] (включая подкласс), не по тексту' {
        $stubRoot = Join-Path $script:CliTmp 'stub_mod'
        $stubBin = Join-Path $stubRoot 'bin'
        New-Item -ItemType Directory -Force -Path $stubBin | Out-Null
        $binCopy = Join-Path $stubBin 'edt.ps1'
        Copy-Item -LiteralPath $script:CliBin -Destination $binCopy -Force

        $manifest = @"
@{
    RootModule = 'EdtWorktree.psm1'
    ModuleVersion = '5.0.0'
    GUID = '11111111-1111-1111-1111-111111111111'
    FunctionsToExport = @('Invoke-EdtCommand')
}
"@
        $psm = @"
class EdtUsageException : System.Exception {
    EdtUsageException([string]`$m) : base(`$m) {}
}
class MySubUsageException : EdtUsageException {
    MySubUsageException([string]`$m) : base(`$m) {}
}
class EdtGitException : System.Exception {
    EdtGitException([string]`$m) : base(`$m) {}
}
class EdtLockException : System.Exception {
    EdtLockException([string]`$m) : base(`$m) {}
}
class EdtProcessException : System.Exception {
    EdtProcessException([string]`$m) : base(`$m) {}
}
function Resolve-EdtWtWrapperArgs {
    param([string]`$Command, [string[]]`$Arguments)
    [PSCustomObject]@{
        Command = `$Command
        IsPassthrough = `$false
        IsJson = `$false
        IsHelp = `$false
        Tokens = @(`$Command) + @(`$Arguments)
        InvokeCommand = `$Command
        InvokeArguments = @(`$Arguments)
    }
}
function Invoke-EdtCommand {
    param([string]`$Command, [string[]]`$Arguments)
    switch (`$Command) {
        'usage'         { throw [EdtUsageException]::new('plain english usage error') }
        'usage-sub'     { throw [MySubUsageException]::new('subclass usage error') }
        'git'           { throw [EdtGitException]::new('Использование: Неизвестный ключ') }
        'lock'          { throw [EdtLockException]::new('Использование: Неизвестный ключ') }
        'proc'          { throw [EdtProcessException]::new('Использование: Неизвестный ключ') }
        'russian-other' { throw [System.InvalidOperationException]::new('Использование: Неизвестный ключ') }
        default         { Write-Output 'ok' }
    }
}
Export-ModuleMember -Function Invoke-EdtCommand
"@
        [IO.File]::WriteAllText((Join-Path $stubRoot 'EdtWorktree.psd1'), $manifest, [Text.UTF8Encoding]::new($true))
        [IO.File]::WriteAllText((Join-Path $stubRoot 'EdtWorktree.psm1'), $psm, [Text.UTF8Encoding]::new($true))

        $cases = @(
            @{ Cmd = 'ok'; Expected = 0 }
            @{ Cmd = 'usage'; Expected = 2 }
            @{ Cmd = 'usage-sub'; Expected = 2 }
            @{ Cmd = 'git'; Expected = 1 }
            @{ Cmd = 'lock'; Expected = 1 }
            @{ Cmd = 'proc'; Expected = 1 }
            @{ Cmd = 'russian-other'; Expected = 1 }
        )
        foreach ($c in $cases) {
            $r = Invoke-EdtCli -File $binCopy -CliArgs @($c.Cmd)
            $r.Exit | Should -Be $c.Expected -Because $c.Cmd
            if ($c.Expected -ne 0) {
                $r.Out | Should -BeNullOrEmpty -Because "$($c.Cmd) stdout must be empty on error"
                $r.Err | Should -Not -BeNullOrEmpty -Because "$($c.Cmd) stderr must have error"
            }
        }
    }

    It '--json работает для всех 5 read-команд и при любой позиции флага' {
        $cases = @(
            @{ Args = @('status', '--json'); Kind = 'array' }
            @{ Args = @('status', 'demo', '--json'); Kind = 'array' }
            @{ Args = @('status', '--json', 'demo'); Kind = 'array' }
            @{ Args = @('--json', 'status'); Kind = 'array' }
            @{ Args = @('-Json', 'status', 'demo'); Kind = 'array' }
            @{ Args = @('mcp', '--json'); Kind = 'array' }
            @{ Args = @('--json', 'mcp'); Kind = 'array' }
            @{ Args = @('project', 'list', '--json'); Kind = 'array' }
            @{ Args = @('--json', 'project', 'list'); Kind = 'array' }
            @{ Args = @('config', '--json'); Kind = 'object' }
            @{ Args = @('--json', 'config'); Kind = 'object' }
        )
        foreach ($c in $cases) {
            $r = Invoke-EdtCli -File $script:CliBin -CliArgs $c.Args
            $r.Exit | Should -Be 0 -Because ($c.Args -join ' ')
            { $null = ConvertFrom-Json -InputObject $r.Out -ErrorAction Stop } | Should -Not -Throw -Because "$($c.Args -join ' '): $($r.Out)"
            if ($c.Kind -eq 'array') {
                $r.Out.StartsWith('[') | Should -BeTrue -Because "$($c.Args -join ' '): $($r.Out)"
            } else {
                $r.Out.StartsWith('{') | Should -BeTrue -Because "$($c.Args -join ' '): $($r.Out)"
            }
        }
    }

    It 'doctor --json и --json doctor: валидный JSON на stdout и код 1 при Fail' {
        # Повреждённый конфиг гарантирует статус Fail и код 1 независимо от машины.
        $corruptCfg = Join-Path $script:CliTmp 'doctor_corrupt.json'
        [IO.File]::WriteAllText($corruptCfg, '{ broken json', [Text.UTF8Encoding]::new($false))
        foreach ($cmdArgs in @(@('doctor', '--json'), @('--json', 'doctor'))) {
            $r = Invoke-EdtCli -File $script:CliBin -CliArgs $cmdArgs -EnvOverrides @{ EDT_CONFIG_PATH = $corruptCfg }
            $r.Exit | Should -Be 1 -Because ($cmdArgs -join ' ')
            $parsed = @(ConvertFrom-Json -InputObject $r.Out)
            $parsed.Count | Should -BeGreaterThan 0
            @($parsed | Where-Object { $_.Status -eq 'Fail' }).Count | Should -BeGreaterThan 0
        }
    }

    It 'CI=true: подтверждаемое действие без -Yes завершается с кодом 1 и ошибкой в stderr' {
        $wtDir = Join-Path $script:Wts 'demo\feature-ci-test'
        if (-not (Test-Path -LiteralPath $wtDir)) {
            & git -C $script:Repo worktree add -q -b feature/ci-test $wtDir 2>$null
        }
        try {
            $r = Invoke-EdtCli -File $script:CliBin -CliArgs @('remove', 'demo', 'ci-test') -EnvOverrides @{ CI = 'true' }
            $r.Exit | Should -Be 1
            $r.Err | Should -Not -BeNullOrEmpty
        } finally {
            if (Test-Path -LiteralPath $wtDir) {
                & git -C $script:Repo worktree remove --force $wtDir 2>$null
            }
            & git -C $script:Repo branch -D feature/ci-test 2>$null
        }
    }

    It 'Write-EdtWtUi -Json направляет сообщение в stderr и не засоряет stdout' {
        $modPath = Get-EdtWtTestModulePath
        $errFile = Join-Path $script:CliTmp 'ui_stderr.txt'
        $cmd = "Import-Module '$modPath' -Force -DisableNameChecking; & (Get-Module EdtWorktree) { Write-EdtWtUi -Message 'ui-progress' -Json }"
        $stdout = (& pwsh -NoProfile -Command $cmd 2>$errFile | Out-String).Trim()
        $stderr = ([IO.File]::ReadAllText($errFile)).Trim()
        $stdout | Should -BeNullOrEmpty
        $stderr | Should -BeExactly 'ui-progress'
    }
}
