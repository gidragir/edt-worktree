function Invoke-EdtWorktreeOpen {
    <#
    .SYNOPSIS
        Открывает рабочую область 1C:EDT для текущего git worktree.

    .DESCRIPTION
        Рабочая область при первом открытии клонируется из прогретого эталона
        _reference, поэтому индексы не строятся заново. Затем проекты
        перепривязываются на текущий worktree, недостающие (конфигурация и
        рабочие расширения проекта) импортируются headless-вызовом 1cedtcli,
        переносятся пользовательские настройки IDE и запускается сам EDT.
        Куча JVM берётся из конфигурации (edt.max_heap).

        Порт сервера EDT-MCP - свойство рабочей области: он задаётся ключом
        -McpPort, хранится в её настройках и сохраняется при -Refresh. Без
        -McpPort и без ранее заданного порта настройки MCP не трогаются. Порт
        записывается только при закрытой IDE: EDT перезаписывает настройки
        при выходе.

    .PARAMETER NoGui
        Выполнить синхронизацию, но не запускать IDE.

    .PARAMETER Refresh
        Пересобрать рабочую область из текущего эталона. Заданный порт MCP
        сохраняется.

    .PARAMETER McpPort
        Порт сервера EDT-MCP: число 1024..65535 или auto. auto оставляет уже
        заданный порт области, если он не записан и в другой рабочей области и
        его не слушает другой процесс, иначе берёт свободный из mcp.port_range.
        Если явный порт записан и в другой рабочей области, выводится
        предупреждение, если его уже слушает другой процесс, - ошибка. Если порт
        нужно сменить, а область открыта в IDE, - ошибка. С -WhatIf порт только
        показывается.

    .PARAMETER Wait
        Вернуться, когда MCP отвечает и все проекты ready. Порт - заданный у
        области, без него 8765. Если область уже открыта в IDE, выполняется
        только ожидание; -Refresh -Wait при открытой IDE закрывает её и
        пересобирает область. Ошибка, если порт слушает другой процесс, IDE
        закрылась или вышел -Timeout; IDE при этом не закрывается. С -WhatIf не
        ждёт, с -NoGui несовместим.

    .PARAMETER Timeout
        Предел ожидания для -Wait в секундах, по умолчанию 600.

    .EXAMPLE
        Invoke-EdtWorktreeOpen

    .EXAMPLE
        Invoke-EdtWorktreeOpen -Refresh -WhatIf

    .EXAMPLE
        Invoke-EdtWorktreeOpen -McpPort auto

    .EXAMPLE
        Invoke-EdtWorktreeOpen -McpPort auto -Wait -Timeout 900
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [switch]$NoGui,

        [switch]$Refresh,

        [string]$McpPort,

        [switch]$Wait,

        [ValidateRange(1, 86400)]
        [int]$Timeout = 600
    )

    if ($NoGui -and $Wait) { throw 'Ключи -NoGui и -Wait несовместимы.' }

    $portRequested = $PSBoundParameters.ContainsKey('McpPort')
    $portAuto = $McpPort -eq 'auto'
    [int]$explicitPort = 0
    if ($portRequested -and -not $portAuto -and
        (-not [int]::TryParse($McpPort, [ref]$explicitPort) -or $explicitPort -lt 1024 -or $explicitPort -gt 65535)) {
        throw "Некорректный -McpPort '$McpPort': ожидается auto или число 1024..65535."
    }

    $ctx = Get-EdtWtContext
    if ($null -eq $ctx) { return }

    # Читается до Initialize-EdtWtWorkspace: -Refresh удаляет область вместе с портом.
    $previousPort = Get-EdtWtMcpPort -WorkspaceDir $ctx.WorkspaceDir
    $workspacesRoot = (Get-EdtWtConfig).paths.workspaces_root -replace '/', '\'
    # Порт слушает процесс, который не IDE этой области.
    $isForeign = {
        param($Port)
        $o = Get-EdtWtPortOwner -Port $Port -WorkspaceDir $ctx.WorkspaceDir
        $o.Listening -and -not $o.IsOwner
    }
    if ($portRequested) {
        $portChanges = if (-not $portAuto) {
            $explicitPort -ne $previousPort
        } else {
            $null -eq $previousPort -or
            @(Get-EdtWtMcpPortHolder -WorkspacesRoot $workspacesRoot -Port $previousPort -ExcludeWorkspace $ctx.WorkspaceDir).Count -gt 0 -or
            (& $isForeign $previousPort)
        }
        if ($portChanges) { Assert-EdtWtMcpPortWritable -WorkspaceDir $ctx.WorkspaceDir }
    }

    # Явный порт, который уже слушает не эта область, - ошибка до любых изменений.
    if ($portRequested -and -not $portAuto) {
        $owner = Get-EdtWtPortOwner -Port $explicitPort -WorkspaceDir $ctx.WorkspaceDir
        if ($owner.Listening -and -not $owner.IsOwner) {
            throw "Порт MCP $explicitPort занят другим процессом ($(Format-EdtWtPortOwner -Owner $owner -WorkspacesRoot $workspacesRoot))."
        }
    }

    # Порт, на котором ждать: записанный в области, иначе умолчание плагина EDT-MCP.
    $waitReady = {
        $port = Get-EdtWtMcpPort -WorkspaceDir $ctx.WorkspaceDir
        if ($null -eq $port) { $port = 8765 }
        Write-Host "==> Ожидание готовности MCP на порту $port (до $Timeout с)..." -ForegroundColor Cyan
        $null = Wait-EdtWtMcpReady -WorkspaceDir $ctx.WorkspaceDir -Port $port -TimeoutSec $Timeout
        Write-Host "✓ MCP готов: http://localhost:$port/mcp" -ForegroundColor Green
    }

    $warnHolders = {
        param($Port, $Holders)
        Write-Warning "Порт MCP $Port уже записан в другой рабочей области: $($Holders -join ', '). При одновременной работе он достанется только одной IDE."
    }

    # Открытую область с -Wait не синхронизируют: клонирование, перепривязка и импорт
    # под работающей IDE невозможны. -Refresh сам закрывает IDE, поэтому идёт обычным путём.
    if ($Wait -and -not $Refresh -and @(Get-EdtWtWorkspaceProcesses -WorkspaceDir $ctx.WorkspaceDir).Count -gt 0) {
        Write-Host "==> Рабочая область уже открыта в EDT: $($ctx.WorkspaceDir)" -ForegroundColor Green
        if ($portRequested -and -not $portAuto) {
            $holders = @(Get-EdtWtMcpPortHolder -WorkspacesRoot $workspacesRoot -Port $explicitPort -ExcludeWorkspace $ctx.WorkspaceDir)
            if ($holders.Count -gt 0) { & $warnHolders $explicitPort $holders }
        }
        if (-not $WhatIfPreference) { & $waitReady }
        return
    }

    Write-Host "==> Открытие рабочей области EDT" -ForegroundColor Green
    Write-Host "    Проект:   $($ctx.ProjectId)" -ForegroundColor Cyan
    Write-Host "    Worktree: $($ctx.WorktreeId) ($($ctx.WorktreePath))" -ForegroundColor Cyan
    Write-Host "    WS:       $($ctx.WorkspaceDir)" -ForegroundColor Cyan

    try {
        $wsReady = Initialize-EdtWtWorkspace -Context $ctx -Refresh:$Refresh
    } catch {
        # Прежняя область уже удалена вместе с портом: он остаётся только в этом сообщении.
        # В недосозданную область порт не пишется - следующий open счёл бы её готовой.
        if (-not $Refresh -or $null -eq $previousPort -or (Get-EdtWtMcpPort -WorkspaceDir $ctx.WorkspaceDir) -eq $previousPort) { throw }
        throw "$($_.Exception.Message) Порт MCP области был $previousPort; чтобы вернуть его, повторите: edt open -Refresh -McpPort $previousPort"
    }
    # Под -WhatIf ещё не созданная область не клонируется, но порт показать нужно.
    if (-not $wsReady -and -not ($WhatIfPreference -and $portRequested)) {
        return
    }

    # Сбой следующих шагов не должен терять порт. Ниже он проверяется ещё раз.
    if ($wsReady -and $Refresh -and $null -ne $previousPort -and -not $WhatIfPreference) {
        Set-EdtWtMcpPort -WorkspaceDir $ctx.WorkspaceDir -Port $previousPort
        Write-Host "    MCP порт сохранён: $previousPort" -ForegroundColor Cyan
    }

    if ($wsReady) {
        if ($PSCmdlet.ShouldProcess($ctx.WorkspaceDir, 'Перепривязать проекты на текущий worktree')) {
            Write-Host "==> Перепривязка проектов на текущий worktree..." -ForegroundColor Cyan
            Repair-EdtWtWorkspaceLocations -WorkspaceDir $ctx.WorkspaceDir -WorktreePath $ctx.WorktreePath -ReferenceWsDir $ctx.ReferenceWsDir | Out-Null
        }

        Test-EdtWtWorkspaceFreshness -Context $ctx | Out-Null

        $extNames = @(Get-EdtWtExtensionNames -Context $ctx)
        Write-Host "    Расширения: $(if ($extNames.Count) { $extNames -join ', ' } else { '<нет>' })" -ForegroundColor Cyan

        $plan = Get-EdtWtImportTargets -Context $ctx -Extensions @($ctx.Extensions) -IncludeConfiguration
        $batch = New-EdtWtBatch
        foreach ($t in $plan.Targets) { $batch.AddImport($t) | Out-Null }

        if ($batch.IsEmpty()) {
            Write-Host "==> Импорт не требуется — все проекты уже в рабочей области." -ForegroundColor Cyan
        } elseif ($PSCmdlet.ShouldProcess($ctx.WorkspaceDir, "Импортировать проектов: $($batch.Commands.Count)")) {
            Write-Host "==> Headless-синхронизация рабочей области..." -ForegroundColor Cyan
            Invoke-EdtWtCli -Context $ctx -WorkspaceDir $ctx.WorkspaceDir -Commands $batch.ToArray() -BatchName "sync_batch.txt"
            Write-Host "    ✓ Синхронизация завершена." -ForegroundColor Green
        } else {
            $batch.Print()
        }

        if ($PSCmdlet.ShouldProcess($ctx.WorkspaceDir, 'Перенести настройки IDE')) {
            Copy-EdtWtPreferences -Context $ctx -WorkspaceDir $ctx.WorkspaceDir | Out-Null
        }
    }

    # Порт пишется после переноса настроек IDE и до запуска: EDT читает его при старте.
    if ($portRequested -or $null -ne $previousPort) {
        # Выбор и запись - под мьютексом: параллельные edt open не должны взять один порт.
        $mutex = [System.Threading.Mutex]::new($false, 'Local\EdtWorktree.McpPort')
        $acquired = $false
        try {
            try {
                $acquired = $mutex.WaitOne([TimeSpan]::FromSeconds(30))
            } catch [System.Threading.AbandonedMutexException] {
                # Прежний владелец завершился, не освободив мьютекс: он уже наш.
                $acquired = $true
            }
            if (-not $acquired) {
                throw 'Порт MCP не записан: другой edt open удерживает выбор порта дольше 30 с. Повторите команду.'
            }

            # Порт могла сменить параллельная команда, поэтому он перечитывается. После
            # -Refresh верен прежний: область новая, порт в ней мог прийти только из эталона.
            $currentPort = Get-EdtWtMcpPort -WorkspaceDir $ctx.WorkspaceDir
            $ownPort = if ($null -eq $currentPort -or ($Refresh -and $null -ne $previousPort)) { $previousPort } else { $currentPort }

            $targetPort = if ($portRequested -and -not $portAuto) { $explicitPort } else { $ownPort }
            $holders = @(if ($portRequested -and $null -ne $targetPort) {
                    Get-EdtWtMcpPortHolder -WorkspacesRoot $workspacesRoot -Port $targetPort -ExcludeWorkspace $ctx.WorkspaceDir
                })
            if ($portAuto -and ($null -eq $targetPort -or $holders.Count -gt 0 -or (& $isForeign $targetPort))) {
                $targetPort = Find-EdtWtFreeMcpPort -WorkspacesRoot $workspacesRoot -PortRange (Get-EdtWtConfig).mcp.port_range -ExcludeWorkspace $ctx.WorkspaceDir
            } elseif ($holders.Count -gt 0) {
                & $warnHolders $targetPort $holders
            }

            $written = $targetPort -eq $currentPort
            if (-not $written -and $PSCmdlet.ShouldProcess($ctx.WorkspaceDir, "Записать порт MCP $targetPort")) {
                # IDE могли открыть, пока готовилась область.
                Assert-EdtWtMcpPortWritable -WorkspaceDir $ctx.WorkspaceDir
                Set-EdtWtMcpPort -WorkspaceDir $ctx.WorkspaceDir -Port $targetPort
                Write-Host "    MCP порт: $targetPort" -ForegroundColor Cyan
            } elseif ($WhatIfPreference) {
                # -Refresh пересоздаёт область, поэтому и прежний порт пишется заново.
                $state = if ($written -and -not $Refresh) { 'уже записан' } else { 'будет записан' }
                Write-Host "    MCP порт ($state): $targetPort" -ForegroundColor Cyan
            }
        } finally {
            if ($acquired) { $mutex.ReleaseMutex() }
            $mutex.Dispose()
        }
    }

    if (-not $wsReady) { return }

    if ($NoGui) {
        Write-Host "✓ Готово (GUI не запускается: -NoGui)." -ForegroundColor Green
        return
    }

    Start-EdtWtGui -Context $ctx

    if ($Wait -and -not $WhatIfPreference) { & $waitReady }
}
