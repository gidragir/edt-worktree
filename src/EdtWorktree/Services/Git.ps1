# ==============================================================================
# Сервис Git (EdtWorktree v5.0)
# Зависимости слоя: Common, Interaction.
# Прямой вызов git допускается только в Invoke-EdtWtGit.
# Прямой вызов robocopy запрещён — используется Invoke-EdtWtRobocopy.
# ==============================================================================

function Invoke-EdtWtGit {
    <#
      Выполняет git с принудительной установкой кодировки вывода UTF-8 и флагом core.quotepath=false.
      Предотвращает искажение путей и веток с кириллицей (cp866/кракозябры).
    #>
    $prevEnc = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
        & git -c core.quotepath=false @args
    } finally {
        [Console]::OutputEncoding = $prevEnc
    }
}

function Invoke-EdtWtGitChecked {
    <#
      Выполняет git через Invoke-EdtWtGit. При ненулевом коде возврата бросает
      [EdtGitException] с кодом, аргументами и выводом. При успехе возвращает
      строки stdout (предупреждения из stderr отфильтровываются).
    #>
    [OutputType([string[]])]
    param(
        [Parameter(Mandatory, ValueFromRemainingArguments)][string[]]$GitArgs
    )

    $allOut = @(Invoke-EdtWtGit @GitArgs 2>&1)
    $code = $LASTEXITCODE
    if ($code -ne 0) {
        $text = ($allOut | ForEach-Object { "$_" }) -join "`n"
        $argStr = $GitArgs -join ' '
        $msg = [string]::IsNullOrWhiteSpace($text) ?
            "git $argStr завершился с кодом $code" :
            "git $argStr завершился с кодом ${code}: $text"
        throw [EdtGitException]::new($msg, $code, $argStr, $text)
    }

    return @($allOut | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] } | ForEach-Object { "$_" })
}

function Get-EdtWtWorktreeList {
    <#
      Единый разбор `git worktree list --porcelain` в массив [EdtWorktreeInfo].
      Нет каталога/файла .git в RepoPath — пустой список.
    #>
    [CmdletBinding()]
    [OutputType([EdtWorktreeInfo[]])]
    param(
        [Parameter(Mandatory)][string]$RepoPath
    )

    if (-not (Test-Path -LiteralPath (Join-Path $RepoPath '.git'))) {
        return [EdtWorktreeInfo[]]@()
    }

    $lines = @(Invoke-EdtWtGit -C $RepoPath worktree list --porcelain 2>$null)
    if ($LASTEXITCODE -ne 0 -or $lines.Count -eq 0) {
        return [EdtWorktreeInfo[]]@()
    }

    $list = [System.Collections.Generic.List[EdtWorktreeInfo]]::new()
    [EdtWorktreeInfo]$current = $null

    foreach ($line in $lines) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            if ($null -ne $current) {
                $list.Add($current)
                $current = $null
            }
            continue
        }

        if ($line -match '^worktree\s+(.+)$') {
            if ($null -ne $current) { $list.Add($current) }
            $current = [EdtWorktreeInfo]::new()
            $current.Path = $Matches[1] -replace '/', '\'
            continue
        }

        if ($null -eq $current) { continue }

        if ($line -match '^HEAD\s+(.+)$') {
            $current.Head = $Matches[1].Trim()
        } elseif ($line -match '^branch\s+refs/heads/(.+)$') {
            $current.Branch = $Matches[1]
        } elseif ($line -eq 'bare') {
            $current.IsBare = $true
        } elseif ($line -eq 'detached') {
            $current.IsDetached = $true
        } elseif ($line -match '^locked(?:\s+.*)?$') {
            $current.IsLocked = $true
        } elseif ($line -match '^prunable(?:\s+.*)?$') {
            $current.IsPrunable = $true
        }
    }

    if ($null -ne $current) { $list.Add($current) }
    return $list.ToArray()
}

function Get-EdtWtWorktreeMap {
    <#
      Worktree клона по именам их рабочих областей (ветка, без ветки — имя каталога):
      имя -> @{ Path; Branch } (у отсоединённого HEAD Branch = $null).
      Нет клона — пустая таблица.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)][string]$RepoPath
    )

    $map = @{}
    foreach ($wt in (Get-EdtWtWorktreeList -RepoPath $RepoPath)) {
        if ($wt.Branch) {
            $map[(ConvertTo-EdtWtSafeName $wt.Branch)] = [pscustomobject]@{
                Path   = $wt.Path
                Branch = $wt.Branch
            }
        } elseif ($wt.IsDetached -and $wt.Path) {
            $map[(ConvertTo-EdtWtSafeName (Split-Path -Leaf $wt.Path))] = [pscustomobject]@{
                Path   = $wt.Path
                Branch = $null
            }
        }
    }
    return $map
}

