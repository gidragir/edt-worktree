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

Describe 'Быстрое создание worktree (продолжение)' -Tag 'Slow' {
    It 'после неудачи повторный вызов создаёт полноценный worktree' {
        $c = & $script:NewClone
        $wtPath = Join-Path (Join-Path $script:Wts $c.Name) 'feature-again'
        Mock -ModuleName EdtWorktree Copy-EdtWtCloneFiles { throw 'копия не удалась' }
        Mock -ModuleName EdtWorktree Get-EdtWtFastCopyBlocker { '' }
        # Копия не удалась, но обычная выгрузка спасает: worktree создан.
        (& $script:Make $c.Name 'feature/again').Path[0] | Should -Be $wtPath
        Test-Path -LiteralPath (Join-Path $wtPath 'README.md') | Should -BeTrue
    }

    It 'каталог, существовавший до вызова, не удаляется при сбое git worktree add' {
        $c = & $script:NewClone
        $wtPath = Join-Path (Join-Path $script:Wts $c.Name) 'feature-busy'
        & $script:Put $wtPath 'чужой файл.txt' 'не трогать'
        { & $script:Make $c.Name 'feature/busy' } | Should -Throw '*git worktree add не удался*'
        & $script:Read $wtPath 'чужой файл.txt' | Should -Be 'не трогать'
        Test-Path -LiteralPath (Join-Path $c.Repo 'README.md') | Should -BeTrue
    }

    It 'новая ветка с -Base берётся от указанной ссылки' {
        $c = & $script:NewClone
        & $script:Git -C $c.Repo checkout -q -b base/x
        & $script:Put $c.Repo 'src/cf/Changed.bsl' 'в base'
        & $script:Git -C $c.Repo commit -q -am 'base' | Out-Null
        & $script:Git -C $c.Repo checkout -q develop
        $r = & $script:Make $c.Name 'feature/based' 'base/x'
        & $script:Git -C $r.Path[0] rev-parse HEAD | Should -Be (& $script:Git -C $c.Repo rev-parse base/x)
        & $script:Read $r.Path[0] 'src/cf/Changed.bsl' | Should -Be 'в base'
        & $script:Git -C $r.Path[0] status --porcelain | Should -BeNullOrEmpty
    }

    It 'по умолчанию новая ветка создаётся от remote/ref_branch' {
        $c = & $script:NewClone
        $r = & $script:Make $c.Name 'feature/default'
        & $script:Git -C $r.Path[0] rev-parse HEAD | Should -Be (& $script:Git -C $c.Repo rev-parse origin/develop)
    }

    It 'существующая локальная ветка подключается, -Base не применяется и об этом предупреждается' {
        $c = & $script:NewClone
        & $script:Git -C $c.Repo branch local/only | Out-Null
        $r = & $script:Make $c.Name 'local/only' 'origin/develop'
        $r.Log | Should -Match 'Base не применён'
        & $script:Git -C $r.Path[0] rev-parse --abbrev-ref HEAD | Should -Be 'local/only'
        & $script:Git -C $r.Path[0] status --porcelain | Should -BeNullOrEmpty
    }

    It 'ветка только на remote подключается с отслеживанием' {
        $c = & $script:NewClone
        & $script:Git -C $c.Repo branch remote/only | Out-Null
        & $script:Git -C $c.Repo push -q origin remote/only | Out-Null
        & $script:Git -C $c.Repo branch -q -D remote/only | Out-Null
        $r = & $script:Make $c.Name 'remote/only'
        & $script:Git -C $r.Path[0] rev-parse --abbrev-ref '@{u}' | Should -Be 'origin/remote/only'
        & $script:Git -C $r.Path[0] status --porcelain | Should -BeNullOrEmpty
    }

    It 'уже существующий worktree: возвращается его путь, ничего не пересоздаётся' {
        $c = & $script:NewClone
        $first = & $script:Make $c.Name 'feature/twice'
        & $script:Put $first.Path[0] 'мой файл.txt' 'работа'
        $second = & $script:Make $c.Name 'feature/twice'
        $second.Path[0] | Should -Be $first.Path[0]
        & $script:Read $second.Path[0] 'мой файл.txt' | Should -Be 'работа'
        $second.Log | Should -Not -Match 'копируются'
    }

    It 'post-checkout выполняется один раз (быстрый путь и обычная выгрузка)' {
        $c = & $script:NewClone
        $hooks = Join-Path $script:Root "hooks-$($c.Name)"
        New-Item -ItemType Directory -Path $hooks | Out-Null
        $log = Join-Path $hooks 'hook.log'
        [System.IO.File]::WriteAllText((Join-Path $hooks 'post-checkout'), "#!/bin/sh`necho `"`$1 `$2 `$3`" >> `"`$(dirname `"`$0`")/hook.log`"`n", [System.Text.UTF8Encoding]::new($false))
        & $script:Git -C $c.Repo config core.hooksPath ($hooks -replace '\\', '/') | Out-Null

        & $script:Make $c.Name 'feature/hook1' | Out-Null
        @(Get-Content -LiteralPath $log).Count | Should -Be 1
        @(Get-Content -LiteralPath $log)[0] | Should -Match '^0{40} [0-9a-f]{40} 1$'

        & $script:Git -C $c.Repo update-index --assume-unchanged README.md | Out-Null
        & $script:Make $c.Name 'feature/hook2' | Out-Null
        @(Get-Content -LiteralPath $log).Count | Should -Be 2
    }

    It '-WhatIf: ничего не создаётся' {
        $c = & $script:NewClone
        $null = & $script:m { param($n) New-EdtWtWorktree -Project $n -Branch 'feature/whatif' -WhatIf } $c.Name *>&1
        Test-Path -LiteralPath (Join-Path (Join-Path $script:Wts $c.Name) 'feature-whatif') | Should -BeFalse
        & $script:Git -C $c.Repo branch --list 'feature/whatif' | Should -BeNullOrEmpty
    }
}


