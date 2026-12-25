# ==============================================================================
# Сервис проектов, контекста и git worktree (слой Project)
# Зависимости: Common, Interaction, Git, Config, Eclipse, Edt
# ==============================================================================

function Resolve-EdtWtProjectFromPath {
    <#
      Проект по каталогу: клон или любой его worktree. Клон определяется по
      git rev-parse --git-common-dir (родитель '.git'); его родитель должен быть
      repos_root. Возвращает Name, RepoPath, Registered либо $null.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][EdtConfig]$Config
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $null }
    $full = [IO.Path]::GetFullPath($Path)

    $commonOut = @(Invoke-EdtWtGit -C $full rev-parse --git-common-dir 2>$null)
    if ($LASTEXITCODE -ne 0 -or $commonOut.Count -eq 0 -or -not $commonOut[0]) { return $null }

    $common = ([string]$commonOut[0]).Replace('/', '\')
    if (-not [IO.Path]::IsPathRooted($common)) { $common = Join-Path $full $common }
    $common = [IO.Path]::GetFullPath($common).TrimEnd('\')

    $clone = ((Split-Path -Leaf $common) -eq '.git') ? (Split-Path -Parent $common) : $common
    $parent = Split-Path -Parent $clone
    $reposRoot = $Config.paths?.repos_root
    if (-not $reposRoot -or -not (Test-EdtWtSamePath -A $parent -B $reposRoot)) { return $null }

    $name = Split-Path -Leaf $clone
    $registered = ($null -ne $Config.projects) -and $Config.projects.ContainsKey($name)
    return [PSCustomObject]@{
        Name       = $name
        RepoPath   = $clone
        Registered = [bool]$registered
    }
}

function Resolve-EdtWtExtensionRef {
    <#
      Сопоставляет ссылку (имя папки 'cfe_ad' либо относительный путь 'src/cfe_ad')
      с найденным EDT-проектом и возвращает его RelPath. Неизвестное или
      неоднозначное имя - ошибка со списком найденных.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyCollection()][object[]]$Found = @(),
        [Parameter(Mandatory)][string]$Ref
    )

    $Found = @($Found)
    $norm = $Ref.Trim().Replace('\', '/').Trim('/')
    $list = $Found.Count ? (($Found | ForEach-Object { "$(Split-Path $_.RelPath -Leaf) ($($_.RelPath))" }) -join ', ') : 'ничего'

    $byPath = @($Found | Where-Object { $_.RelPath -ieq $norm })
    if ($byPath.Count -eq 1) { return [string]$byPath[0].RelPath }

    $byLeaf = @($Found | Where-Object { (Split-Path $_.RelPath -Leaf) -ieq $norm })
    if ($byLeaf.Count -eq 1) { return [string]$byLeaf[0].RelPath }
    if ($byLeaf.Count -gt 1) {
        throw "Имя '$Ref' неоднозначно: подходят $(($byLeaf.RelPath) -join ', '). Укажите относительный путь."
    }
    throw "Проект EDT '$Ref' не найден в клоне. Найдены: $list."
}

