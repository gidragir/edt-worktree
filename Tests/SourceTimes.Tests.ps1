BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
    Import-Module (Get-EdtWtTestModulePath) -Force -DisableNameChecking
    $script:m = Get-Module EdtWorktree

    $script:Root = $script:TestCfg.Root
    $r = New-EdtWtTestRepo -Root (Join-Path $script:Root 'Репозитории проекта') -Name 'p' -Branch 'develop' -Projects @{
        'src/cf' = 'Configuration'; 'src/cfe_a' = 'Extension'
    }
    $script:Repo = $r.RepoPath
    $script:Old = [datetime]::new(2026, 1, 2, 3, 4, 5, [System.DateTimeKind]::Utc)
    $script:Module = 'src/cf/Общий модуль/Module.bsl'
    $script:Git = {
        $out = & git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c core.autocrlf=false @args 2>&1
        if ($LASTEXITCODE -ne 0) { throw "git $args : $out" }
    }
    $script:Put = {
        param([string]$Base, [string]$Rel, [string]$Text)
        $f = Join-Path $Base $Rel
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $f) | Out-Null
        [System.IO.File]::WriteAllText($f, $Text, [System.Text.UTF8Encoding]::new($false))
    }
    & $script:Put $script:Repo $script:Module 'Процедура А()'
    & $script:Put $script:Repo 'src/cf/Changed.bsl' 'base'
    & $script:Git -C $script:Repo add -A
    & $script:Git -C $script:Repo commit -q -m 'modules'
    $script:Commit = git -C $script:Repo rev-parse HEAD
    foreach ($f in Get-ChildItem -LiteralPath $script:Repo -Recurse -File -Force | Where-Object FullName -NotMatch '\\\.git\\') {
        [System.IO.File]::SetLastWriteTimeUtc($f.FullName, $script:Old)
    }
    $script:MTime = { param([string]$Base, [string]$Rel) [System.IO.File]::GetLastWriteTimeUtc((Join-Path $Base $Rel)) }
}

AfterAll {
    Exit-EdtWtTestConfig -State $script:TestCfg
}