function Get-EdtWtWorktreePathForBranch {
    <#
      Возвращает путь worktree для указанной ветки или $null, если не найден.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$Branch
    )

    foreach ($wt in (Get-EdtWtWorktreeList -RepoPath $RepoPath)) {
        if ($wt.Branch -eq $Branch) { return $wt.Path }
    }
    return $null
}

function Get-EdtWtChangedFiles {
    <#
      Файлы рабочего каталога, отличающиеся от коммита (закоммиченные и
      незакоммиченные правки): множество путей от корня репозитория.
      Ошибка git (нет такого коммита) — $null.
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Generic.HashSet[string]])]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$Commit
    )

    $files = @(Invoke-EdtWtGit -C $RepoPath diff --no-ext-diff --no-renames --name-only $Commit 2>$null)
    if ($LASTEXITCODE -ne 0) { return $null }
    return , [System.Collections.Generic.HashSet[string]]::new([string[]]$files, [System.StringComparer]::Ordinal)
}

function Get-EdtWtGitIndexPath {
    <#
      Полный путь индекса каталога (клона или worktree). В worktree `.git` — файл,
      индекс лежит в .git\worktrees\<имя>, поэтому путь спрашивается у git.
      Нет репозитория — $null.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Path
    )

    $p = Invoke-EdtWtGit -C $Path rev-parse --git-path index 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $p) { return $null }
    $p = ([string]@($p)[0]) -replace '/', '\'
    if (-not [System.IO.Path]::IsPathRooted($p)) { $p = Join-Path $Path $p }
    return [System.IO.Path]::GetFullPath($p)
}

function Get-EdtWtSourceTimes {
    <#
      Даты изменения файлов EDT-проектов клона, содержимое которых совпадает с
      указанным коммитом: словарь "путь от корня клона" -> ticks UTC. Файлы вне
      проектов, неотслеживаемые и изменённые относительно коммита не входят.
      Нет такого коммита или git завершился с ошибкой — $null.
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Generic.Dictionary[string, long]])]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$Commit
    )

    $tracked = @(Invoke-EdtWtGit -C $RepoPath ls-tree -r --name-only $Commit 2>$null)
    if ($LASTEXITCODE -ne 0) { return $null }
    $changed = Get-EdtWtChangedFiles -RepoPath $RepoPath -Commit $Commit
    if ($null -eq $changed) { return $null }

    $roots = @($tracked -match '(^|/)\.project$' | ForEach-Object { [regex]::Escape($_.Substring(0, $_.Length - '.project'.Length)) })
    $times = [System.Collections.Generic.Dictionary[string, long]]::new([System.StringComparer]::Ordinal)
    if ($roots.Count -eq 0) { return , $times }

    $inProject = [regex]::new("^(?:$($roots -join '|'))")
    $missing = [System.IO.File]::GetLastWriteTimeUtc((Join-Path $RepoPath ([guid]::NewGuid().ToString('N')))).Ticks

    foreach ($rel in $tracked) {
        if (-not $inProject.IsMatch($rel) -or $changed.Contains($rel)) { continue }
        $ticks = [System.IO.File]::GetLastWriteTimeUtc((Join-Path $RepoPath $rel)).Ticks
        if ($ticks -ne $missing) { $times[$rel] = $ticks }
    }
    return , $times
}

