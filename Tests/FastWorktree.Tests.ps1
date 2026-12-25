BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
    $script:Root = $script:TestCfg.Root
    $script:m = Import-EdtWtTestModule -PassThru

    # Корни с пробелом и кириллицей: путь к клонам и к worktree.
    $script:Repos = Join-Path $script:Root 'Клоны проектов'
    $script:Wts = Join-Path $script:Root 'Рабочие деревья'
    $script:Wss = Join-Path $script:Root 'ws'
    $script:Old = [datetime]::new(2026, 1, 2, 3, 4, 5, [System.DateTimeKind]::Utc)
    & $script:m {
        param($repos, $wts, $wss)
        $c = Get-EdtWtConfig
        $c.paths.repos_root = $repos
        $c.paths.worktrees_root = $wts
        $c.paths.workspaces_root = $wss
        Save-EdtWtConfig -Config $c | Out-Null
    } $script:Repos $script:Wts $script:Wss

    $script:Git = {
        $out = & git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c core.autocrlf=false @args 2>&1
        if ($LASTEXITCODE -ne 0) { throw "git $args : $out" }
        $out
    }
    $script:Put = {
        param([string]$Base, [string]$Rel, [string]$Text)
        $f = Join-Path $Base $Rel
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $f) | Out-Null
        [System.IO.File]::WriteAllText($f, $Text, [System.Text.UTF8Encoding]::new($false))
    }
    $script:Tracked = @(
        'README.md', '.gitignore', 'src/cf/Общий модуль/Module.bsl', 'src/cf/Changed.bsl', 'src/cf/Deleted.bsl',
        'src/cf/папка с пробелом/два слова.txt', 'docs/file with space.txt'
    )
    $script:Untracked = @(
        'new.txt', 'Неотслеживаемый каталог/f.txt', 'my untracked dir/f.txt', 'src/cf/неотсл файл.txt',
        'src/cf/ignored.log', 'Кэш игнор/x.txt', 'build out/y.txt'
    )

    # Шаблон клона с remote создаётся один раз и копируется для каждого теста без повторных вызовов git.
    $script:TemplateRoot = Join-Path $script:Root '_template'
    $script:Template = New-EdtWtTestRepo -Root $script:TemplateRoot -Name 'tpl' -Branch 'develop' -WithRemote
    # Модуль зовёт git с настройками машины: autocrlf=true (как в CI) дал бы CRLF при выгрузке.
    & $script:Git -C $script:Template.RepoPath config core.autocrlf false | Out-Null
    & $script:Put $script:Template.RepoPath '.gitignore' "*.log`nКэш игнор/`nbuild out/`n"
    foreach ($rel in $script:Tracked | Where-Object { $_ -ne '.gitignore' -and $_ -ne 'README.md' }) {
        & $script:Put $script:Template.RepoPath $rel "содержимое $rel"
    }
    & $script:Git -C $script:Template.RepoPath add -A | Out-Null
    & $script:Git -C $script:Template.RepoPath commit -q -m 'files' | Out-Null
    & $script:Git -C $script:Template.RepoPath push -q origin develop | Out-Null
    $i = 0
    foreach ($rel in $script:Tracked) {
        [System.IO.File]::SetLastWriteTimeUtc((Join-Path $script:Template.RepoPath $rel), $script:Old.AddMinutes(++$i))
    }
    foreach ($rel in $script:Untracked) { & $script:Put $script:Template.RepoPath $rel "не в git $rel" }
    & $script:Git -C $script:Template.RepoPath update-index -q --refresh | Out-Null

    # Свежий клон с remote: копия шаблона со старыми датами, игнорируемым и неотслеживаемым.
    $script:NewClone = {
        $name = 'p' + [guid]::NewGuid().ToString('N').Substring(0, 8)
        $r = Copy-EdtWtTestRepo -Template $script:Template -Root $script:Repos -Name $name
        $repo = $r.RepoPath
        & $script:m {
            param($n)
            $c = Get-EdtWtConfig
            $c.projects[$n] = [EdtProjectDef]@{ name = $n; ref_branch = 'develop'; cf_project = 'src/cf'; extensions = [string[]]@() }
            Save-EdtWtConfig -Config $c | Out-Null
        } $name
        [pscustomobject]@{ Name = $name; Repo = $repo }
    }
    # Создаёт worktree; возвращает путь и журнал (вывод Write-Host).
    $script:Make = {
        param($Name, $Branch, $Base)
        $r = & $script:m {
            param($n, $b, $base)
            if ($base) { New-EdtWtWorktree -Project $n -Branch $b -Base $base } else { New-EdtWtWorktree -Project $n -Branch $b }
        } $Name $Branch $Base 6>&1
        [pscustomobject]@{
            Path = @($r | Where-Object { $_ -is [string] })
            Log  = (@($r | Where-Object { $_ -isnot [string] }) | ForEach-Object { "$_" }) -join "`n"
        }
    }
    $script:MTime = { param([string]$Base, [string]$Rel) [System.IO.File]::GetLastWriteTimeUtc((Join-Path $Base $Rel)) }
    $script:Read = { param([string]$Base, [string]$Rel) [System.IO.File]::ReadAllText((Join-Path $Base $Rel)) }
}

