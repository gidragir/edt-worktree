# ==============================================================================
# Команды управления worktree и рабочими областями 1C:EDT (слой Commands)
# Зависимости: Services/*, Commands/Warmup
# ==============================================================================

function Invoke-EdtWorktreeOpen {
    <#
      Открывает рабочую область 1C:EDT для git worktree: проверяет наличие эталона
      (при необходимости запускает прогрев), клонирует или обновляет область,
      перепривязывает проекты, выполняет headless-импорт, переносит настройки IDE,
      назначает порт MCP (при закрытой IDE, после переноса prefs) и запускает GUI.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [string]$Path,

        [string]$Project,

        [string]$Worktree,

        [switch]$Refresh,

        [switch]$NoGui,

        [switch]$Wait,

        [Alias('Timeout')]
        [ValidateRange(1, 86400)]
        [int]$WaitTimeoutSec = 600,

        [string]$McpPort,

        [switch]$Yes,

        [switch]$DryRun
    )

    $isDryRun = $WhatIfPreference -or $DryRun

    if ($NoGui -and $Wait) {
        throw [EdtUsageException]::new('Ключи -NoGui и -Wait несовместимы.')
    }

    $portRequested = $PSBoundParameters.ContainsKey('McpPort')
    $portAuto = $portRequested -and ($McpPort -eq 'auto')
    [int]$explicitPort = 0
    if ($portRequested -and -not $portAuto -and
        (-not [int]::TryParse($McpPort, [ref]$explicitPort) -or $explicitPort -lt 1024 -or $explicitPort -gt 65535)) {
        throw [EdtUsageException]::new("Некорректный -McpPort '$McpPort': ожидается auto или число 1024..65535.")
    }

    $cfg = Get-EdtWtConfig
    $ctx = if ($Project -and $Worktree -and -not $Path) {
        $branch = Resolve-EdtWtBranchName -Name $Worktree -Prefix ($cfg.git.branch_prefix ?? '')
        $wtPath = Get-EdtWtWorktreeDir -Project $Project -Branch $branch -CreateIfMissing
        Get-EdtWtContext -Path $wtPath -ProjectName $Project
    } else {
        Get-EdtWtContext -Path $Path -ProjectName $Project
    }
    if ($null -eq $ctx) { return }

    # Читается до Initialize-EdtWtWorkspace: -Refresh удаляет область вместе с портом.
    $previousPort = Get-EdtWtMcpPort -WorkspaceDir $ctx.WorkspaceDir
    $workspacesRoot = ($ctx.Config.paths.workspaces_root ?? '').Replace('/', '\')
    $isForeign = {
        param([int]$Port)
        $o = Get-EdtWtPortOwner -Port $Port -WorkspaceDir $ctx.WorkspaceDir
        $o.Listening -and -not $o.IsOwner
    }

    if ($portRequested) {
        $portChanges = if (-not $portAuto) {
            $explicitPort -ne $previousPort
        } else {
            ($null -eq $previousPort) -or
            (@(Get-EdtWtMcpPortHolder -WorkspacesRoot $workspacesRoot -Port $previousPort -ExcludeWorkspace $ctx.WorkspaceDir).Count -gt 0) -or
            (& $isForeign $previousPort)
        }
        if ($portChanges) {
            Assert-EdtWtMcpPortWritable -WorkspaceDir $ctx.WorkspaceDir
        }
    }

    if ($portRequested -and -not $portAuto) {
        $owner = Get-EdtWtPortOwner -Port $explicitPort -WorkspaceDir $ctx.WorkspaceDir
        if ($owner.Listening -and -not $owner.IsOwner) {
            throw "Порт MCP $explicitPort занят другим процессом ($(Format-EdtWtPortOwner -Owner $owner -WorkspacesRoot $workspacesRoot))."
        }
    }

    $waitReady = {
        $port = Get-EdtWtMcpPort -WorkspaceDir $ctx.WorkspaceDir
        $port ??= 8765
        Write-Host "==> Ожидание готовности MCP на порту $port (до $WaitTimeoutSec с)..." -ForegroundColor Cyan
        $null = Wait-EdtWtMcpReady -WorkspaceDir $ctx.WorkspaceDir -Port $port -TimeoutSec $WaitTimeoutSec
        Write-Host "✓ MCP готов: http://localhost:$port/mcp" -ForegroundColor Green
    }

    $warnHolders = {
        param([int]$Port, [string[]]$Holders)
        Write-Warning "Порт MCP $Port уже записан в другой рабочей области: $($Holders -join ', '). При одновременной работе он достанется только одной IDE."
    }

    # Открытую область с -Wait не синхронизируем; -Refresh сначала закроет IDE.
    if ($Wait -and -not $Refresh -and @(Get-EdtWtWorkspaceProcesses -WorkspaceDir $ctx.WorkspaceDir).Count -gt 0) {
        Write-Host "==> Рабочая область уже открыта в EDT: $($ctx.WorkspaceDir)" -ForegroundColor Green
        if ($portRequested -and -not $portAuto) {
            $holders = @(Get-EdtWtMcpPortHolder -WorkspacesRoot $workspacesRoot -Port $explicitPort -ExcludeWorkspace $ctx.WorkspaceDir)
            if ($holders.Count -gt 0) { & $warnHolders $explicitPort $holders }
        }
        if (-not $isDryRun) { & $waitReady }
        return
    }

    Write-Host '==> Открытие рабочей области EDT' -ForegroundColor Green
    Write-Host "    Проект:   $($ctx.ProjectName)" -ForegroundColor Cyan
    Write-Host "    Worktree: $($ctx.WorktreeName) ($($ctx.WorktreePath))" -ForegroundColor Cyan
    Write-Host "    WS:       $($ctx.WorkspaceDir)" -ForegroundColor Cyan

    if (-not (Test-Path -LiteralPath $ctx.ReferenceDir)) {
        if ($isDryRun) {
            Write-Host "    [dry-run] Эталон отсутствует ($($ctx.ReferenceDir)): перед клонированием будет выполнен прогрев." -ForegroundColor Yellow
        } else {
            Write-Host "    Эталон отсутствует — запуск прогрева проекта '$($ctx.ProjectName)'..." -ForegroundColor Yellow
            Invoke-EdtWorktreeWarmup -ProjectName $ctx.ProjectName -Path $ctx.CloneDir
            if (-not (Test-Path -LiteralPath $ctx.ReferenceDir)) {
                throw "Эталонная рабочая область не создана: $($ctx.ReferenceDir). Выполните вручную: edt warmup $($ctx.ProjectName)"
            }
        }
    }

    if ($Refresh -and (Test-Path -LiteralPath $ctx.WorkspaceDir)) {
        $running = @(Get-EdtWtWorkspaceProcesses -WorkspaceDir $ctx.WorkspaceDir)
        if ($running.Count -gt 0) {
            $pids = ($running | ForEach-Object { $_.ProcessId }) -join ', '
            if ($isDryRun) {
                Write-Host "    [dry-run] Будет запрошено закрытие EDT (PID: $pids) на $($ctx.WorkspaceDir)." -ForegroundColor Yellow
            } else {
                $closePrompt = "Закрыть работающий EDT (PID: $pids) на '$($ctx.WorkspaceDir)' для пересоздания области (-Refresh)? Несохранённые изменения будут потеряны."
                if (-not (Confirm-EdtWtAction -Prompt $closePrompt -Yes:$Yes)) {
                    Write-Host 'Отменено.' -ForegroundColor Yellow
                    return
                }
                Stop-EdtWtProcesses -WorkspaceDir $ctx.WorkspaceDir | Out-Null
            }
        }
    }

    $wsReady = $false
    try {
        $initParams = @{
            Context = $ctx
            Refresh = $Refresh
        }
        if ($isDryRun) { $initParams['WhatIf'] = $true }
        $wsReady = Initialize-EdtWtWorkspace @initParams
    } catch {
        if (-not $Refresh -or $null -eq $previousPort -or (Get-EdtWtMcpPort -WorkspaceDir $ctx.WorkspaceDir) -eq $previousPort) {
            throw
        }
        throw "$($_.Exception.Message) Порт MCP области был $previousPort; чтобы вернуть его, повторите: edt open -Refresh -McpPort $previousPort"
    }

    if (-not $wsReady -and -not ($isDryRun -and $portRequested)) {
        return
    }

    # После -Refresh сразу возвращаем прежний порт, чтобы сбой следующих шагов его не потерял.
    if ($wsReady -and $Refresh -and $null -ne $previousPort -and -not $isDryRun) {
        Set-EdtWtMcpPort -WorkspaceDir $ctx.WorkspaceDir -Port $previousPort
        Write-Host "    MCP порт сохранён: $previousPort" -ForegroundColor Cyan
    }

    if ($wsReady) {
        if (-not $isDryRun -and $PSCmdlet.ShouldProcess($ctx.WorkspaceDir, 'Перепривязать проекты на текущий worktree')) {
            Write-Host '==> Перепривязка проектов на текущий worktree...' -ForegroundColor Cyan
            Repair-EdtWtWorkspaceLocations -WorkspaceDir $ctx.WorkspaceDir -WorktreePath $ctx.WorktreePath -ReferenceWsDir $ctx.ReferenceDir | Out-Null
        }

        Test-EdtWtWorkspaceFreshness -Context $ctx | Out-Null

        $extNames = @(Get-EdtWtExtensionNames -Context $ctx)
        Write-Host "    Расширения: $($extNames.Count ? ($extNames -join ', ') : '<нет>')" -ForegroundColor Cyan

        $plan = Get-EdtWtImportTargets -Context $ctx -Extensions @($ctx.Extensions) -IncludeConfiguration
        $batch = New-EdtWtBatch
        foreach ($target in $plan.Targets) {
            $batch.AddImport($target) | Out-Null
        }

        if ($batch.IsEmpty()) {
            Write-Host '==> Импорт не требуется — все проекты уже в рабочей области.' -ForegroundColor Cyan
        } elseif (-not $isDryRun -and $PSCmdlet.ShouldProcess($ctx.WorkspaceDir, "Импортировать проектов: $($batch.Commands.Count)")) {
            Write-Host '==> Headless-синхронизация рабочей области...' -ForegroundColor Cyan
            Invoke-EdtWtCli -Context $ctx -WorkspaceDir $ctx.WorkspaceDir -Commands $batch.ToArray() -BatchName 'sync_batch.txt'
            Write-Host '    ✓ Синхронизация завершена.' -ForegroundColor Green
        } else {
            $batch.Print()
        }

        if (-not $isDryRun -and $PSCmdlet.ShouldProcess($ctx.WorkspaceDir, 'Перенести настройки IDE')) {
            Copy-EdtWtPreferences -Context $ctx -WorkspaceDir $ctx.WorkspaceDir | Out-Null
        }
    }

    # Порт пишется строго после переноса настроек IDE и до запуска GUI.
    if ($portRequested -or $null -ne $previousPort) {
        $mutex = Enter-EdtWtMcpPortMutex -TimeoutMs 30000
        try {
            $currentPort = Get-EdtWtMcpPort -WorkspaceDir $ctx.WorkspaceDir
            $ownPort = ($null -eq $currentPort -or ($Refresh -and $null -ne $previousPort)) ? $previousPort : $currentPort

            $targetPort = ($portRequested -and -not $portAuto) ? $explicitPort : $ownPort
            $holders = @(if ($portRequested -and $null -ne $targetPort) {
                    Get-EdtWtMcpPortHolder -WorkspacesRoot $workspacesRoot -Port $targetPort -ExcludeWorkspace $ctx.WorkspaceDir
                })
            if ($portAuto -and ($null -eq $targetPort -or $holders.Count -gt 0 -or (& $isForeign $targetPort))) {
                $targetPort = Find-EdtWtFreeMcpPort -WorkspacesRoot $workspacesRoot -PortRange $ctx.Config.mcp.port_range -ExcludeWorkspace $ctx.WorkspaceDir
            } elseif ($holders.Count -gt 0) {
                & $warnHolders $targetPort $holders
            }

            $written = $targetPort -eq $currentPort
            if (-not $written -and -not $isDryRun -and $PSCmdlet.ShouldProcess($ctx.WorkspaceDir, "Записать порт MCP $targetPort")) {
                Assert-EdtWtMcpPortWritable -WorkspaceDir $ctx.WorkspaceDir
                Set-EdtWtMcpPort -WorkspaceDir $ctx.WorkspaceDir -Port $targetPort
                Write-Host "    MCP порт: $targetPort" -ForegroundColor Cyan
            } elseif ($isDryRun) {
                $state = ($written -and -not $Refresh) ? 'уже записан' : 'будет записан'
                Write-Host "    MCP порт ($state): $targetPort" -ForegroundColor Cyan
            }
        } finally {
            $mutex.ReleaseMutex()
            $mutex.Dispose()
        }
    }

    if (-not $wsReady) { return }

    if ($NoGui) {
        Write-Host '✓ Готово (GUI не запускается: -NoGui).' -ForegroundColor Green
        return
    }

    $guiParams = @{ Context = $ctx }
    if ($isDryRun) { $guiParams['WhatIf'] = $true }
    Start-EdtWtGui @guiParams

    if ($Wait -and -not $isDryRun) { & $waitReady }
}

