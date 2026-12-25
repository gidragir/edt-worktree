# ==============================================================================
# Команды MCP-серверов рабочих областей 1C:EDT (EdtWorktree v5.0)
# Слой: Commands (может вызывать Services/* и Commands/*; без Cli/* и Public/*).
# Токен EDT-MCP НИКОГДА не читается, не хранится и не выводится.
# ==============================================================================

function Get-EdtMcpEndpoint {
    <#
    .SYNOPSIS
        Возвращает адреса MCP-серверов рабочих областей 1C:EDT в виде [EdtMcpEndpoint[]].
    .DESCRIPTION
        Строка на рабочую область, у которой задан порт MCP или запущена IDE.
        Только чтение. Без заданного порта берётся умолчание плагина EDT-MCP (8765).
        Токен MCP никогда не читается, не сохраняется и не выводится.
    .PARAMETER ProjectName
        Ограничить выборку одним проектом.
    .EXAMPLE
        Get-EdtMcpEndpoint
    .EXAMPLE
        Get-EdtMcpEndpoint -ProjectName retail
    #>
    [CmdletBinding()]
    [OutputType([EdtMcpEndpoint[]])]
    param(
        [Parameter(Position = 0)][string]$ProjectName
    )

    $cfg = Get-EdtWtConfig
    $root = [string]($cfg.paths.workspaces_root ?? '') -replace '/', '\'

    $rows = [System.Collections.Generic.List[EdtMcpEndpoint]]::new()
    $worktrees = @{}

    foreach ($wsDir in Get-EdtWtWorkspaceDirs -WorkspacesRoot $root -ProjectName $ProjectName) {
        $workspace = $wsDir.FullName
        $port = Get-EdtWtMcpPort -WorkspaceDir $workspace
        $procs = @(Get-EdtWtWorkspaceProcesses -WorkspaceDir $workspace)
        if ($null -eq $port -and $procs.Count -eq 0) { continue }
        $port ??= 8765

        $project = $wsDir.Parent.Name
        if (-not $worktrees.ContainsKey($project)) {
            $worktrees[$project] = $cfg.paths.repos_root ? (Get-EdtWtWorktreeMap -RepoPath (Join-Path $cfg.paths.repos_root $project)) : @{}
        }
        $wtEntry = $worktrees[$project][$wsDir.Name]

        $isRunning = $procs.Count -gt 0
        $isListening = $false
        [Nullable[int]]$processId = $null
        if ($isRunning) {
            $processId = [int]$procs[0].ProcessId
            $owner = Get-EdtWtPortOwner -Port $port -WorkspaceDir $workspace
            if ($owner.Listening) {
                $isListening = $true
                $processId = [int]$owner.ProcessId
                if ($owner.IsOwner) {
                    $probe = Test-EdtWtMcpEndpoint -Port $port
                    Write-Verbose "MCP ${project}\$($wsDir.Name) state: $($probe.State)"
                }
            }
        }

        $ep = [EdtMcpEndpoint]::new()
        $ep.Project = $project
        $ep.Worktree = $wsDir.Name
        $ep.Branch = $wtEntry ? [string]$wtEntry.Branch : ''
        $ep.WorkspaceDir = $workspace
        $ep.Port = $port
        $ep.Url = "http://localhost:$port/mcp"
        $ep.IsRunning = $isRunning
        $ep.IsListening = $isListening
        $ep.Pid = $processId
        $rows.Add($ep)
    }

    return [EdtMcpEndpoint[]]@($rows.ToArray())
}

