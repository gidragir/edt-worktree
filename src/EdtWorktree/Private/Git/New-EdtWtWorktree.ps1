function New-EdtWtWorktree {
    <#
      Создаёт (или находит) git worktree ветки. fetch и prune, затем по порядку:
      существующий worktree ветки, локальная ветка, ветка на remote (с
      отслеживанием), новая ветка от <remote>/<ref_branch> проекта.
      Каталог: <worktrees_root>\<проект>\<имя ветки с / -> ->.
      Worktree создаётся без выгрузки файлов (--no-checkout), каталог наполняет
      Initialize-EdtWtWorktreeFiles: копией файлов клона с датами, если клон
      подходит. Не наполненный до конца worktree удаляется. В поток выводится
      только путь.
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

    $remote = Get-EdtWtProperty $cfg.git 'remote' 'origin'
    $wtPath = Join-Path (Join-Path $cfg.paths.worktrees_root $Project) (ConvertTo-EdtWtSafeName $Branch)

    if (-not $PSCmdlet.ShouldProcess($wtPath, "Создать git worktree ветки $Branch")) {
        return $wtPath
    }

    Write-Host "==> Worktree ветки: $Branch" -ForegroundColor Cyan
    Invoke-EdtWtGit -C $repo fetch $remote 2>&1 | Out-Null
    Invoke-EdtWtGit -C $repo worktree prune 2>&1 | Out-Null

    $existing = Get-EdtWtWorktreePathForBranch -RepoPath $repo -Branch $Branch
    if ($existing) {
        Write-Host "    Worktree ветки уже есть: $existing" -ForegroundColor Gray
        if ($Base) { Write-Host "    [warn] Ветка $Branch уже есть: -Base не применён." -ForegroundColor Yellow }
        return $existing
    }

    Invoke-EdtWtGit -C $repo show-ref --verify --quiet "refs/heads/$Branch"
    if ($LASTEXITCODE -eq 0) {
        Write-Host "    Локальная ветка $Branch подключается." -ForegroundColor Gray
        if ($Base) { Write-Host "    [warn] Ветка $Branch уже есть: -Base не применён." -ForegroundColor Yellow }
        $out = Invoke-EdtWtGit -C $repo worktree add --no-checkout $wtPath $Branch 2>&1
    } else {
        Invoke-EdtWtGit -C $repo show-ref --verify --quiet "refs/remotes/$remote/$Branch"
        if ($LASTEXITCODE -eq 0) {
            Write-Host "    Ветка $remote/$Branch подключается с отслеживанием." -ForegroundColor Gray
            if ($Base) { Write-Host "    [warn] Ветка $Branch уже есть на ${remote}: -Base не применён." -ForegroundColor Yellow }
            $out = Invoke-EdtWtGit -C $repo worktree add --no-checkout --track -b $Branch $wtPath "$remote/$Branch" 2>&1
        } else {
            if (-not $Base) { $Base = "$remote/" + (Get-EdtWtProperty $projDef 'ref_branch' 'pre-prod') }
            Write-Host "    Ветка создаётся от $Base." -ForegroundColor Gray
            $out = Invoke-EdtWtGit -C $repo worktree add --no-checkout -b $Branch $wtPath $Base 2>&1
        }
    }

    if ($LASTEXITCODE -ne 0) {
        throw "git worktree add не удался: $out"
    }

    # Каталог создан этим вызовом: если наполнить его не удалось (ошибка, Ctrl+C),
    # worktree удаляется, иначе повторный вызов нашёл бы его пустым. Ветка остаётся.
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