function Get-EdtWtWorkspaceTitle {
    <#
      Формирует заголовок рабочей области для EDT по шаблону:
      <проект>-<тикет без настроенного git.branch_prefix>.
      Для эталона используется <проект>-<ref_branch>.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][EdtContext]$Context,
        [string]$WorkspaceDir
    )

    $project = $Context.ProjectName ?? ''
    $wsDir = $WorkspaceDir ? $WorkspaceDir : ($Context.WorkspaceDir ?? '')
    $refNames = @(
        $script:EdtWtReferenceDirName
        "$($script:EdtWtReferenceDirName)$($script:EdtWtReferenceBuildingSuffix)"
    )
    $isRef = ($wsDir -and ((Split-Path -Leaf $wsDir) -in $refNames)) -or (-not $WorkspaceDir -and $Context.IsReference)

    $raw = if ($isRef) {
        $Context.Project?.ref_branch ?? ''
    } elseif ($Context.Branch -and $Context.Branch -ne 'HEAD') {
        $Context.Branch
    } else {
        $Context.WorktreeName ?? ''
    }

    $prefix = ($null -ne $Context.Config -and $null -ne $Context.Config.git -and $null -ne $Context.Config.git.branch_prefix) ?
        [string]$Context.Config.git.branch_prefix : 'feature/'

    $ticketRaw = $raw
    if (-not $isRef -and $prefix) {
        $trimmedPrefix = $prefix.TrimEnd('/', '-', '_')
        if ($trimmedPrefix) {
            $hasTrailingSep = ($trimmedPrefix.Length -lt $prefix.Length)
            $pattern = ($trimmedPrefix -split '[/\-_]' | ForEach-Object { [regex]::Escape($_) }) -join '[/\-_]'
            $regex = $hasTrailingSep ? "(?i)^${pattern}[/\-_]" : "(?i)^${pattern}"
            $ticketRaw = $raw -replace $regex, ''
        }
    }
    $ticket = $ticketRaw.Replace('/', '-').Trim('-')

    if (-not $ticket) { return $project }
    if (-not $project) { return $ticket }
    return "$project-$ticket"
}