function Invoke-EdtWorktreeNew {
    <#
      Создаёт git worktree для ветки (быстрая копия клона через New-EdtWtWorktree)
      и, если не переданы -NoOpen или -NoGui, сразу открывает рабочую область.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    [OutputType([string])]
    param(
        [Parameter(Position = 0)]
        [string]$Project,

        [Parameter(Position = 1)]
        [string]$Branch,

        [string]$Base,

        [switch]$NoOpen,

        [switch]$NoGui,

        [switch]$Refresh,

        [string]$McpPort,

        [switch]$Wait,

        [Alias('Timeout')]
        [ValidateRange(1, 86400)]
        [int]$WaitTimeoutSec = 600,

        [switch]$Yes,

        [switch]$DryRun
    )

    $isDryRun = $WhatIfPreference -or $DryRun

    $positional = if ($Project -and $Branch) {
        @($Project, $Branch)
    } elseif ($Project) {
        @($Project)
    } elseif ($Branch) {
        @($Branch)
    } else {
        throw [EdtUsageException]::new('Использование: edt new [проект] <ветка> [-Base <ссылка>]. Пример: edt new my-project TASK-123')
    }

    $target = Resolve-EdtWtTarget -Positional $positional -Command 'new'

    $newParams = @{
        Project = $target.ProjectName
        Branch  = $target.Branch
    }
    if ($Base) { $newParams['Base'] = $Base }
    if ($isDryRun) { $newParams['WhatIf'] = $true }

    $wtPath = New-EdtWtWorktree @newParams

    if (-not $NoOpen -and -not $NoGui -and -not $isDryRun -and
        $PSCmdlet.ShouldProcess($wtPath, 'Открыть рабочую область EDT для нового worktree')) {
        $openParams = @{
            Path           = $wtPath
            Project        = $target.ProjectName
            Refresh        = $Refresh
            Wait           = $Wait
            WaitTimeoutSec = $WaitTimeoutSec
            Yes            = $Yes
        }
        if ($PSBoundParameters.ContainsKey('McpPort')) {
            $openParams['McpPort'] = $McpPort
        }
        Invoke-EdtWorktreeOpen @openParams
    }

    return $wtPath
}