function Get-EdtWtFastCopyBlocker {
    <#
      Можно ли взять клон за основу нового worktree (копия файлов и индекса).
      Возвращает причину отказа одной строкой, пустая строка — можно. Клон только
      читается.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$RepoPath
    )

    $index = Get-EdtWtGitIndexPath -Path $RepoPath
    if (-not $index -or -not (Test-Path -LiteralPath $index -PathType Leaf)) { return 'у клона нет индекса' }

    $shared = Invoke-EdtWtGit -C $RepoPath rev-parse --shared-index-path 2>$null
    if ($LASTEXITCODE -ne 0) { return 'не удалось проверить, разделён ли индекс клона' }
    if ((@($shared) -join '').Trim()) { return 'индекс клона разделён (split index)' }

    $fsmonitor = Invoke-EdtWtGit -C $RepoPath config --get core.fsmonitor 2>$null
    if ($LASTEXITCODE -eq 0 -and ((@($fsmonitor) -join '').Trim() -notmatch '^(|false|0|no|off)$')) {
        return 'в клоне включён core.fsmonitor'
    }

    # Строка: <метка> <режим> <хеш> <стадия>\t<путь>; метка H — обычная запись.
    $listing = Invoke-EdtWtGit -C $RepoPath ls-files -v -s -z 2>$null
    if ($LASTEXITCODE -ne 0) { return 'не удалось прочитать индекс клона (git ls-files)' }
    foreach ($entry in ((@($listing) -join "`n") -split "`0")) {
        if (-not $entry.Trim()) { continue }
        if (-not $entry.StartsWith('H ')) { return 'в индексе клона есть записи skip-worktree, assume-unchanged или конфликт' }
        if ($entry.Substring(2).StartsWith('160000 ')) { return 'в клоне есть подмодули' }
    }
    return ''
}

function Copy-EdtWtCloneFiles {
    <#
      Шаги 2-4 быстрого создания worktree: копия индекса клона (первой, с его
      датой), копия отслеживаемых файлов вместе с датами через Invoke-EdtWtRobocopy,
      обновление индекса. Неотслеживаемое в клоне не копируется. Клон только читается.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$WorktreePath
    )

    $srcIndex = Get-EdtWtGitIndexPath -Path $RepoPath
    $dstIndex = Get-EdtWtGitIndexPath -Path $WorktreePath
    if (-not $srcIndex -or -not $dstIndex) { throw 'не удалось определить путь индекса' }

    # Список неотслеживаемого читается до копирования индекса: сбой здесь ничего не оставляет.
    $others = Invoke-EdtWtGit -C $RepoPath ls-files --others --directory -z 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'git ls-files --others не удался' }
    $excludeDirs = [System.Collections.Generic.List[string]]::new()
    $excludeFiles = [System.Collections.Generic.List[string]]::new()
    $excludeDirs.Add((Join-Path $RepoPath '.git'))
    foreach ($rel in ((@($others) -join "`n") -split "`0")) {
        if (-not $rel) { continue }
        $full = Join-Path $RepoPath ($rel.TrimEnd('/') -replace '/', '\')
        if ($rel.EndsWith('/')) { $excludeDirs.Add($full) } else { $excludeFiles.Add($full) }
    }

    # Исключения идут в командной строке: список длиннее предела Windows — обычная выгрузка.
    $size = 0
    foreach ($p in @($excludeDirs) + @($excludeFiles)) { $size += $p.Length + 3 }
    if ($size -gt 24000) { throw 'неотслеживаемых файлов слишком много для командной строки robocopy' }

    $srcTime = [System.IO.File]::GetLastWriteTimeUtc($srcIndex)
    [System.IO.File]::Copy($srcIndex, $dstIndex, $true)
    [System.IO.File]::SetLastWriteTimeUtc($dstIndex, $srcTime)

    $code = Invoke-EdtWtRobocopy -Source $RepoPath -Destination $WorktreePath -ExcludeDirs $excludeDirs.ToArray() -ExcludeFiles $excludeFiles.ToArray()
    if ($code -ge 8) { throw "robocopy завершился с кодом $code" }

    # Файл, у которого не совпали служебные отметки, сохраняет дату, если содержимое то же.
    Invoke-EdtWtGit -C $WorktreePath update-index -q --refresh 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "git update-index --refresh завершился с кодом $LASTEXITCODE" }
}