Describe 'Даты исходников эталона' -Tag 'Slow' {
    BeforeEach {
        $id = [guid]::NewGuid().ToString('N').Substring(0, 8)
        $script:Wt = Join-Path $script:Root "wt $id"
        & $script:Git -C $script:Repo worktree add -q -b "t-$id" $script:Wt develop
        $script:Ref = Join-Path $script:Root "ref $id"
        New-Item -ItemType Directory -Path $script:Ref | Out-Null
        $script:Ctx = & $script:m {
            param($repo, $wt, $ref)
            [EdtContext]@{
                ProjectName  = 'p'
                CloneDir     = $repo
                WorktreePath = $wt
                ReferenceDir = $ref
            }
        } $script:Repo $script:Wt $script:Ref
        $script:Stamp = {
            param([datetime]$BuiltAt = (Get-Date))
            [ordered]@{ branch = 'develop'; commit = "$script:Commit"; built_at = $BuiltAt.ToString('o') } | ConvertTo-Json |
                Set-Content -LiteralPath (Join-Path $script:Ref '.edtwt-reference.json') -Encoding UTF8
        }
        $script:Save = { & $script:m { param($r, $c, $d) Save-EdtWtSourceTimes -RepoPath $r -Commit $c -WorkspaceDir $d } $script:Repo "$script:Commit" $script:Ref }
        $script:Sync = { & $script:m { param($c) Sync-EdtWtSourceTimes -Context $c } $script:Ctx 6>&1 }
    }

    AfterEach {
        & $script:Git -C $script:Repo checkout -q -- .
        & $script:Git -C $script:Repo worktree remove --force $script:Wt
        foreach ($rel in $script:Module, 'src/cf/Changed.bsl') {
            [System.IO.File]::SetLastWriteTimeUtc((Join-Path $script:Repo $rel), $script:Old)
        }
    }

    It 'файлы worktree, совпавшие с эталоном, получают его даты' {
        & $script:Stamp
        & $script:Save
        & $script:MTime $script:Wt $script:Module | Should -Not -Be $script:Old
        $out = & $script:Sync | Out-String
        & $script:MTime $script:Wt $script:Module | Should -Be $script:Old
        & $script:MTime $script:Wt 'src/cfe_a/.project' | Should -Be $script:Old
        $out | Should -Match 'Даты файлов'
        git -C $script:Wt status --porcelain | Should -BeNullOrEmpty
    }

    It 'файлы с верной датой пропускаются, update-index не вызывается, если менять нечего' {
        & $script:Stamp
        & $script:Save
        $first = & $script:m { param($c) Sync-EdtWtSourceTimes -Context $c } $script:Ctx 6>$null
        $first | Should -BeGreaterThan 0

        Mock -ModuleName EdtWorktree Invoke-EdtWtGit { & git -c core.quotepath=false @args }
        $second = & $script:m { param($c) Sync-EdtWtSourceTimes -Context $c } $script:Ctx 6>$null
        $second | Should -Be 0
        Should -Invoke Invoke-EdtWtGit -ModuleName EdtWorktree -Exactly 0 -ParameterFilter { $args -contains 'update-index' }
    }

    It 'с одним файлом, у которого дата неверна: меняется он один, индекс обновляется' {
        & $script:Stamp
        & $script:Save
        & $script:m { param($c) Sync-EdtWtSourceTimes -Context $c } $script:Ctx 6>$null | Out-Null
        [System.IO.File]::SetLastWriteTimeUtc((Join-Path $script:Wt $script:Module), [datetime]::UtcNow)
        Mock -ModuleName EdtWorktree Invoke-EdtWtGit { & git -c core.quotepath=false @args }
        & $script:m { param($c) Sync-EdtWtSourceTimes -Context $c } $script:Ctx 6>$null | Should -Be 1
        Should -Invoke Invoke-EdtWtGit -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $args -contains 'update-index' }
        & $script:MTime $script:Wt $script:Module | Should -Be $script:Old
        git -C $script:Wt status --porcelain | Should -BeNullOrEmpty
    }

    It 'изменённые, новые и посторонние файлы не трогаются' {
        & $script:Stamp
        & $script:Save
        & $script:Put $script:Wt 'src/cf/Changed.bsl' 'в коммите ветки'
        & $script:Git -C $script:Wt commit -q -am 'branch'
        & $script:Put $script:Wt $script:Module 'Процедура Б()'
        & $script:Put $script:Wt 'src/cf/New.bsl' 'новый'
        & $script:Sync | Out-Null
        foreach ($rel in 'src/cf/Changed.bsl', $script:Module, 'src/cf/New.bsl', 'README.md') {
            & $script:MTime $script:Wt $rel | Should -Not -Be $script:Old -Because $rel
        }
        & $script:MTime $script:Wt 'src/cf/.project' | Should -Be $script:Old
    }

    It 'незакоммиченная правка клона в даты эталона не попадает' {
        & $script:Stamp
        & $script:Put $script:Repo $script:Module 'незакоммиченная правка клона'
        [System.IO.File]::SetLastWriteTimeUtc((Join-Path $script:Repo $script:Module), $script:Old)
        & $script:Save
        & $script:Sync | Out-Null
        & $script:MTime $script:Wt $script:Module | Should -Not -Be $script:Old
    }

    It 'эталон без файла дат (собран прежней версией, без индекса поиска): даты не трогаются' {
        & $script:Stamp
        $out = & $script:Sync | Out-String
        $out | Should -Match 'edt warmup p'
        & $script:MTime $script:Wt $script:Module | Should -Not -Be $script:Old
    }

    It 'эталон без отметки сборки или с неизвестным коммитом: даты не трогаются, ошибки нет' {
        & $script:Sync | Out-Null
        & $script:MTime $script:Wt $script:Module | Should -Not -Be $script:Old
        [ordered]@{ branch = 'develop'; commit = ('0' * 39 + '1'); built_at = (Get-Date).ToString('o') } | ConvertTo-Json |
            Set-Content -LiteralPath (Join-Path $script:Ref '.edtwt-reference.json') -Encoding UTF8
        Set-Content -LiteralPath (Join-Path $script:Ref '.edtwt-source-times.tsv') -Value "$($script:Old.Ticks)`t$script:Module" -Encoding UTF8
        $out = & $script:Sync | Out-String
        $out | Should -Match 'Не удалось сравнить'
        & $script:MTime $script:Wt $script:Module | Should -Not -Be $script:Old
    }

    It 'новая рабочая область: даты выравниваются, служебные файлы эталона не копируются' {
        & $script:Stamp
        & $script:Save
        Set-Content -LiteralPath (Join-Path $script:Ref 'warmup_validation.tsv') -Value 'x'
        Set-Content -LiteralPath (Join-Path $script:Ref 'keep.txt') -Value 'x'
        $wsRoot = Join-Path $script:Root "ws $(Split-Path -Leaf $script:Wt)"
        $ctx = & $script:m {
            param($repo, $wt, $ref, $ws)
            [EdtContext]@{
                ProjectName  = 'p'
                Project      = [EdtProjectDef]@{ name = 'p'; ref_branch = 'develop' }
                CloneDir     = $repo
                WorktreePath = $wt
                ReferenceDir = $ref
                WorkspaceDir = $ws
            }
        } $script:Repo $script:Wt $script:Ref (Join-Path $wsRoot 'b')
        & $script:m { param($c) Initialize-EdtWtWorkspace -Context $c -Confirm:$false } $ctx 6>$null | Should -BeTrue
        & $script:MTime $script:Wt $script:Module | Should -Be $script:Old
        (Get-ChildItem -LiteralPath $ctx.WorkspaceDir -File -Force).Name | Should -Be @('keep.txt')

        # Обжитая область: её EDT уже знает нынешние даты, менять их нельзя.
        $now = [datetime]::UtcNow
        [System.IO.File]::SetLastWriteTimeUtc((Join-Path $script:Wt $script:Module), $now)
        & $script:m { param($c) Initialize-EdtWtWorkspace -Context $c -Confirm:$false } $ctx 6>$null | Should -BeTrue
        & $script:MTime $script:Wt $script:Module | Should -Be $now
    }
}
