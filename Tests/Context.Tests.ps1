BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
    $script:Root = $script:TestCfg.Root
    Import-Module (Get-EdtWtTestModulePath) -Force -DisableNameChecking
    $script:m = Get-Module EdtWorktree

    # Корни с пробелом и кириллицей: путь к клонам и к worktree.
    $script:Repos = Join-Path $script:Root 'Проект с пробелами'
    $script:Wts = Join-Path $script:Root 'Рабочие деревья\wt'
    $script:Wss = Join-Path $script:Root 'ws'
    $r = New-EdtWtTestRepo -Root $script:Repos -Name 'proj' -WithRemote -Projects @{ 'src/cf' = 'Configuration'; 'src/cfe_a' = 'Extension' }
    $script:Repo = $r.RepoPath
    New-EdtWtTestRepo -Root $script:Repos -Name 'other' | Out-Null
    git -C $script:Repo push -q origin main:develop

    & $script:m {
        param($repos, $wts, $wss)
        $c = Get-EdtWtConfig
        $c.paths.repos_root = $repos
        $c.paths.worktrees_root = $wts
        $c.paths.workspaces_root = $wss
        $c.edt.cli_path = 'C:\Program Files\1C\1CE\components\1cedtcli.bat'
        $c.projects['proj'] = [EdtProjectDef]@{
            name       = 'proj'
            ref_branch = 'develop'
            cf_project = 'src/cf'
            extensions = [string[]]@('src/cfe_a')
        }
        Save-EdtWtConfig -Config $c | Out-Null
    } $script:Repos $script:Wts $script:Wss

    $script:Cfg = & $script:m { Get-EdtWtConfig }
    $script:Same = { param($a, $b) & $script:m { param($a, $b) Test-EdtWtSamePath -A $a -B $b } $a $b }
}

AfterAll {
    Exit-EdtWtTestConfig -State $script:TestCfg
}