AfterAll {
    Exit-EdtWtTestConfig -State $script:TestCfg
}

Describe 'Быстрое создание worktree' -Tag 'Slow' {
    It 'неизменённые файлы: даты и содержимое как в клоне, git status пуст, в поток выходит только путь' {
        $c = & $script:NewClone
        $r = & $script:Make $c.Name 'feature/a'
        $r.Path.Count | Should -Be 1
        $r.Path[0] | Should -Be (Join-Path (Join-Path $script:Wts $c.Name) 'feature-a')
        $r.Log | Should -Not -Match 'Обычная выгрузка'
        foreach ($rel in $script:Tracked) {
            & $script:MTime $r.Path[0] $rel | Should -Be (& $script:MTime $c.Repo $rel) -Because $rel
            & $script:Read $r.Path[0] $rel | Should -Be (& $script:Read $c.Repo $rel) -Because $rel
        }
        & $script:Git -C $r.Path[0] status --porcelain | Should -BeNullOrEmpty
        & $script:Git -C $r.Path[0] rev-parse --abbrev-ref HEAD | Should -Be 'feature/a'
    }

    It 'ветка, отличная от клона: изменённые, добавленные и удалённые файлы берутся из ветки' {
        $c = & $script:NewClone
        & $script:Git -C $c.Repo checkout -q -b feature/diff
        & $script:Put $c.Repo 'src/cf/Changed.bsl' 'в ветке'
        & $script:Put $c.Repo 'src/cf/Added.bsl' 'добавлен'
        & $script:Git -C $c.Repo rm -q 'src/cf/Deleted.bsl' | Out-Null
        & $script:Git -C $c.Repo add -A | Out-Null
        & $script:Git -C $c.Repo commit -q -m 'branch' | Out-Null
        & $script:Git -C $c.Repo checkout -q develop
        $r = & $script:Make $c.Name 'feature/diff'
        $wt = $r.Path[0]
        $r.Log | Should -Not -Match 'Обычная выгрузка'
        & $script:Read $wt 'src/cf/Changed.bsl' | Should -Be 'в ветке'
        & $script:Read $wt 'src/cf/Added.bsl' | Should -Be 'добавлен'
        Test-Path -LiteralPath (Join-Path $wt 'src/cf/Deleted.bsl') | Should -BeFalse
        & $script:MTime $wt 'README.md' | Should -Be (& $script:MTime $c.Repo 'README.md')
        & $script:Git -C $wt status --porcelain | Should -BeNullOrEmpty
    }

    It 'незакоммиченное в клоне в worktree не попадает, клон не меняется' {
        $c = & $script:NewClone
        & $script:Put $c.Repo 'src/cf/Changed.bsl' 'правка в рабочем каталоге'
        & $script:Put $c.Repo 'README.md' 'правка в индексе'
        & $script:Git -C $c.Repo add README.md | Out-Null
        Remove-Item -LiteralPath (Join-Path $c.Repo 'src/cf/Deleted.bsl')
        $statusBefore = & $script:Git -C $c.Repo status --porcelain
        $indexPath = Join-Path $c.Repo '.git/index'
        $hashBefore = (Get-FileHash -LiteralPath $indexPath).Hash
        $indexTime = [System.IO.File]::GetLastWriteTimeUtc($indexPath)

        $r = & $script:Make $c.Name 'feature/dirty'
        $wt = $r.Path[0]
        & $script:Read $wt 'src/cf/Changed.bsl' | Should -Be 'содержимое src/cf/Changed.bsl'
        & $script:Read $wt 'README.md' | Should -Be "test`n" -Because 'README из коммита'
        & $script:Read $wt 'src/cf/Deleted.bsl' | Should -Be 'содержимое src/cf/Deleted.bsl'
        & $script:Git -C $wt status --porcelain | Should -BeNullOrEmpty

        (Get-FileHash -LiteralPath $indexPath).Hash | Should -Be $hashBefore
        [System.IO.File]::GetLastWriteTimeUtc($indexPath) | Should -Be $indexTime
        & $script:Git -C $c.Repo status --porcelain | Should -Be $statusBefore
        & $script:Read $c.Repo 'src/cf/Changed.bsl' | Should -Be 'правка в рабочем каталоге'
        & $script:Read $c.Repo 'README.md' | Should -Be 'правка в индексе'
        Test-Path -LiteralPath (Join-Path $c.Repo 'src/cf/Deleted.bsl') | Should -BeFalse
    }

    It 'неотслеживаемые и игнорируемые файлы и каталоги (кириллица, пробелы) не копируются' {
        $c = & $script:NewClone
        $wt = (& $script:Make $c.Name 'feature/clean').Path[0]
        foreach ($rel in $script:Untracked) {
            Test-Path -LiteralPath (Join-Path $wt $rel) | Should -BeFalse -Because $rel
        }
        foreach ($rel in $script:Tracked) {
            Test-Path -LiteralPath (Join-Path $wt $rel) | Should -BeTrue -Because $rel
        }
        & $script:Git -C $wt status --porcelain --ignored | Should -BeNullOrEmpty
        # Клон остался как был.
        foreach ($rel in $script:Untracked) { Test-Path -LiteralPath (Join-Path $c.Repo $rel) | Should -BeTrue -Because $rel }
    }

    It 'assume-unchanged в клоне: обычная выгрузка, содержимое из коммита' {
        $c = & $script:NewClone
        & $script:Git -C $c.Repo update-index --assume-unchanged 'src/cf/Changed.bsl' | Out-Null
        & $script:Put $c.Repo 'src/cf/Changed.bsl' 'скрытая правка'
        $r = & $script:Make $c.Name 'feature/assume'
        $r.Log | Should -Match 'Обычная выгрузка'
        & $script:Read $r.Path[0] 'src/cf/Changed.bsl' | Should -Be 'содержимое src/cf/Changed.bsl'
        foreach ($rel in $script:Tracked) { Test-Path -LiteralPath (Join-Path $r.Path[0] $rel) | Should -BeTrue -Because $rel }
        & $script:Git -C $r.Path[0] status --porcelain | Should -BeNullOrEmpty
    }

    It 'сбой robocopy: обычная выгрузка, содержимое верное' {
        $c = & $script:NewClone
        Mock -ModuleName EdtWorktree Invoke-EdtWtRobocopy { 16 }
        $r = & $script:Make $c.Name 'feature/rc'
        $r.Log | Should -Match 'Обычная выгрузка.*robocopy'
        foreach ($rel in $script:Tracked) {
            & $script:Read $r.Path[0] $rel | Should -Be (& $script:Read $c.Repo $rel) -Because $rel
        }
        foreach ($rel in $script:Untracked) { Test-Path -LiteralPath (Join-Path $r.Path[0] $rel) | Should -BeFalse -Because $rel }
        & $script:Git -C $r.Path[0] status --porcelain | Should -BeNullOrEmpty
    }

    It 'код robocopy 0-7 - успех, 8 и больше - сбой' {
        $c = & $script:NewClone
        Mock -ModuleName EdtWorktree Invoke-EdtWtRobocopy {
            Copy-Item -Path (Join-Path $Source '*') -Destination $Destination -Recurse -Force -Exclude '.git'
            7
        }
        $r = & $script:Make $c.Name 'feature/rc7'
        $r.Log | Should -Not -Match 'Обычная выгрузка'
        & $script:Git -C $r.Path[0] status --porcelain | Should -Not -Match 'Deleted'
    }

    It 'сбой наполнения: worktree удалён, ветка осталась, клон не тронут' {
        $script:FailClone = & $script:NewClone
        $c = $script:FailClone
        $statusBefore = & $script:Git -C $c.Repo status --porcelain
        $wtPath = Join-Path (Join-Path $script:Wts $c.Name) 'feature-fail'
        Mock -ModuleName EdtWorktree Initialize-EdtWtWorktreeFiles { throw 'сбой наполнения' }
        { & $script:Make $c.Name 'feature/fail' } | Should -Throw '*сбой наполнения*'
        Test-Path -LiteralPath $wtPath | Should -BeFalse
        (& $script:Git -C $c.Repo worktree list --porcelain) -join "`n" | Should -Not -Match 'feature-fail'
        & $script:Git -C $c.Repo rev-parse --verify -q 'refs/heads/feature/fail' | Should -Not -BeNullOrEmpty
        & $script:Git -C $c.Repo status --porcelain | Should -Be $statusBefore
        Test-Path -LiteralPath (Join-Path $c.Repo 'README.md') | Should -BeTrue
    }

    It 'сбой наполнения: повторный вызов создаёт worktree ветки' {
        $c = $script:FailClone
        $r = & $script:Make $c.Name 'feature/fail'
        $r.Path[0] | Should -Be (Join-Path (Join-Path $script:Wts $c.Name) 'feature-fail')
        & $script:Read $r.Path[0] 'README.md' | Should -Be "test`n"
        & $script:Git -C $r.Path[0] status --porcelain | Should -BeNullOrEmpty
    }

}