function Invoke-EdtWorktreeAdd {
    <#
      Доимпортирует расширения в существующую рабочую область.
      При запущенном EDT запрашивает закрытие, выполняет headless-импорт через
      Invoke-EdtWtCli и при необходимости возвращает GUI через Start-EdtWtGui.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Position = 0, Mandatory)]
        [string[]]$Extensions,

        [string]$Path,

        [string]$Project,

        [switch]$NoGui,

        [switch]$Yes,

        [switch]$DryRun
    )

    $isDryRun = $WhatIfPreference -or $DryRun

    $ctx = Get-EdtWtContext -Path $Path -ProjectName $Project
    if ($null -eq $ctx) { return }

    if (-not (Test-Path -LiteralPath $ctx.WorkspaceDir)) {
        throw "Рабочая область не найдена: $($ctx.WorkspaceDir). Сначала выполните edt open."
    }

    $found = @(Find-EdtWtEdtProjects -RepoPath $ctx.WorktreePath | Where-Object { $_.Kind -eq 'Extension' })
    $extList = [string[]]@($Extensions | ForEach-Object { Resolve-EdtWtExtensionRef -Found $found -Ref $_ } | Select-Object -Unique)

    Write-Host "==> Доимпорт расширений: $($ctx.ProjectName)/$($ctx.WorktreeName)" -ForegroundColor Green
    Write-Host "    WS: $($ctx.WorkspaceDir)" -ForegroundColor Cyan

    $plan = Get-EdtWtImportTargets -Context $ctx -Extensions $extList
    if ($plan.Targets.Count -eq 0) {
        Write-Host 'Нечего импортировать — все указанные расширения уже в рабочей области.' -ForegroundColor Yellow
        return
    }

    $running = @(Get-EdtWtWorkspaceProcesses -WorkspaceDir $ctx.WorkspaceDir)
    $wasRunning = $running.Count -gt 0
    if ($wasRunning) {
        $pids = ($running | ForEach-Object { $_.ProcessId }) -join ', '
        Write-Host "    На этой рабочей области запущен EDT (PID: $pids)." -ForegroundColor Yellow
        if (-not $isDryRun) {
            $closePrompt = "Закрыть EDT (PID: $pids) для импорта расширений? Несохранённые изменения будут потеряны."
            if (-not (Confirm-EdtWtAction -Prompt $closePrompt -Yes:$Yes)) {
                Write-Host 'Отменено. Сохраните работу и повторите, либо импортируйте через File > Import в самом EDT.' -ForegroundColor Yellow
                return
            }
            Stop-EdtWtProcesses -WorkspaceDir $ctx.WorkspaceDir | Out-Null
        }
    }

    $batch = New-EdtWtBatch
    foreach ($target in $plan.Targets) {
        $batch.AddImport($target) | Out-Null
    }

    if ($isDryRun -or -not $PSCmdlet.ShouldProcess($ctx.WorkspaceDir, "Импортировать проектов: $($batch.Commands.Count)")) {
        $batch.Print()
        return
    }

    Repair-EdtWtWorkspaceLocations -WorkspaceDir $ctx.WorkspaceDir -WorktreePath $ctx.WorktreePath -ReferenceWsDir $ctx.ReferenceDir | Out-Null
    Invoke-EdtWtCli -Context $ctx -WorkspaceDir $ctx.WorkspaceDir -Commands $batch.ToArray() -BatchName 'add_batch.txt'
    $importedNames = ($plan.Targets | ForEach-Object { Split-Path -Leaf $_ }) -join ', '
    Write-Host "    ✓ Импортировано: $importedNames" -ForegroundColor Green

    if ($NoGui) {
        Write-Host '✓ Готово (GUI не запускается: -NoGui).' -ForegroundColor Green
        return
    }
    if (-not $wasRunning) {
        Write-Host '✓ Готово. EDT не был запущен — стартуйте его через edt open.' -ForegroundColor Green
        return
    }

    Write-Host '==> Возврат 1C:EDT...' -ForegroundColor Cyan
    Start-EdtWtGui -Context $ctx
}