function Get-EdtWtContext {
    <#
      Собирает типизированный контекст [EdtContext] текущего worktree: проект,
      пути рабочей области и эталона, ветку, конфигурацию и расширения.
      Не выполняет поиск 1cedtcli — инструменты EDT определяются лениво.
    #>
    [CmdletBinding()]
    [OutputType([EdtContext])]
    param(
        [string]$Path,
        [string]$ProjectName
    )

    $cfg = Get-EdtWtConfig
    $reposRoot = $cfg.paths.repos_root

    $startPath = $Path ? $Path : (Get-Location).Path
    $resolved = Resolve-EdtWtProjectFromPath -Path $startPath -Config $cfg
    if (-not $resolved -and $ProjectName -and -not $Path) {
        $startPath = Join-Path $reposRoot $ProjectName
        $resolved = Resolve-EdtWtProjectFromPath -Path $startPath -Config $cfg
    }
    if (-not $resolved) {
        throw "Каталог '$startPath' не относится к клону из repos_root ($reposRoot). Перейдите в клон проекта или его worktree либо укажите -ProjectName."
    }

    $resolvedName = $ProjectName ? $ProjectName : $resolved.Name
    $projDef = Get-EdtWtProjectDef -Config $cfg -Name $resolvedName

    $topLevelOut = @(Invoke-EdtWtGit -C $startPath rev-parse --show-toplevel 2>$null)
    if ($LASTEXITCODE -ne 0 -or $topLevelOut.Count -eq 0 -or -not $topLevelOut[0]) {
        throw "Каталог '$startPath' не находится внутри git-репозитория."
    }
    $topLevel = ([string]$topLevelOut[0]).Replace('/', '\')

    $branchOut = @(Invoke-EdtWtGit -C $startPath rev-parse --abbrev-ref HEAD 2>$null)
    $branch = ($LASTEXITCODE -eq 0 -and $branchOut.Count -gt 0) ? ([string]$branchOut[0]).Trim() : ''

    $cloneDir = ($resolvedName -ne $resolved.Name) ? (Join-Path $reposRoot $resolvedName) : $resolved.RepoPath
    $worktreeName = ($branch -and $branch -ne 'HEAD') ? (ConvertTo-EdtWtSafeName $branch) : (ConvertTo-EdtWtSafeName (Split-Path -Leaf $topLevel))

    $workspacesRoot = ($cfg.paths.workspaces_root ?? '').Replace('/', '\')
    $projectWsRoot = Join-Path $workspacesRoot $resolvedName
    $workspaceDir = Join-Path $projectWsRoot $worktreeName
    $referenceDir = Join-Path $projectWsRoot $script:EdtWtReferenceDirName

    return [EdtContext]@{
        ProjectName  = $resolvedName
        Project      = $projDef
        WorktreePath = $topLevel
        WorktreeName = $worktreeName
        Branch       = $branch
        WorkspaceDir = $workspaceDir
        ReferenceDir = $referenceDir
        CloneDir     = $cloneDir
        IsClone      = Test-EdtWtSamePath -A $topLevel -B $cloneDir
        IsReference  = Test-EdtWtSamePath -A $workspaceDir -B $referenceDir
        CfProject    = $projDef.cf_project ? $projDef.cf_project : 'src/cf'
        Extensions   = [string[]]@($projDef.extensions | Where-Object { $_ })
        Config       = $cfg
    }
}

function New-EdtWtWorktree {
    <#
      Создаёт (или находит) git worktree ветки. fetch и prune, затем по порядку:
      существующий worktree ветки, локальная ветка, ветка на remote (с
      отслеживанием), новая ветка от <remote>/<ref_branch> проекта.
      Каталог: <worktrees_root>\<проект>\<безопасное имя ветки>.
      Worktree создаётся через --no-checkout, наполняется Initialize-EdtWtWorktreeFiles.
      При сбое наполнения удаляется только worktree, созданный этим вызовом.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Project,
        [Parameter(Mandatory)][string]$Branch,
        [string]$Base
    )

    $cfg = Get-EdtWtConfig
    $projDef = Get-EdtWtProjectDef -Config $cfg -Name $Project
    $repo = Join-Path $cfg.paths.repos_root $Project
    if (-not (Test-Path -LiteralPath $repo)) {
        throw "Каталог проекта не найден: $repo"
    }

    $remote = $cfg.git.remote ? $cfg.git.remote : 'origin'
    $wtPath = Join-Path $cfg.paths.worktrees_root $Project (ConvertTo-EdtWtSafeName $Branch)

    if (-not $PSCmdlet.ShouldProcess($wtPath, "Создать git worktree ветки $Branch")) {
        return $wtPath
    }

    Write-Host "==> Worktree ветки: $Branch" -ForegroundColor Cyan
    $fetchOut = Invoke-EdtWtGit -C $repo fetch $remote 2>&1
    if ($LASTEXITCODE -ne 0) {
        $baseRef = $Base ? $Base : "$remote/$($projDef.ref_branch)"
        $commitInfo = (Invoke-EdtWtGit -C $repo log -1 '--format=%h %cs' $baseRef 2>$null | Select-Object -First 1)
        if ($LASTEXITCODE -ne 0 -or -not $commitInfo) {
            $commitInfo = (Invoke-EdtWtGit -C $repo log -1 '--format=%h %cs' HEAD 2>$null | Select-Object -First 1)
        }
        $detail = $commitInfo ? " (локальная база: $commitInfo)" : ''
        $fetchMsg = (($fetchOut | Out-String).Trim() -split '\r?\n' | Select-Object -First 1)
        $fetchSuffix = $fetchMsg ? " $fetchMsg" : ''
        Write-Warning "Не удалось обновить '$remote' (офлайн?)$detail. Продолжаем по локальным данным.$fetchSuffix"
    }
    Invoke-EdtWtGit -C $repo worktree prune 2>&1 | Out-Null

    $existing = Get-EdtWtWorktreePathForBranch -RepoPath $repo -Branch $Branch
    if ($existing) {
        Write-Host "    Worktree ветки уже есть: $existing" -ForegroundColor Gray
        if ($Base) { Write-Host "    [warn] Ветка $Branch уже есть: -Base не применён." -ForegroundColor Yellow }
        return $existing
    }

    $gitArgs = $null
    Invoke-EdtWtGit -C $repo show-ref --verify --quiet "refs/heads/$Branch"
    if ($LASTEXITCODE -eq 0) {
        Write-Host "    Локальная ветка $Branch подключается." -ForegroundColor Gray
        if ($Base) { Write-Host "    [warn] Ветка $Branch уже есть: -Base не применён." -ForegroundColor Yellow }
        $gitArgs = @('worktree', 'add', '--no-checkout', $wtPath, $Branch)
    } else {
        Invoke-EdtWtGit -C $repo show-ref --verify --quiet "refs/remotes/$remote/$Branch"
        if ($LASTEXITCODE -eq 0) {
            Write-Host "    Ветка $remote/$Branch подключается с отслеживанием." -ForegroundColor Gray
            if ($Base) { Write-Host "    [warn] Ветка $Branch уже есть на ${remote}: -Base не применён." -ForegroundColor Yellow }
            $gitArgs = @('worktree', 'add', '--no-checkout', '--track', '-b', $Branch, $wtPath, "$remote/$Branch")
        } else {
            $refBranch = $projDef.ref_branch ? $projDef.ref_branch : 'pre-prod'
            $resolvedBase = $Base ? $Base : "$remote/$refBranch"
            Write-Host "    Ветка создаётся от $resolvedBase." -ForegroundColor Gray
            $gitArgs = @('worktree', 'add', '--no-checkout', '-b', $Branch, $wtPath, $resolvedBase)
        }
    }

    $out = Invoke-EdtWtGit -C $repo @gitArgs 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw [EdtGitException]::new("git worktree add не удался: $out", $LASTEXITCODE, ($gitArgs -join ' '), ($out -join "`n"))
    }

    # Удаляем только worktree, созданный этим вызовом, если наполнение не завершилось.
    $filled = $false
    try {
        Initialize-EdtWtWorktreeFiles -RepoPath $repo -WorktreePath $wtPath | Out-Null
        $filled = $true
    } finally {
        if (-not $filled) {
            Invoke-EdtWtGit -C $repo worktree remove --force $wtPath 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) {
                Write-Host "    [warn] Не удалось удалить недостроенный worktree: $wtPath" -ForegroundColor Yellow
            }
        }
    }

    Write-Host "    ✓ Worktree создан: $wtPath" -ForegroundColor Green
    return $wtPath
}

