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
        заданный порт области, если он не записан и в другой рабочей области,
        иначе берёт свободный из mcp.port_range. Если явный порт записан и в
        другой рабочей области, выводится предупреждение. Если порт нужно
        сменить, а область открыта в IDE, - ошибка. С -WhatIf порт только
        показывается.

    .EXAMPLE
        Invoke-EdtWorktreeOpen

    .EXAMPLE
        Invoke-EdtWorktreeOpen -Refresh -WhatIf

    .EXAMPLE
        Invoke-EdtWorktreeOpen -McpPort auto
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [switch]$NoGui,

        [switch]$Refresh,

        [string]$McpPort
    )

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
    if ($portRequested) {
        $portChanges = if (-not $portAuto) {
            $explicitPort -ne $previousPort
        } else {
            $null -eq $previousPort -or
            @(Get-EdtWtMcpPortHolder -WorkspacesRoot $workspacesRoot -Port $previousPort -ExcludeWorkspace $ctx.WorkspaceDir).Count -gt 0
        }
        if ($portChanges) { Assert-EdtWtMcpPortWritable -WorkspaceDir $ctx.WorkspaceDir }
    }

    Write-Host "==> Открытие рабочей области EDT" -ForegroundColor Green
    Write-Host "    Проект:   $($ctx.ProjectId)" -ForegroundColor Cyan
    Write-Host "    Worktree: $($ctx.WorktreeId) ($($ctx.WorktreePath))" -ForegroundColor Cyan
    Write-Host "    WS:       $($ctx.WorkspaceDir)" -ForegroundColor Cyan

    $wsReady = Initialize-EdtWtWorkspace -Context $ctx -Refresh:$Refresh
    # Под -WhatIf ещё не созданная область не клонируется, но порт показать нужно.
    if (-not $wsReady -and -not ($WhatIfPreference -and $portRequested)) {
        return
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
            if ($portAuto -and ($null -eq $targetPort -or $holders.Count -gt 0)) {
                $targetPort = Find-EdtWtFreeMcpPort -WorkspacesRoot $workspacesRoot -PortRange (Get-EdtWtConfig).mcp.port_range -ExcludeWorkspace $ctx.WorkspaceDir
            } elseif ($holders.Count -gt 0) {
                Write-Warning "Порт MCP $targetPort уже записан в другой рабочей области: $($holders -join ', '). При одновременной работе он достанется только одной IDE."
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
}