function Initialize-EdtWtWorktreeFiles {
    <#
      Наполняет worktree, только что созданный `git worktree add --no-checkout`.
      Если клон подходит — копирует файлы и индекс, иначе или при сбое выполняет
      обычный `git reset --hard`. Затем запускает хук post-checkout.
      Выполнять только в worktree, созданном этим же вызовом: при откате каталог очищается.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$WorktreePath
    )

    $reason = Get-EdtWtFastCopyBlocker -RepoPath $RepoPath
    if (-not $reason) {
        Write-Host '    Файлы и индекс копируются из клона.' -ForegroundColor Gray
        try {
            Copy-EdtWtCloneFiles -RepoPath $RepoPath -WorktreePath $WorktreePath
        } catch {
            $reason = $_.Exception.Message
        }
    }

    if ($reason) {
        Write-Host "    Обычная выгрузка файлов: $reason." -ForegroundColor Yellow
        # Убрать всё, что успела скопировать быстрая ветка: индекс и файлы.
        # Только если это worktree (в нём .git — файл): чужой каталог не очищается.
        $index = Get-EdtWtGitIndexPath -Path $WorktreePath
        if ($index) { Remove-Item -LiteralPath $index -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath (Join-Path $WorktreePath '.git') -PathType Leaf) {
            Get-ChildItem -LiteralPath $WorktreePath -Force |
                Where-Object Name -ne '.git' |
                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    $null = Invoke-EdtWtGitChecked -C $WorktreePath reset --hard -q

    $headLines = @(Invoke-EdtWtGit -C $WorktreePath rev-parse HEAD 2>$null)
    $head = ($headLines.Count -gt 0) ? [string]$headLines[0] : ''
    if ($LASTEXITCODE -eq 0 -and $head) {
        # '--' в кавычках: иначе PowerShell съест его как конец параметров функции.
        Invoke-EdtWtGit -C $WorktreePath hook run --ignore-missing post-checkout '--' ('0' * $head.Length) $head 1 2>&1 |
            ForEach-Object { Write-Host "    $_" }
        if ($LASTEXITCODE -ne 0) {
            Write-Host "    [warn] Хук post-checkout завершился с кодом $LASTEXITCODE." -ForegroundColor Yellow
        }
    }
}

function Resolve-EdtWtBranchName {
    <#
      Полное имя ветки: имя со слешем (feature/TASK-1, bugfix/x) остаётся как
      есть, короткое (TASK-1) дополняется префиксом git.branch_prefix.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Prefix
    )

    return $Name.Contains('/') ? $Name : ($Prefix + $Name)
}

function Update-EdtWtBranch {
    <#
      Подтягивает ветку в рабочем каталоге: fetch и перемотка вперёд (ff-only).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$WorktreePath,
        [Parameter(Mandatory)][string]$Branch,
        [Parameter(Mandatory)][string]$Remote
    )

    $dirty = @(Invoke-EdtWtGitChecked -C $WorktreePath status --porcelain)
    if ($dirty.Count -gt 0) {
        return [PSCustomObject]@{ Success = $false; Message = "в каталоге ветки есть незакоммиченные изменения ($($dirty.Count) файлов)" }
    }

    $current = (@(Invoke-EdtWtGitChecked -C $WorktreePath rev-parse --abbrev-ref HEAD) -join '').Trim()
    if ($current -ne $Branch) {
        return [PSCustomObject]@{ Success = $false; Message = "в каталоге ветки checkout на '$current', ожидалась '$Branch'" }
    }

    $fetch = Invoke-EdtWtGit -C $WorktreePath fetch --prune $Remote 2>&1
    if ($LASTEXITCODE -ne 0) {
        return [PSCustomObject]@{ Success = $false; Message = "git fetch не удался: $fetch" }
    }

    $null = Invoke-EdtWtGit -C $WorktreePath show-ref --verify --quiet "refs/remotes/$Remote/$Branch"
    if ($LASTEXITCODE -ne 0) {
        throw [EdtGitException]::new(
            "Ветка '$Remote/$Branch' не найдена в репозитории '$WorktreePath'.",
            $LASTEXITCODE,
            "show-ref --verify --quiet refs/remotes/$Remote/$Branch",
            ''
        )
    }

    $behind = (@(Invoke-EdtWtGitChecked -C $WorktreePath rev-list --count "HEAD..$Remote/$Branch") -join '').Trim()
    if (-not $behind) { $behind = '0' }
    if ($behind -eq '0') {
        return [PSCustomObject]@{ Success = $true; Message = 'ветка уже актуальна' }
    }

    $merge = Invoke-EdtWtGit -C $WorktreePath merge --ff-only "$Remote/$Branch" 2>&1
    if ($LASTEXITCODE -ne 0) {
        return [PSCustomObject]@{ Success = $false; Message = "перемотка невозможна (нужен ручной merge): $merge" }
    }

    return [PSCustomObject]@{ Success = $true; Message = "подтянуто коммитов: $behind" }
}