function Sync-EdtMcpConfig {
    <#
    .SYNOPSIS
        Записывает адреса MCP-серверов рабочих областей в .mcp.json.
    .DESCRIPTION
        Берёт области, подходящие по -Project/-Worktree или чей worktree равен
        каталогу -Path либо лежит в нём, и записывает их адреса в <Path>\.mcp.json.
        Имя сервера - projects.<проект>.mcp_name, по умолчанию edt-<проект>.
        У уже записанного сервера меняется только url, новый добавляется с type http.
        Прочие серверы и поля сохраняются.

        Файл, отслеживаемый git, не меняется. Повреждённый JSON и чрезмерно глубокая
        вложенность не перезаписываются.
    .PARAMETER Path
        Каталог, в котором лежит .mcp.json. По умолчанию - текущий.
    .PARAMETER As
        Имя сервера вместо имени по проекту. Допустимо, только если подходит ровно одна область.
    .PARAMETER Project
        Ограничить выборку указанным проектом.
    .PARAMETER Worktree
        Ограничить выборку указанным именем рабочей области/worktree.
    .EXAMPLE
        Sync-EdtMcpConfig
    .EXAMPLE
        Sync-EdtMcpConfig -Path D:\projects\worktree\retail\feature-TASK-1 -As 1c-mcp-edt
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param(
        [string]$Path = (Get-Location).Path,
        [string]$As,
        [string]$Project,
        [string]$Worktree
    )

    # GetFullPath берёт относительный путь от каталога процесса, а не PowerShell.
    $targetDir = [System.IO.Path]::GetFullPath($PSCmdlet.GetUnresolvedProviderPathFromPSPath($Path))
    if (-not (Test-Path -LiteralPath $targetDir -PathType Container)) {
        throw [EdtUsageException]::new("Каталог не найден: $targetDir")
    }
    $mcpFile = Join-Path $targetDir '.mcp.json'

    # Спрашивается и без файла на диске: удалённый, но отслеживаемый остаётся в индексе.
    try {
        $gitOutput = Invoke-EdtWtGit -C $targetDir ls-files --error-unmatch '--' '.mcp.json' 2>&1
        $gitExit = $LASTEXITCODE
    } catch {
        throw "Файл $mcpFile не изменён: git не запускается, и не проверить, отслеживается ли файл. $($_.Exception.Message)"
    }
    if ($gitExit -eq 0) {
        throw 'Файл .mcp.json отслеживается git: локальный порт не должен попасть в коммит.'
    }
    # 1 - файл не отслеживается. Прочее - либо каталог вне репозитория, либо сбой git.
    if ($gitExit -ne 1) {
        for ($dir = $targetDir; $dir; $dir = [System.IO.Path]::GetDirectoryName($dir)) {
            if (Test-Path -LiteralPath (Join-Path $dir '.git')) {
                throw "Файл $mcpFile не изменён: git не смог проверить, отслеживается ли он (код $gitExit): $(($gitOutput | Out-String).Trim())"
            }
        }
    }

    $cfg = Get-EdtWtConfig
    $endpoints = @(if ($Project) { Get-EdtMcpEndpoint -ProjectName $Project } else { Get-EdtMcpEndpoint })
    $worktrees = @{}
    $base = $targetDir.TrimEnd('\') + '\'

    $matched = @(foreach ($e in $endpoints) {
            if ($Worktree -and $e.Worktree -ne $Worktree) { continue }
            if (-not $Project -and -not $Worktree) {
                if (-not $worktrees.ContainsKey($e.Project)) {
                    $worktrees[$e.Project] = $cfg.paths.repos_root ? (Get-EdtWtWorktreeMap -RepoPath (Join-Path $cfg.paths.repos_root $e.Project)) : @{}
                }
                $wtEntry = $worktrees[$e.Project][$e.Worktree]
                $codePath = $wtEntry ? [string]$wtEntry.Path : ''
                if (-not $codePath -or -not ($codePath.TrimEnd('\') + '\').StartsWith($base, [System.StringComparison]::OrdinalIgnoreCase)) {
                    continue
                }
            }
            $e
        })

    if ($As -and $matched.Count -ne 1) {
        throw [EdtUsageException]::new("Ключ -As допустим, только если подходит ровно одна область (найдено: $($matched.Count)).")
    }
    if ($matched.Count -eq 0) {
        Write-Host "Нет областей с портом MCP или запущенной IDE, подходящих для $targetDir. Файл .mcp.json не изменён." -ForegroundColor Yellow
        return
    }

    $plan = @(foreach ($e in $matched) {
            $serverName = if ($As) {
                $As
            } elseif ($cfg.projects.ContainsKey($e.Project)) {
                $def = Get-EdtWtProjectDef -Config $cfg -Name $e.Project
                ($null -ne $def.extra -and $def.extra.ContainsKey('mcp_name') -and $def.extra['mcp_name']) ?
                    [string]$def.extra['mcp_name'] :
                    "edt-$($e.Project)"
            } else {
                "edt-$($e.Project)"
            }
            [pscustomobject]@{ Name = $serverName; Url = $e.Url; Workspace = "$($e.Project)\$($e.Worktree)" }
        })

    # Одна запись не может указывать на две IDE: вторая молча затёрла бы первую.
    $clashes = @($plan | Group-Object Name | Where-Object Count -gt 1 |
            ForEach-Object { "$($_.Name) ($($_.Group.Workspace -join ', '))" })
    if ($clashes.Count -gt 0) {
        throw "Несколько областей получают одно имя сервера: $($clashes -join '; '). Ничего не записано. Укажите в -Path каталог одной из них."
    }

    $samePort = $matched | Group-Object Port | Where-Object Count -gt 1 | Select-Object -First 1
    if ($samePort) {
        $names = @($samePort.Group | ForEach-Object { "$($_.Project)\$($_.Worktree)" }) -join ', '
        throw "Порт MCP $($samePort.Name) записан у нескольких областей: $names. Ничего не записано. Закройте IDE одной из них, если она открыта, и выполните из её worktree: edt open -McpPort auto"
    }
    $wsRoot = [string]($cfg.paths.workspaces_root ?? '') -replace '/', '\'
    foreach ($e in $matched) {
        $owner = Get-EdtWtPortOwner -Port $e.Port -WorkspaceDir $e.WorkspaceDir
        if ($owner.Listening -and -not $owner.IsOwner) {
            $who = Format-EdtWtPortOwner -Owner $owner -WorkspacesRoot $wsRoot
            throw "Порт MCP $($e.Port) области $($e.Project)\$($e.Worktree) занят другим процессом ($who). Ничего не записано. Закройте IDE этой области, если она открыта, и выполните из её worktree: edt open -McpPort auto"
        }
    }

    $isObject = { param($v) $null -ne $v -and $v.GetType().FullName -eq 'System.Management.Automation.PSCustomObject' }
    $damaged = "Файл $mcpFile повреждён:"

    $json = [pscustomobject]@{}
    if (Test-Path -LiteralPath $mcpFile -PathType Leaf) {
        $parse = @{ NoEnumerate = $true; ErrorAction = 'Stop' }
        # Без -DateKind (PowerShell 7.5+) строки с датами переписались бы в другом виде.
        if ((Get-Command ConvertFrom-Json).Parameters.ContainsKey('DateKind')) { $parse['DateKind'] = 'String' }
        try {
            $json = [System.IO.File]::ReadAllText($mcpFile) | ConvertFrom-Json @parse
        } catch {
            throw "$damaged $($_.Exception.Message)"
        }
        if (-not (& $isObject $json)) { throw "$damaged корнем должен быть JSON-объект." }
    }

    if (-not $json.PSObject.Properties['mcpServers']) {
        $json | Add-Member -NotePropertyName mcpServers -NotePropertyValue ([pscustomobject]@{})
    }
    $servers = $json.mcpServers
    if (-not (& $isObject $servers)) { throw "$damaged mcpServers должен быть JSON-объектом." }

    foreach ($item in $plan) {
        $server = $servers.PSObject.Properties[$item.Name]
        if (-not $server) {
            $servers | Add-Member -NotePropertyName $item.Name -NotePropertyValue ([pscustomobject]@{ type = 'http'; url = $item.Url })
            continue
        }
        if (-not (& $isObject $server.Value)) { throw "$damaged сервер $($item.Name) должен быть JSON-объектом." }
        if ($server.Value.PSObject.Properties['url']) {
            $server.Value.url = $item.Url
        } else {
            $server.Value | Add-Member -NotePropertyName url -NotePropertyValue $item.Url
        }
    }

    if ($PSCmdlet.ShouldProcess($mcpFile, "Обновить серверы MCP: $($plan.Name -join ', ')")) {
        # Обрезка по глубине теряла бы данные, поэтому предупреждение о ней - ошибка.
        $text = ConvertTo-Json -InputObject $json -Depth 100 -WarningAction Stop
        $tmp = "$mcpFile.$PID.tmp"
        try {
            [System.IO.File]::WriteAllText($tmp, $text, [System.Text.UTF8Encoding]::new($false))
            Move-Item -LiteralPath $tmp -Destination $mcpFile -Force
        } finally {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
        foreach ($item in $plan) {
            Write-Host "✓ $($item.Name): $($item.Url) ($($item.Workspace))" -ForegroundColor Green
        }
    }
}