function Get-EdtWtWorktreeDir {
    <#
      Каталог worktree ветки. Короткое имя дополняется git.branch_prefix, полное
      (со слешем) берётся как есть. Сначала спрашивается git, затем проверяется
      ожидаемый путь; при -CreateIfMissing недостающий worktree создаётся.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Project,
        [Parameter(Mandatory)][string]$Branch,
        [switch]$CreateIfMissing
    )

    $cfg = Get-EdtWtConfig
    $full = Resolve-EdtWtBranchName -Name $Branch -Prefix ($cfg.git.branch_prefix ?? '')
    $repo = Join-Path $cfg.paths.repos_root $Project
    if (-not (Test-Path -LiteralPath $repo)) { throw "Каталог проекта не найден: $repo" }

    $existing = Get-EdtWtWorktreePathForBranch -RepoPath $repo -Branch $full
    if ($existing -and (Test-Path -LiteralPath $existing)) { return $existing }

    $path = Join-Path $cfg.paths.worktrees_root $Project (ConvertTo-EdtWtSafeName $full)
    if (Test-Path -LiteralPath $path) { return $path }

    if ($CreateIfMissing) {
        return (New-EdtWtWorktree -Project $Project -Branch $full)
    }

    throw "Worktree не найден: ветка '$full' проекта '$Project' (ожидался $path)"
}