function Invoke-EdtWorktreeClean {
    <#
      Удаляет рабочую область 1C:EDT и связанный git worktree.
      Отказывается удалять worktree с незакоммиченными изменениями без -DiscardChanges
      и проверяет код возврата `git worktree remove` через Invoke-EdtWtGitChecked.
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Position = 0)]
        [string]$Worktree,

        [string]$Path,

        [string]$Project,

        [switch]$DiscardChanges,

        [switch]$Yes,

        [switch]$NoGui,

        [switch]$DryRun
    )

    $isDryRun = $WhatIfPreference -or $DryRun
    $null = $NoGui

    $cfg = Get-EdtWtConfig
    $ctx = if ($Project -and $Worktree -and -not $Path) {
        $branch = Resolve-EdtWtBranchName -Name $Worktree -Prefix ($cfg.git.branch_prefix ?? '')
        $resolvedPath = Get-EdtWtWorktreeDir -Project $Project -Branch $branch
        Get-EdtWtContext -Path $resolvedPath -ProjectName $Project
    } else {
        Get-EdtWtContext -Path $Path -ProjectName $Project
    }
    if ($null -eq $ctx) { return }

    $targetName = $Worktree ? (ConvertTo-EdtWtSafeName $Worktree) : $ctx.WorktreeName
    $projectWsRoot = Split-Path -Parent $ctx.WorkspaceDir
    $wsDir = Join-Path $projectWsRoot $targetName

    if ($targetName -eq $script:EdtWtReferenceDirName) {
        throw "Эталонная рабочая область '$($script:EdtWtReferenceDirName)' не удаляется этой командой. Пересоберите её командой 'edt warmup'."
    }

    $branchGuess = $Worktree ? $Worktree : $ctx.Branch
    $wtPath = $branchGuess ? (Get-EdtWtWorktreePathForBranch -RepoPath $ctx.CloneDir -Branch $branchGuess) : $null
    if (-not $wtPath -and -not $Worktree) {
        $wtPath = $ctx.WorktreePath
    }

    Write-Host "==> Очистка worktree: $($ctx.ProjectName)/$targetName" -ForegroundColor Green
    Write-Host "    WS:       $wsDir" -ForegroundColor Cyan
    Write-Host "    Worktree: $($wtPath ? $wtPath : '<не найден>')" -ForegroundColor Cyan

    $dirtyCount = 0
    if ($wtPath -and (Test-Path -LiteralPath $wtPath)) {
        $dirty = @(Invoke-EdtWtGit -C $wtPath status --porcelain 2>$null)
        if ($LASTEXITCODE -eq 0) {
            $dirtyCount = $dirty.Count
        }
    }

    if ($dirtyCount -gt 0 -and -not $DiscardChanges) {
        if ($isDryRun) {
            Write-Host "    [dry-run] Обнаружены незакоммиченные изменения ($dirtyCount файлов). Для удаления потребуется -DiscardChanges." -ForegroundColor Yellow
            return
        }
        throw "В worktree '$wtPath' есть незакоммиченные изменения ($dirtyCount файлов). Сохраните их или повторите с флагом -DiscardChanges."
    }

    $target = "$($ctx.ProjectName)/$targetName"
    if ($isDryRun -or -not $PSCmdlet.ShouldProcess($target, 'Удалить рабочую область и git worktree')) {
        return
    }

    $confirmPrompt = if ($dirtyCount -gt 0) {
        "Удалить рабочую область и worktree '$target' ВМЕСТЕ с незакоммиченными изменениями ($dirtyCount файлов)?"
    } else {
        "Удалить рабочую область и git worktree '$target'?"
    }
    if (-not (Confirm-EdtWtAction -Prompt $confirmPrompt -Yes:$Yes)) {
        Write-Host 'Отменено.' -ForegroundColor Yellow
        return
    }

    $currentLoc = (Get-Location).Path
    $isInside = $wtPath -and (
        (Test-EdtWtSamePath -A $currentLoc -B $wtPath) -or
        $currentLoc.StartsWith($wtPath.TrimEnd('\', '/') + '\', [StringComparison]::OrdinalIgnoreCase)
    )
    if ($isInside) {
        Write-Host "    Текущий каталог находится внутри удаляемого worktree — переход в $projectWsRoot." -ForegroundColor Yellow
        if (-not (Test-Path -LiteralPath $projectWsRoot)) {
            New-Item -ItemType Directory -Force -Path $projectWsRoot | Out-Null
        }
        Set-Location -LiteralPath $projectWsRoot
    }

    if (Test-Path -LiteralPath $wsDir) {
        Stop-EdtWtProcesses -WorkspaceDir $wsDir | Out-Null
        Write-Host '    Удаление рабочей области...' -ForegroundColor Cyan
        Remove-Item -LiteralPath $wsDir -Recurse -Force
        Write-Host '    ✓ Рабочая область удалена.' -ForegroundColor Green
    } else {
        Write-Host '    Рабочая область отсутствует — пропуск.' -ForegroundColor Gray
    }

    if ($wtPath -and (Test-Path -LiteralPath $wtPath)) {
        Write-Host '    Удаление git worktree...' -ForegroundColor Cyan
        $removeArgs = @('-C', $ctx.CloneDir, 'worktree', 'remove')
        if ($DiscardChanges) { $removeArgs += '--force' }
        $removeArgs += $wtPath
        $null = Invoke-EdtWtGitChecked @removeArgs
        Invoke-EdtWtGit -C $ctx.CloneDir worktree prune 2>&1 | Out-Null
        Write-Host '    ✓ git worktree удалён.' -ForegroundColor Green
    } else {
        Write-Host '    Каталог git worktree не найден — выполняется только prune.' -ForegroundColor Gray
        Invoke-EdtWtGit -C $ctx.CloneDir worktree prune 2>&1 | Out-Null
    }

    Write-Host "✓ Очистка завершена: $target" -ForegroundColor Green
}

function Get-EdtWorktreeList {
    <#
      Возвращает статус рабочих областей 1C:EDT в виде массива [EdtWorkspaceStatus]
      без побочных эффектов вывода, готового к табличному или JSON-отображению.
    #>
    [CmdletBinding()]
    [OutputType([EdtWorkspaceStatus[]])]
    param(
        [string]$ProjectName
    )

    $cfg = Get-EdtWtConfig
    $root = ($cfg.paths.workspaces_root ?? '').Replace('/', '\')
    $reposRoot = ($cfg.paths.repos_root ?? '').Replace('/', '\')

    if (-not $root -or -not (Test-Path -LiteralPath $root)) {
        return [EdtWorkspaceStatus[]]@()
    }

    $procs = @(Get-CimInstance -ClassName Win32_Process `
            -Filter "Name = '1cedt.exe' OR Name = '1cedtc.exe' OR Name = '1cedtcli.exe' OR Name = 'javaw.exe' OR Name = 'java.exe'" `
            -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine })

    $tempSuffixes = @(
        $script:EdtWtReferenceBuildingSuffix
        $script:EdtWtReferencePreviousSuffix
        $script:EdtWtReferenceFailedSuffix
        '.cloning'
    )

    $rows = [System.Collections.Generic.List[EdtWorkspaceStatus]]::new()
    $projDirs = @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
            Where-Object { -not $ProjectName -or $_.Name -eq $ProjectName })

    foreach ($projDir in $projDirs) {
        $proj = $projDir.Name
        $cloneDir = $reposRoot ? (Join-Path $reposRoot $proj) : ''
        $hasClone = $cloneDir -and (Test-Path -LiteralPath $cloneDir)
        $wtMap = $hasClone ? (Get-EdtWtWorktreeMap -RepoPath $cloneDir) : @{}

        $refDir = Join-Path $projDir.FullName $script:EdtWtReferenceDirName
        $refReady = Test-Path -LiteralPath $refDir
        $stamp = $refReady ? (Get-EdtWtReferenceStamp -WorkspaceDir $refDir) : $null
        $refCommit = ($stamp -and $stamp.PSObject.Properties['commit']) ? [string]$stamp.commit : ''
        $refAge = ''
        if ($stamp -and $stamp.PSObject.Properties['built_at'] -and $stamp.built_at) {
            try {
                $elapsed = [DateTimeOffset]::UtcNow - [DateTimeOffset]::Parse([string]$stamp.built_at)
                $refAge = if ($elapsed.TotalDays -ge 1) {
                    "$([int][math]::Floor($elapsed.TotalDays))d"
                } elseif ($elapsed.TotalHours -ge 1) {
                    "$([int][math]::Floor($elapsed.TotalHours))h"
                } else {
                    "$([int][math]::Max(0, [math]::Floor($elapsed.TotalMinutes)))m"
                }
            } catch {
                $refAge = ''
            }
        }

        $projDef = ($null -ne $cfg.projects -and $cfg.projects.ContainsKey($proj)) ? $cfg.projects[$proj] : $null

        foreach ($wsDir in (Get-ChildItem -LiteralPath $projDir.FullName -Directory -ErrorAction SilentlyContinue)) {
            $name = $wsDir.Name
            $isTemp = $false
            foreach ($suffix in $tempSuffixes) {
                if ($name.EndsWith($suffix, [StringComparison]::OrdinalIgnoreCase)) {
                    $isTemp = $true
                    break
                }
            }
            if ($isTemp) { continue }

            $branch = ''
            $wtPath = ''
            if ($name -eq $script:EdtWtReferenceDirName) {
                $branch = ($null -ne $projDef) ? ($projDef.ref_branch ?? '') : ''
                $wtPath = $hasClone ? $cloneDir : ''
            } elseif ($wtMap.ContainsKey($name)) {
                $branch = [string]($wtMap[$name].Branch ?? '')
                $wtPath = [string]($wtMap[$name].Path ?? '')
            }

            $runningPids = [int[]]@($procs |
                    Where-Object { Test-EdtWtProcessOnWorkspace -CommandLine $_.CommandLine -WorkspaceDir $wsDir.FullName } |
                    ForEach-Object { [int]$_.ProcessId })

            $rows.Add([EdtWorkspaceStatus]@{
                    ProjectName     = $proj
                    WorktreeName    = $name
                    Branch          = $branch
                    WorktreePath    = $wtPath
                    WorkspaceDir    = $wsDir.FullName
                    SourcePath      = $wtPath
                    Exists          = $true
                    RunningPids     = $runningPids
                    McpPort         = Get-EdtWtMcpPort -WorkspaceDir $wsDir.FullName
                    ReferenceReady  = $refReady
                    ReferenceCommit = $refCommit
                    ReferenceAge    = $refAge
                })
        }
    }

    return [EdtWorkspaceStatus[]]@($rows)
}
