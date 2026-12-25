BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
    $script:ModulePath = Get-EdtWtTestModulePath
    Import-Module $script:ModulePath -Force
    $script:m = Get-Module EdtWorktree
}

AfterAll {
    Exit-EdtWtTestConfig -State $script:TestCfg
}

Describe 'Invoke-EdtWorktreeClean (B1, B2, B9)' -Tag 'Slow' {
    BeforeEach {
        $script:Root = New-EdtWtTestRoot
        $script:ReposRoot = Join-Path $script:Root 'repos'
        $script:WorktreesRoot = Join-Path $script:Root 'worktrees'
        $script:WorkspacesRoot = Join-Path $script:Root 'workspaces'
        New-Item -ItemType Directory -Force -Path $script:ReposRoot, $script:WorktreesRoot, $script:WorkspacesRoot | Out-Null

        $script:Fixture = New-EdtWtTestRepo -Root $script:ReposRoot -Name 'proj' -Branch 'main'
        $script:CloneDir = $script:Fixture.RepoPath

        $cfgJson = [ordered]@{
            version = 3
            paths   = [ordered]@{
                repos_root      = $script:ReposRoot
                worktrees_root  = $script:WorktreesRoot
                workspaces_root = $script:WorkspacesRoot
            }
            git     = [ordered]@{
                remote        = 'origin'
                branch_prefix = 'feature/'
            }
            projects = [ordered]@{
                proj = [ordered]@{
                    ref_branch = 'main'
                    cf_project = 'src/cf'
                    extensions = @()
                }
            }
        } | ConvertTo-Json -Depth 6
        [System.IO.File]::WriteAllText($script:TestCfg.Path, $cfgJson, [System.Text.UTF8Encoding]::new($false))

        function script:Add-TestWorktree {
            param(
                [Parameter(Mandatory)][string]$Name,
                [string]$Branch,
                [switch]$Detached
            )
            $wtDir = Join-Path $script:WorktreesRoot "proj\$Name"
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $wtDir) | Out-Null
            if ($Detached) {
                $out = & git -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false -C $script:CloneDir worktree add --detach $wtDir HEAD 2>&1
            } else {
                $out = & git -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false -C $script:CloneDir worktree add -b $Branch $wtDir HEAD 2>&1
            }
            if ($LASTEXITCODE -ne 0) { throw "git worktree add failed: $out" }
            $wsDir = Join-Path $script:WorkspacesRoot "proj\$Name"
            New-Item -ItemType Directory -Force -Path $wsDir | Out-Null
            return [pscustomobject]@{ WtDir = $wtDir; WsDir = $wsDir }
        }
    }

    AfterEach {
        if ($script:Root -and (Test-Path -LiteralPath $script:Root)) {
            Remove-Item -LiteralPath $script:Root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'отказывается удалять worktree с изменённым файлом без -DiscardChanges и перечисляет файл' {
        $t = Add-TestWorktree -Name 'feature-dirty' -Branch 'feature/dirty'
        [System.IO.File]::WriteAllText((Join-Path $t.WtDir 'README.md'), "modified`n", [System.Text.UTF8Encoding]::new($false))

        $err = $null
        try {
            & $m { param($p, $w) Invoke-EdtWorktreeClean -Path $p -Project 'proj' -Worktree $w -Confirm:$false } $t.WtDir 'feature/dirty'
        } catch {
            $err = $_
        }

        $err | Should -Not -BeNullOrEmpty
        $err.Exception.Message | Should -Match 'README\.md'
        $err.Exception.Message | Should -Match '-DiscardChanges'
        Test-Path -LiteralPath $t.WtDir | Should -BeTrue
        Test-Path -LiteralPath $t.WsDir | Should -BeTrue
    }

    It 'отказывается удалять worktree с неотслеживаемым файлом без -DiscardChanges' {
        $t = Add-TestWorktree -Name 'feature-untracked' -Branch 'feature/untracked'
        [System.IO.File]::WriteAllText((Join-Path $t.WtDir 'notes.txt'), "wip`n", [System.Text.UTF8Encoding]::new($false))

        $err = $null
        try {
            & $m { param($p, $w) Invoke-EdtWorktreeClean -Path $p -Project 'proj' -Worktree $w -Confirm:$false } $t.WtDir 'feature/untracked'
        } catch {
            $err = $_
        }

        $err | Should -Not -BeNullOrEmpty
        $err.Exception.Message | Should -Match 'notes\.txt'
        $err.Exception.Message | Should -Match '-DiscardChanges'
        Test-Path -LiteralPath $t.WtDir | Should -BeTrue
        Test-Path -LiteralPath $t.WsDir | Should -BeTrue
    }

    It '-Yes НЕ обходит проверку -DiscardChanges на грязном worktree' {
        $t = Add-TestWorktree -Name 'feature-yes' -Branch 'feature/yes'
        [System.IO.File]::WriteAllText((Join-Path $t.WtDir 'README.md'), "changed`n", [System.Text.UTF8Encoding]::new($false))

        $err = $null
        try {
            & $m { param($p, $w) Invoke-EdtWorktreeClean -Path $p -Project 'proj' -Worktree $w -Yes -Confirm:$false } $t.WtDir 'feature/yes'
        } catch {
            $err = $_
        }

        $err | Should -Not -BeNullOrEmpty
        $err.Exception.Message | Should -Match 'README\.md'
        $err.Exception.Message | Should -Match '-DiscardChanges'
        Test-Path -LiteralPath $t.WtDir | Should -BeTrue
        Test-Path -LiteralPath $t.WsDir | Should -BeTrue
    }

    It 'отказывается удалять detached HEAD с недостижимым коммитом даже с -Yes без -DiscardChanges' {
        $t = Add-TestWorktree -Name 'det-unreach' -Detached
        [System.IO.File]::WriteAllText((Join-Path $t.WtDir 'orphan.txt'), "commit me`n", [System.Text.UTF8Encoding]::new($false))
        & git -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false -C $t.WtDir add orphan.txt 2>&1 | Out-Null
        & git -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false -C $t.WtDir commit -q -m 'detached commit' 2>&1 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'detached commit failed' }

        $err = $null
        try {
            & $m { param($p) Invoke-EdtWorktreeClean -Path $p -Project 'proj' -Yes -Confirm:$false } $t.WtDir
        } catch {
            $err = $_
        }

        $err | Should -Not -BeNullOrEmpty
        $err.Exception.Message | Should -Match '-DiscardChanges'
        Test-Path -LiteralPath $t.WtDir | Should -BeTrue
        Test-Path -LiteralPath $t.WsDir | Should -BeTrue
    }

    It 'удаляет detached HEAD с недостижимым коммитом при -DiscardChanges -Yes' {
        $t = Add-TestWorktree -Name 'det-discard' -Detached
        [System.IO.File]::WriteAllText((Join-Path $t.WtDir 'orphan.txt'), "commit me`n", [System.Text.UTF8Encoding]::new($false))
        & git -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false -C $t.WtDir add orphan.txt 2>&1 | Out-Null
        & git -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false -C $t.WtDir commit -q -m 'detached commit' 2>&1 | Out-Null

        $out = @(& $m { param($p) Invoke-EdtWorktreeClean -Path $p -Project 'proj' -DiscardChanges -Yes -Confirm:$false } $t.WtDir)

        $out.Count | Should -Be 0
        Test-Path -LiteralPath $t.WtDir | Should -BeFalse
        Test-Path -LiteralPath $t.WsDir | Should -BeFalse
    }

    It 'удаляет чистый detached HEAD без -DiscardChanges, если коммит достижим из ветки' {
        $t = Add-TestWorktree -Name 'det-clean' -Detached

        $out = @(& $m { param($p) Invoke-EdtWorktreeClean -Path $p -Project 'proj' -Yes -Confirm:$false } $t.WtDir)

        $out.Count | Should -Be 0
        Test-Path -LiteralPath $t.WtDir | Should -BeFalse
        Test-Path -LiteralPath $t.WsDir | Should -BeFalse
    }

    It 'удаляет чистый worktree БЕЗ флага --force и ничего не возвращает в поток' {
        $t = Add-TestWorktree -Name 'feature-clean' -Branch 'feature/clean'
        $script:CapturedRemoveArgs = $null
        Mock -ModuleName EdtWorktree Invoke-EdtWtGitChecked {
            param([Parameter(Mandatory, ValueFromRemainingArguments)][string[]]$GitArgs)
            if ($GitArgs -contains 'remove') {
                $script:CapturedRemoveArgs = @($GitArgs)
            }
            return @()
        }

        $out = @(& $m { param($p, $w) Invoke-EdtWorktreeClean -Path $p -Project 'proj' -Worktree $w -Yes -Confirm:$false } $t.WtDir 'feature/clean')

        $out.Count | Should -Be 0
        $script:CapturedRemoveArgs | Should -Not -BeNullOrEmpty
        $script:CapturedRemoveArgs | Should -Not -Contain '--force'
        Test-Path -LiteralPath $t.WsDir | Should -BeFalse
    }

    It 'передаёт --force в git worktree remove при -DiscardChanges' {
        $t = Add-TestWorktree -Name 'feature-force' -Branch 'feature/force'
        [System.IO.File]::WriteAllText((Join-Path $t.WtDir 'dirty.txt'), "x`n", [System.Text.UTF8Encoding]::new($false))
        $script:CapturedRemoveArgs = $null
        Mock -ModuleName EdtWorktree Invoke-EdtWtGitChecked {
            param([Parameter(Mandatory, ValueFromRemainingArguments)][string[]]$GitArgs)
            if ($GitArgs -contains 'remove') {
                $script:CapturedRemoveArgs = @($GitArgs)
            }
            return @()
        }

        $out = @(& $m { param($p, $w) Invoke-EdtWorktreeClean -Path $p -Project 'proj' -Worktree $w -DiscardChanges -Yes -Confirm:$false } $t.WtDir 'feature/force')

        $out.Count | Should -Be 0
        $script:CapturedRemoveArgs | Should -Not -BeNullOrEmpty
        $script:CapturedRemoveArgs | Should -Contain '--force'
        Test-Path -LiteralPath $t.WsDir | Should -BeFalse
    }

    It 'если git status завершается ошибкой — отказывается удалять и сохраняет workspace' {
        $t = Add-TestWorktree -Name 'feature-status-fail' -Branch 'feature/status-fail'
        InModuleScope EdtWorktree -Parameters @{ WtDir = $t.WtDir; WsDir = $t.WsDir } {
            param($WtDir, $WsDir)
            Mock Invoke-EdtWtGit {
                if ($args -contains 'status') {
                    $global:LASTEXITCODE = 128
                    return 'fatal: index corrupt'
                }
                $prevEnc = [Console]::OutputEncoding
                try {
                    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
                    & git -c core.quotepath=false @args
                } finally {
                    [Console]::OutputEncoding = $prevEnc
                }
            }
            { Invoke-EdtWorktreeClean -Path $WtDir -Project 'proj' -Worktree 'feature/status-fail' -Yes -Confirm:$false } | Should -Throw '*status*'
            Test-Path -LiteralPath $WtDir | Should -BeTrue
            Test-Path -LiteralPath $WsDir | Should -BeTrue
        }
    }

    It 'если git rev-list завершается ошибкой — отказывается удалять и сохраняет workspace' {
        $t = Add-TestWorktree -Name 'feature-revlist-fail' -Branch 'feature/revlist-fail'
        InModuleScope EdtWorktree -Parameters @{ WtDir = $t.WtDir; WsDir = $t.WsDir } {
            param($WtDir, $WsDir)
            Mock Invoke-EdtWtGit {
                if ($args -contains 'rev-list') {
                    $global:LASTEXITCODE = 128
                    return 'fatal: bad revision'
                }
                $prevEnc = [Console]::OutputEncoding
                try {
                    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
                    & git -c core.quotepath=false @args
                } finally {
                    [Console]::OutputEncoding = $prevEnc
                }
            }
            { Invoke-EdtWorktreeClean -Path $WtDir -Project 'proj' -Worktree 'feature/revlist-fail' -Yes -Confirm:$false } | Should -Throw '*rev-list*'
            Test-Path -LiteralPath $WtDir | Should -BeTrue
            Test-Path -LiteralPath $WsDir | Should -BeTrue
        }
    }

    It 'если git worktree remove завершается ошибкой — НЕ удаляет каталог рабочей области' {
        $t = Add-TestWorktree -Name 'feature-rm-fail' -Branch 'feature/rm-fail'
        InModuleScope EdtWorktree -Parameters @{ WtDir = $t.WtDir; WsDir = $t.WsDir } {
            param($WtDir, $WsDir)
            Mock Invoke-EdtWtGitChecked {
                throw [EdtGitException]::new('git worktree remove failed', 1, 'worktree remove', 'locked')
            }

            $err = $null
            try {
                Invoke-EdtWorktreeClean -Path $WtDir -Project 'proj' -Worktree 'feature/rm-fail' -Yes -Confirm:$false
            } catch {
                $err = $_
            }

            $err | Should -Not -BeNullOrEmpty
            $err.Exception.ExitCode | Should -Be 1
            Test-Path -LiteralPath $WtDir | Should -BeTrue
            Test-Path -LiteralPath $WsDir | Should -BeTrue
        }
    }

    It 'устаревшая регистрация (каталог worktree удалён с диска) — делает prune и чистит workspace' {
        $t = Add-TestWorktree -Name 'feature-stale' -Branch 'feature/stale'
        Remove-Item -LiteralPath $t.WtDir -Recurse -Force
        Test-Path -LiteralPath $t.WtDir | Should -BeFalse

        $out = @(& $m { param($p, $w) Invoke-EdtWorktreeClean -Path $p -Project 'proj' -Worktree $w -Yes -Confirm:$false } $script:CloneDir 'feature/stale')

        $out.Count | Should -Be 0
        Test-Path -LiteralPath $t.WsDir | Should -BeFalse
        $wtList = @(& git -C $script:CloneDir worktree list --porcelain)
        ($wtList -join "`n") | Should -Not -Match 'feature/stale'
    }

    It 'осиротевший каталог, НЕ зарегистрированный в git worktree list — ошибка, НЕ удаляет каталог и workspace' {
        $orphanDir = Join-Path $script:WorktreesRoot 'proj\feature-orphan'
        $orphanWs = Join-Path $script:WorkspacesRoot 'proj\feature-orphan'
        New-Item -ItemType Directory -Force -Path $orphanDir, $orphanWs | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $orphanDir 'keep.txt'), "do not delete`n", [System.Text.UTF8Encoding]::new($false))

        $err = $null
        try {
            & $m { param($p, $w) Invoke-EdtWorktreeClean -Path $p -Project 'proj' -Worktree $w -Yes -Confirm:$false } $script:CloneDir 'feature/orphan'
        } catch {
            $err = $_
        }

        $err | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath $orphanDir | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $orphanDir 'keep.txt') | Should -BeTrue
        Test-Path -LiteralPath $orphanWs | Should -BeTrue
    }
}