Describe 'Get-EdtWtFastCopyBlocker' -Tag 'Slow' {
    BeforeAll {
        $script:Blocker = { param($p) & $script:m { param($p) Get-EdtWtFastCopyBlocker -RepoPath $p } $p }
    }

    It 'обычный клон подходит' {
        & $script:Blocker (& $script:NewClone).Repo | Should -BeNullOrEmpty
    }
    It 'skip-worktree, assume-unchanged, fsmonitor, split index, подмодуль и отсутствие индекса - отказ' {
        $c = & $script:NewClone
        & $script:Git -C $c.Repo update-index --skip-worktree README.md | Out-Null
        & $script:Blocker $c.Repo | Should -Match 'skip-worktree'
        & $script:Git -C $c.Repo update-index --no-skip-worktree README.md | Out-Null
        & $script:Blocker $c.Repo | Should -BeNullOrEmpty

        & $script:Git -C $c.Repo config core.fsmonitor true | Out-Null
        & $script:Blocker $c.Repo | Should -Match 'fsmonitor'
        & $script:Git -C $c.Repo config core.fsmonitor false | Out-Null
        & $script:Blocker $c.Repo | Should -BeNullOrEmpty

        & $script:Git -C $c.Repo update-index --split-index | Out-Null
        & $script:Blocker $c.Repo | Should -Match 'разделён'
        & $script:Git -C $c.Repo update-index --no-split-index | Out-Null
        & $script:Blocker $c.Repo | Should -BeNullOrEmpty

        & $script:Git -C $c.Repo update-index --add --cacheinfo '160000,0123456789012345678901234567890123456789,sub'
        & $script:Blocker $c.Repo | Should -Match 'подмодул'
        & $script:Git -C $c.Repo update-index --force-remove sub | Out-Null

        Remove-Item -LiteralPath (Join-Path $c.Repo '.git/index')
        & $script:Blocker $c.Repo | Should -Match 'нет индекса'
    }
}