Describe 'edt new (диспетчер)' -Tag 'Slow' {
    BeforeAll {
        $script:C = & $script:NewClone
        $script:Other = & $script:NewClone
    }

    It 'edt new с проектом и веткой: префикс, путь в выводе, worktree наполнен' {
        $r = Invoke-EdtCommand new $script:C.Name T-5 6>$null
        $wt = Join-Path (Join-Path $script:Wts $script:C.Name) 'feature-T-5'
        @($r).Count | Should -Be 1
        $r | Should -Be $wt
        & $script:Git -C $wt rev-parse --abbrev-ref HEAD | Should -Be 'feature/T-5'
        & $script:MTime $wt 'README.md' | Should -Be (& $script:MTime $script:C.Repo 'README.md')
    }

    It 'edt new с одной веткой, без проекта: проект текущего каталога (клон и worktree)' {
        Push-Location -LiteralPath $script:C.Repo
        try { $r = Invoke-EdtCommand new T-6 6>$null } finally { Pop-Location }
        $r | Should -Be (Join-Path (Join-Path $script:Wts $script:C.Name) 'feature-T-6')

        Push-Location -LiteralPath (Join-Path (Join-Path $script:Wts $script:C.Name) 'feature-T-6')
        try { $r = Invoke-EdtCommand new bugfix/q 6>$null } finally { Pop-Location }
        $r | Should -Be (Join-Path (Join-Path $script:Wts $script:C.Name) 'bugfix-q')
    }

    It 'edt new -Base' {
        & $script:Git -C $script:C.Repo branch base/dispatch | Out-Null
        $r = Invoke-EdtCommand new $script:C.Name T-7 -Base base/dispatch 6>$null
        & $script:Git -C $r rev-parse HEAD | Should -Be (& $script:Git -C $script:C.Repo rev-parse base/dispatch)
    }

    It 'edt new --dry-run и -WhatIf: ничего не создаётся' {
        $null = Invoke-EdtCommand new $script:C.Name T-8 --dry-run *>&1
        $null = Invoke-EdtCommand new $script:C.Name T-9 -WhatIf *>&1
        foreach ($n in 'feature-T-8', 'feature-T-9') {
            Test-Path -LiteralPath (Join-Path (Join-Path $script:Wts $script:C.Name) $n) | Should -BeFalse
        }
        & $script:Git -C $script:C.Repo branch --list 'feature/T-8' 'feature/T-9' | Should -BeNullOrEmpty
    }

    It 'без проекта и вне клона: понятная ошибка; без ветки и с лишним: использование' {
        $plain = Join-Path $script:Root 'plain'
        New-Item -ItemType Directory -Path $plain -Force | Out-Null
        Push-Location -LiteralPath $plain
        try { { Invoke-EdtCommand new T-1 } | Should -Throw '*Проект не определён*edt new my-project*' } finally { Pop-Location }
        { Invoke-EdtCommand new } | Should -Throw '*Использование: edt new*'
        { Invoke-EdtCommand new a b c } | Should -Throw '*Использование: edt new*'
        { Invoke-EdtCommand new nonexistent T-1 } | Should -Throw '*не зарегистрирован*'
        { Invoke-EdtCommand new $script:C.Name T-1 -Refresh } | Should -Throw "*Неизвестный ключ*"
    }

    It 'edt open с проектом и веткой создаёт недостающий worktree тем же быстрым способом' {
        Mock -ModuleName EdtWorktree Invoke-EdtWorktreeOpen {}
        Mock -ModuleName EdtWorktree Test-EdtWtInteractive { $false }
        Invoke-EdtCommand open $script:Other.Name T-10 -NoGui 6>$null
        $wt = Join-Path (Join-Path $script:Wts $script:Other.Name) 'feature-T-10'
        & $script:MTime $wt 'README.md' | Should -Be (& $script:MTime $script:Other.Repo 'README.md')
        & $script:Git -C $wt status --porcelain | Should -BeNullOrEmpty
    }
}