Describe 'Test-EdtWtSamePath' {
    It 'сравнение путей без учёта регистра и хвостового слеша' {
        & $script:m { Test-EdtWtSamePath -A 'd:\ws\p\x\' -B 'D:\WS\p\x' } | Should -BeTrue
        & $script:m { Test-EdtWtSamePath -A 'D:\ws\p\x1' -B 'D:\ws\p\x10' } | Should -BeFalse
    }
}

Describe 'Resolve-EdtWtProjectFromPath' {
    BeforeAll {
        $script:WtPath = Join-Path $script:Wts 'proj\feature-T-1'
        git -C $script:Repo worktree add -q -b feature/T-1 $script:WtPath
        $script:Resolve = { param($p, $c) & $script:m { param($p, $c) Resolve-EdtWtProjectFromPath -Path $p -Config $c } $p $c }
    }

    It 'проект определяется и в клоне, и в его worktree (путь с пробелом и кириллицей)' {
        (& $script:Resolve $script:WtPath $script:Cfg).Name | Should -Be 'proj'
        $inClone = & $script:Resolve $script:Repo $script:Cfg
        $inClone.Name | Should -Be 'proj'
        $inClone.Registered | Should -BeTrue
        & $script:Same $inClone.RepoPath $script:Repo | Should -BeTrue
    }
    It 'RepoPath из worktree указывает на клон' {
        $r = & $script:Resolve $script:WtPath $script:Cfg
        & $script:Same $r.RepoPath $script:Repo | Should -BeTrue
    }
    It 'подкаталог клона тоже определяется' {
        New-Item -ItemType Directory -Path (Join-Path $script:Repo 'src\cfe_a') -Force | Out-Null
        (& $script:Resolve (Join-Path $script:Repo 'src\cfe_a') $script:Cfg).Name | Should -Be 'proj'
    }
    It 'незарегистрированный клон: Registered = $false' {
        $r = & $script:Resolve (Join-Path $script:Repos 'other') $script:Cfg
        $r.Name | Should -Be 'other'
        $r.Registered | Should -BeFalse
    }
    It 'repos_root сравнивается без учёта регистра и слеша' {
        $cfg2 = & $script:m { Get-EdtWtConfig }
        $cfg2.paths.repos_root = $script:Repos.ToUpperInvariant() + '\'
        (& $script:Resolve $script:Repo $cfg2).Name | Should -Be 'proj'
    }
    It 'клон вне repos_root и не-git каталог дают $null' {
        $outside = New-EdtWtTestRepo -Root (Join-Path $script:Root 'elsewhere') -Name 'x'
        & $script:Resolve $outside.RepoPath $script:Cfg | Should -BeNullOrEmpty
        $plain = Join-Path $script:Root 'plain'
        New-Item -ItemType Directory -Path $plain -Force | Out-Null
        & $script:Resolve $plain $script:Cfg | Should -BeNullOrEmpty
        & $script:Resolve (Join-Path $script:Root 'нет такого') $script:Cfg | Should -BeNullOrEmpty
    }
}

Describe 'Get-EdtWtContext' {
    BeforeAll {
        $script:WtPath2 = Join-Path $script:Wts 'proj\feature-T-2'
        git -C $script:Repo worktree add -q -b feature/T-2 $script:WtPath2
    }

    It 'эталонная ветка берётся из проекта' {
        (& $script:m { param($p) Get-EdtWtContext -Path $p } $script:Repo).Project.ref_branch | Should -Be 'develop'
    }
    It 'в worktree: проект, пути, расширения и эталон' {
        $c = & $script:m { param($p) Get-EdtWtContext -Path $p } $script:WtPath2
        $c.ProjectName | Should -Be 'proj'
        $c.Branch | Should -Be 'feature/T-2'
        $c.WorktreeName | Should -Be 'feature-T-2'
        $c.Extensions | Should -Be @('src/cfe_a')
        $c.CfProject | Should -Be 'src/cf'
        $c.ReferenceDir | Should -Be (Join-Path $script:Wss 'proj\_reference')
        $c.WorkspaceDir | Should -Be (Join-Path $script:Wss 'proj\feature-T-2')
        & $script:Same $c.CloneDir $script:Repo | Should -BeTrue
        $c.Config.edt.cli_path | Should -Be 'C:\Program Files\1C\1CE\components\1cedtcli.bat'
        $c.PSObject.Properties.Name | Should -Not -Contain 'ReferenceBranch'
        $c.PSObject.Properties.Name | Should -Not -Contain 'ActiveExtensions'
    }
    It 'незарегистрированный клон - ошибка с командой регистрации' {
        { & $script:m { param($p) Get-EdtWtContext -Path $p } (Join-Path $script:Repos 'other') } | Should -Throw '*edt project add other*'
    }
    It '-ProjectName без пути берёт клон из repos_root' {
        Push-Location -LiteralPath $script:Root
        try { (& $script:m { Get-EdtWtContext -ProjectName 'proj' }).ProjectName | Should -Be 'proj' } finally { Pop-Location }
    }
    It 'каталог вне repos_root - понятная ошибка' {
        $plain = Join-Path $script:Root 'plain2'
        New-Item -ItemType Directory -Path $plain -Force | Out-Null
        { & $script:m { param($p) Get-EdtWtContext -Path $p } $plain } | Should -Throw '*repos_root*'
    }
}

Describe 'Resolve-EdtWtBranchName' {
    It 'короткое имя дополняется префиксом' {
        & $script:m { Resolve-EdtWtBranchName -Name 'T-1' -Prefix 'feature/' } | Should -Be 'feature/T-1'
    }
    It 'имя со слешем остаётся как есть' {
        & $script:m { Resolve-EdtWtBranchName -Name 'bugfix/x' -Prefix 'feature/' } | Should -Be 'bugfix/x'
    }
}

Describe 'New-EdtWtWorktree' {
    BeforeAll {
        Mock -ModuleName EdtWorktree Write-Host { }
        # Ветка bugfix/x есть только на remote.
        git -C $script:Repo branch bugfix/x
        git -C $script:Repo push -q origin bugfix/x
        git -C $script:Repo branch -q -D bugfix/x
        # Локальная ветка без worktree.
        git -C $script:Repo branch local/only
        $script:New = { param($b) & $script:m { param($b) New-EdtWtWorktree -Project 'proj' -Branch $b } $b }
    }

    It 'ветка с remote подключается с отслеживанием' {
        $wt = & $script:New 'bugfix/x'
        $wt | Should -Be (Join-Path $script:Wts 'proj\bugfix-x')
        git -C $wt rev-parse --abbrev-ref '@{u}' | Should -Be 'origin/bugfix/x'
    }
    It 'новая ветка создаётся от remote/ref_branch проекта' {
        $wt = & $script:New 'feature/new'
        $wt | Should -Be (Join-Path $script:Wts 'proj\feature-new')
        git -C $wt merge-base --is-ancestor origin/develop HEAD
        $LASTEXITCODE | Should -Be 0
        git -C $wt rev-parse --abbrev-ref HEAD | Should -Be 'feature/new'
    }
    It 'локальная ветка подключается без пересоздания' {
        $wt = & $script:New 'local/only'
        git -C $wt rev-parse --abbrev-ref HEAD | Should -Be 'local/only'
    }
    It 'существующий worktree ветки (в другом месте) используется повторно' {
        $other = Join-Path $script:Root 'вне корня\custom wt'
        git -C $script:Repo worktree add -q -b feature/elsewhere $other
        $wt = & $script:New 'feature/elsewhere'
        & $script:Same $wt $other | Should -BeTrue
    }
    It 'повторный вызов возвращает тот же путь' {
        (& $script:New 'feature/new') | Should -Be (Join-Path $script:Wts 'proj\feature-new')
    }
    It 'незарегистрированный проект - ошибка' {
        { & $script:m { New-EdtWtWorktree -Project 'other' -Branch 'feature/q' } } | Should -Throw '*edt project add other*'
    }
}

Describe 'Get-EdtWtContext: авто-куча' {
    It 'без edt.max_heap в Config.edt нет жёсткого max_heap (кучу подберёт Resolve-EdtWtJvmArgs)' {
        (& $script:m { param($p) Get-EdtWtContext -Path $p } $script:Repo).Config.edt.max_heap | Should -BeNullOrEmpty
    }
    It 'без edt.gui_max_heap gui_max_heap пуст' {
        (& $script:m { param($p) Get-EdtWtContext -Path $p } $script:Repo).Config.edt.gui_max_heap | Should -BeNullOrEmpty
    }
}

Describe 'Get-EdtWtWorkspaceTitle (B10: git.branch_prefix)' {
    It 'срезает настроенный git.branch_prefix <Prefix> из ветки <Branch>' -TestCases @(
        @{ Prefix = 'task/'; Branch = 'task/ABC-1'; Expected = 'proj-ABC-1' }
        @{ Prefix = 'task/'; Branch = 'task-ABC-2'; Expected = 'proj-ABC-2' }
        @{ Prefix = 'task/'; Branch = 'task_ABC-3'; Expected = 'proj-ABC-3' }
        @{ Prefix = 'task/'; Branch = 'Task/ABC-4'; Expected = 'proj-ABC-4' }
        @{ Prefix = 'task/'; Branch = 'feature/ABC-5'; Expected = 'proj-feature-ABC-5' }
        @{ Prefix = 'task/'; Branch = 'tasklist-6'; Expected = 'proj-tasklist-6' }
        @{ Prefix = 'hotfix/'; Branch = 'hotfix/HF-7'; Expected = 'proj-HF-7' }
        @{ Prefix = 'hotfix/'; Branch = 'feature/F-7'; Expected = 'proj-feature-F-7' }
        @{ Prefix = ''; Branch = 'feature/T-8'; Expected = 'proj-feature-T-8' }
        @{ Prefix = 'custom/team/'; Branch = 'custom/team/T-9'; Expected = 'proj-T-9' }
    ) {
        param($Prefix, $Branch, $Expected)
        & $script:m {
            param($p, $b)
            $cfg = [EdtConfig]::new()
            $cfg.git.branch_prefix = $p
            $ctx = [EdtContext]@{ ProjectName = 'proj'; Branch = $b; Config = $cfg }
            Get-EdtWtWorkspaceTitle -Context $ctx
        } $Prefix $Branch | Should -Be $Expected
    }

    It 'для detached HEAD срезает настроенный prefix из WorktreeName и не трогает ref_branch' {
        & $script:m {
            $cfg = [EdtConfig]::new()
            $cfg.git.branch_prefix = 'task/'
            $ctxDetached = [EdtContext]@{ ProjectName = 'proj'; Branch = 'HEAD'; WorktreeName = 'task-T-10'; Config = $cfg }
            Get-EdtWtWorkspaceTitle -Context $ctxDetached | Should -Be 'proj-T-10'

            $ctxRef = [EdtContext]@{ ProjectName = 'proj'; Project = ([EdtProjectDef]@{ ref_branch = 'task/release' }); Config = $cfg }
            Get-EdtWtWorkspaceTitle -Context $ctxRef -WorkspaceDir 'D:\ws\proj\_reference' | Should -Be 'proj-task-release'
        }
    }
}

Describe 'Ленивый поиск EDT (B12)' {
    It 'Get-EdtWtContext, status, new -NoOpen и remove -DryRun работают без поиска EDT' {
        Mock -ModuleName EdtWorktree Find-EdtWtCli { throw 'Find-EdtWtCli не должен вызываться' }
        Mock -ModuleName EdtWorktree Find-EdtWtInstallation { throw 'Find-EdtWtInstallation не должен вызываться' }
        Mock -ModuleName EdtWorktree Write-Host { }

        $prevCli = $script:Cfg.edt.cli_path
        & $script:m {
            $c = Get-EdtWtConfig
            $c.edt.cli_path = $null
            $c.edt.gui_path = $null
            Save-EdtWtConfig -Config $c | Out-Null
        }
        try {
            $ctx = & $script:m { param($p) Get-EdtWtContext -Path $p } $script:WtPath2
            $ctx.ProjectName | Should -Be 'proj'

            { & $script:m { Get-EdtWorktreeList } } | Should -Not -Throw

            $wtLazy = & $script:m { New-EdtWtWorktree -Project 'proj' -Branch 'feature/lazy-b12' }
            (Test-Path -LiteralPath $wtLazy) | Should -BeTrue

            { & $script:m { param($p) Invoke-EdtWorktreeClean -Path $p -DryRun } $wtLazy } | Should -Not -Throw
        } finally {
            & $script:m {
                param($cli)
                $c = Get-EdtWtConfig
                $c.edt.cli_path = $cli
                Save-EdtWtConfig -Config $c | Out-Null
            } $prevCli
        }
    }
}

Describe 'edt status: пути к исходникам всех проектов (B11)' {
    It 'Get-EdtWorktreeList заполняет WorktreePath и SourcePath для нескольких проектов' {
        $r2 = New-EdtWtTestRepo -Root $script:Repos -Name 'proj2' -WithRemote -Projects @{ 'src/cf' = 'Configuration' }
        $wt2 = Join-Path $script:Wts 'proj2\feature-B11'
        git -C $r2.RepoPath worktree add -q -b feature/B11 $wt2
        New-Item -ItemType Directory -Path (Join-Path $script:Wss 'proj\feature-T-2') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:Wss 'proj2\feature-B11') -Force | Out-Null

        & $script:m {
            $c = Get-EdtWtConfig
            $c.projects['proj2'] = [EdtProjectDef]@{ name = 'proj2'; ref_branch = 'main'; cf_project = 'src/cf' }
            Save-EdtWtConfig -Config $c | Out-Null
        }

        $rows = @(& $script:m { Get-EdtWorktreeList })
        $row1 = $rows | Where-Object { $_.ProjectName -eq 'proj' -and $_.WorktreeName -eq 'feature-T-2' }
        $row2 = $rows | Where-Object { $_.ProjectName -eq 'proj2' -and $_.WorktreeName -eq 'feature-B11' }

        $row1 | Should -Not -BeNullOrEmpty
        $row2 | Should -Not -BeNullOrEmpty
        & $script:Same $row1.SourcePath $script:WtPath2 | Should -BeTrue
        & $script:Same $row2.SourcePath $wt2 | Should -BeTrue
    }
}

Describe 'Дефолты проекта (B13)' {
    It 'Get-EdtProject и Get-EdtWtContext применяют pre-prod и src/cf по умолчанию' {
        New-EdtWtTestRepo -Root $script:Repos -Name 'minimal' -WithRemote | Out-Null
        $raw = Get-Content -Raw -LiteralPath $script:TestCfg.Path | ConvertFrom-Json -AsHashtable
        $raw['projects']['minimal'] = @{}
        [IO.File]::WriteAllText($script:TestCfg.Path, ($raw | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))

        $proj = & $script:m { Get-EdtProject -Name 'minimal' }
        $proj.ref_branch | Should -Be 'pre-prod'
        $proj.cf_project | Should -Be 'src/cf'

        $ctx = & $script:m { param($p) Get-EdtWtContext -Path $p } (Join-Path $script:Repos 'minimal')
        $ctx.Project.ref_branch | Should -Be 'pre-prod'
        $ctx.CfProject | Should -Be 'src/cf'
    }
}