function Resolve-EdtWtTarget {
    <#
      Определяет, над чем работать, по позиционным аргументам и текущему каталогу.
      Возвращает Path (где выполнять; $null - текущий каталог), ProjectName,
      Branch (полное имя ветки) и Extensions (для add).
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter()][AllowEmptyCollection()][string[]]$Positional,

        [Parameter(Mandatory)][ValidateSet('open', 'new', 'warmup', 'add', 'remove')]
        [string]$Command
    )

    $items = @($Positional | Where-Object { $_ })
    $cfg = Get-EdtWtConfig
    $prefix = $cfg.git.branch_prefix ?? ''

    $result = [PSCustomObject]@{
        Path        = $null
        ProjectName = $null
        Branch      = $null
        Extensions  = @()
    }

    switch ($Command) {
        'warmup' {
            if ($items.Count -gt 1) {
                throw [EdtUsageException]::new("Лишние аргументы: $(($items | Select-Object -Skip 1) -join ', '). Использование: edt warmup [проект]")
            }
            if ($items.Count -eq 1) {
                Get-EdtWtProjectDef -Config $cfg -Name $items[0] | Out-Null
                $result.ProjectName = $items[0]
                $result.Path = Join-Path $cfg.paths.repos_root $items[0]
                if (-not (Test-Path -LiteralPath $result.Path)) {
                    throw "Каталог проекта не найден: $($result.Path)"
                }
            }
        }

        'add' {
            $result.Extensions = $items
        }

        'remove' {
            if ($items.Count -gt 2) {
                throw [EdtUsageException]::new("Лишние аргументы: $(($items | Select-Object -Skip 2) -join ', '). Использование: edt remove [проект] [ветка]")
            }
            $projectGiven = ($items.Count -gt 0) -and ($null -ne $cfg.projects) -and $cfg.projects.ContainsKey($items[0])
            if ($projectGiven) {
                if ($items.Count -lt 2) {
                    throw [EdtUsageException]::new("Не указана ветка. Пример: edt remove $($items[0]) TASK-123")
                }
                $result.ProjectName = $items[0]
                $result.Branch = Resolve-EdtWtBranchName -Name $items[1] -Prefix $prefix
                $result.Path = Get-EdtWtWorktreeDir -Project $items[0] -Branch $result.Branch
            } elseif ($items.Count -eq 2) {
                Get-EdtWtProjectDef -Config $cfg -Name $items[0] | Out-Null
            } elseif ($items.Count -eq 1) {
                $result.Branch = Resolve-EdtWtBranchName -Name $items[0] -Prefix $prefix
            }
        }

        'new' {
            if ($items.Count -eq 0 -or $items.Count -gt 2) {
                throw [EdtUsageException]::new('Использование: edt new [проект] <ветка> [-Base <ссылка>]. Пример: edt new my-project TASK-123')
            }
            if ($items.Count -eq 2) {
                $project = $items[0]
                $name = $items[1]
            } else {
                $name = $items[0]
                $resolved = Resolve-EdtWtProjectFromPath -Path (Get-Location).Path -Config $cfg
                if (-not $resolved) {
                    throw [EdtUsageException]::new("Проект не определён: текущий каталог не клон и не worktree проекта из repos_root. Укажите проект: edt new my-project $name")
                }
                $project = $resolved.Name
            }
            Get-EdtWtProjectDef -Config $cfg -Name $project | Out-Null
            $result.ProjectName = $project
            $result.Branch = Resolve-EdtWtBranchName -Name $name -Prefix $prefix
        }

        'open' {
            if ($items.Count -gt 2) {
                throw [EdtUsageException]::new("Лишние аргументы: $(($items | Select-Object -Skip 2) -join ', '). Использование: edt open [проект ветка]")
            }
            if ($items.Count -gt 0) {
                Get-EdtWtProjectDef -Config $cfg -Name $items[0] | Out-Null
                if ($items.Count -lt 2) {
                    throw [EdtUsageException]::new("Не указана ветка. Пример: edt open $($items[0]) TASK-123")
                }
                $result.ProjectName = $items[0]
                $result.Branch = Resolve-EdtWtBranchName -Name $items[1] -Prefix $prefix
                $result.Path = Get-EdtWtWorktreeDir -Project $items[0] -Branch $result.Branch -CreateIfMissing
            }
        }
    }

    return $result
}
