# ==============================================================================
# Сервис портов, владельцев и опроса сервера EDT-MCP.
# Источник истины для портов - .prefs рабочей области; токены MCP не читаются,
# не хранятся и не выводятся ни одной функцией этого файла.
# ==============================================================================

function Enter-EdtWtMcpPortMutex {
    <#
      Захватывает именованный мьютекс Local\EdtWorktree.McpPort.
      Заброшенный мьютекс (AbandonedMutexException) считается захваченным;
      повторный вход в том же потоке поддерживается самим System.Threading.Mutex.
    #>
    [CmdletBinding()]
    [OutputType([System.Threading.Mutex])]
    param([int]$TimeoutMs = 10000)

    $mutexName = 'Local\EdtWorktree.McpPort'
    $mutex = [System.Threading.Mutex]::new($false, $mutexName)
    $acquired = $false
    try {
        try {
            $acquired = $mutex.WaitOne($TimeoutMs)
        } catch [System.Threading.AbandonedMutexException] {
            $acquired = $true
        }
        if (-not $acquired) {
            throw [EdtLockException]::new(
                "Не удалось получить блокировку портов MCP ($mutexName) за $TimeoutMs мс.",
                $mutexName
            )
        }
        return $mutex
    } catch {
        if ($acquired) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
        throw
    }
}

function ConvertFrom-EdtWtPortRange {
    <#
      Диапазон портов 'от-до' (1024..65535, от <= до) -> From, To; неверный - $null.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param([Parameter(Mandatory)][AllowEmptyString()][string]$PortRange)

    [int]$from = 0
    [int]$to = 0
    if ($PortRange -notmatch '^(\d+)-(\d+)$' -or
        -not [int]::TryParse($Matches[1], [ref]$from) -or
        -not [int]::TryParse($Matches[2], [ref]$to) -or
        $from -lt 1024 -or $to -gt 65535 -or $from -gt $to) {
        return $null
    }
    return [pscustomobject]@{ From = $from; To = $to }
}

function Get-EdtWtMcpPort {
    <#
      Читает порт MCP-сервера из настроек рабочей области Eclipse
      (com.ditrix.edt.mcp.server.prefs). Возвращает $null, если файл/ключ
      отсутствует или значение не является целым в 1024..65535.
    #>
    [CmdletBinding()]
    [OutputType([Nullable[int]])]
    param([Parameter(Mandatory)][string]$WorkspaceDir)

    $prefsPath = Join-Path (Get-EdtWtSettingsDir -WorkspaceDir $WorkspaceDir) 'com.ditrix.edt.mcp.server.prefs'
    if (-not (Test-Path -LiteralPath $prefsPath -PathType Leaf)) {
        return $null
    }

    $vals = Read-EdtWtPropertiesFile -Path $prefsPath
    if (-not $vals.Contains('mcpServerPort')) {
        return $null
    }

    [int]$port = 0
    if ([int]::TryParse([string]$vals['mcpServerPort'], [ref]$port) -and $port -ge 1024 -and $port -le 65535) {
        return $port
    }
    return $null
}

function Assert-EdtWtMcpPortWritable {
    <#
      Ошибка, если рабочая область открыта в IDE: EDT перезаписывает настройки при
      выходе, и записанный порт MCP пропал бы.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param([Parameter(Mandatory)][string]$WorkspaceDir)

    $running = @(Get-EdtWtWorkspaceProcesses -WorkspaceDir $WorkspaceDir)
    if ($running.Count -eq 0) { return }

    $busy = ($running | ForEach-Object { "$($_.Name):$($_.ProcessId)" }) -join ', '
    $port = Get-EdtWtMcpPort -WorkspaceDir $WorkspaceDir
    $current = ($null -ne $port) ? "$port" : 'не задан'
    throw "Порт MCP не изменить: рабочая область $WorkspaceDir открыта в EDT ($busy), а EDT перезаписывает настройки при выходе. Текущий порт: $current. Закройте IDE и повторите команду."
}

function Set-EdtWtMcpPort {
    <#
      Записывает порт MCP-сервера (1024..65535) в файл настроек рабочей области Eclipse
      под мьютексом Local\EdtWorktree.McpPort. Проверяет, что IDE закрыта, сохраняет
      остальные ключи файла и гарантирует наличие eclipse.preferences.version=1.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][string]$WorkspaceDir,
        [Parameter(Mandatory)][ValidateRange(1024, 65535)][int]$Port,
        [int]$MutexTimeoutMs = 10000
    )

    $mutex = Enter-EdtWtMcpPortMutex -TimeoutMs $MutexTimeoutMs
    try {
        Assert-EdtWtMcpPortWritable -WorkspaceDir $WorkspaceDir
        $prefsPath = Join-Path (Get-EdtWtSettingsDir -WorkspaceDir $WorkspaceDir) 'com.ditrix.edt.mcp.server.prefs'
        $vals = Read-EdtWtPropertiesFile -Path $prefsPath
        if (-not $vals.Contains('eclipse.preferences.version')) {
            $vals['eclipse.preferences.version'] = '1'
        }
        $vals['mcpServerPort'] = "$Port"
        Write-EdtWtPropertiesFile -Path $prefsPath -Values $vals
    } finally {
        $mutex.ReleaseMutex()
        $mutex.Dispose()
    }
}

function Find-EdtWtFreeMcpPort {
    <#
      Подбирает свободный TCP-порт MCP-сервера в диапазоне start-end (1024..65535)
      под мьютексом Local\EdtWorktree.McpPort. Исключает порты, уже записанные в
      .prefs других рабочих областей <WorkspacesRoot>\<project>\<ws> (кроме
      ExcludeWorkspace), и порты, которые кто-то слушает, и проверяет доступность
      на loopback через TcpListener (или переданным ProbeScript).
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][string]$WorkspacesRoot,
        [Parameter(Mandatory)][string]$PortRange,
        [string]$ExcludeWorkspace = '',
        [scriptblock]$ProbeScript,
        [int]$MutexTimeoutMs = 10000
    )

    $range = ConvertFrom-EdtWtPortRange -PortRange $PortRange
    if (-not $range) {
        throw [EdtUsageException]::new("Некорректный диапазон портов MCP: '$PortRange'. Ожидается 'от-до' (1024..65535, начало <= конец).")
    }

    $mutex = Enter-EdtWtMcpPortMutex -TimeoutMs $MutexTimeoutMs
    try {
        $used = [System.Collections.Generic.HashSet[int]]::new()
        foreach ($wsDir in Get-EdtWtWorkspaceDirs -WorkspacesRoot $WorkspacesRoot) {
            if ($ExcludeWorkspace -and (Test-EdtWtSamePath -A $wsDir.FullName -B $ExcludeWorkspace)) {
                continue
            }
            $assigned = Get-EdtWtMcpPort -WorkspaceDir $wsDir.FullName
            if ($null -ne $assigned) {
                [void]$used.Add([int]$assigned)
            }
        }

        # Проба на 127.0.0.1 успешна и тогда, когда порт слушают на всех адресах (0.0.0.0, ::),
        # поэтому занятые порты берутся ещё и из списка слушателей.
        $listening = [System.Collections.Generic.HashSet[int]]::new()
        if (-not $ProbeScript) {
            foreach ($endpoint in [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners()) {
                [void]$listening.Add($endpoint.Port)
            }
        }

        for ($port = $range.From; $port -le $range.To; $port++) {
            if ($used.Contains($port) -or $listening.Contains($port)) { continue }

            $isFree = $false
            if ($ProbeScript) {
                $isFree = [bool](& $ProbeScript $port)
            } else {
                $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $port)
                try {
                    $listener.Start()
                    $isFree = $true
                } catch [System.Net.Sockets.SocketException] {
                    $isFree = $false
                } finally {
                    $listener.Stop()
                }
            }

            if ($isFree) {
                return $port
            }
        }

        throw "Не найден свободный порт MCP в диапазоне '$PortRange' (все заняты или назначены другим рабочим областям)."
    } finally {
        $mutex.ReleaseMutex()
        $mutex.Dispose()
    }
}

function Get-EdtWtMcpPortHolder {
    <#
      Рабочие области <WorkspacesRoot>\<project>\<ws>, в настройках которых записан
      порт MCP Port, кроме ExcludeWorkspace. Возвращает имена вида <project>\<ws>.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$WorkspacesRoot,
        [Parameter(Mandatory)][int]$Port,
        [string]$ExcludeWorkspace = ''
    )

    Get-EdtWtWorkspaceDirs -WorkspacesRoot $WorkspacesRoot |
        Where-Object {
            -not (Test-EdtWtSamePath -A $_.FullName -B $ExcludeWorkspace) -and
            (Get-EdtWtMcpPort -WorkspaceDir $_.FullName) -eq $Port
        } |
        ForEach-Object { "$($_.Parent.Name)\$($_.Name)" }
}

function Get-EdtWtPortOwner {
    <#
      Кто слушает TCP-порт Port. IsOwner - это процесс, работающий на WorkspaceDir
      (по -data). Слушателей на разных адресах может быть несколько: берётся
      владелец рабочей области, а без него - первый.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][int]$Port,
        [Parameter(Mandatory)][string]$WorkspaceDir
    )

    $result = [pscustomobject]@{
        Listening   = $false
        ProcessId   = $null
        ProcessName = ''
        CommandLine = ''
        IsOwner     = $false
    }
    $listeners = @(Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue)

    foreach ($processId in @($listeners | ForEach-Object { [int]$_.OwningProcess } | Select-Object -Unique)) {
        $proc = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId = $processId" -ErrorAction SilentlyContinue
        $isOwner = [bool]($proc -and (Test-EdtWtProcessOnWorkspace -CommandLine $proc.CommandLine -WorkspaceDir $WorkspaceDir))
        if ($result.Listening -and -not $isOwner) { continue }

        $result.Listening = $true
        $result.ProcessId = $processId
        $result.ProcessName = $proc ? [string]$proc.Name : ''
        $result.CommandLine = $proc ? [string]$proc.CommandLine : ''
        $result.IsOwner = $isOwner
        if ($isOwner) { break }
    }
    return $result
}

function Format-EdtWtPortOwner {
    <#
      Слушатель порта (результат Get-EdtWtPortOwner) для сообщения об ошибке:
      "PID 5151, рабочая область demo\feature-T-1". Область - из -data процесса;
      у постороннего процесса её нет, остаётся только PID.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]$Owner,
        [Parameter(Mandatory)][string]$WorkspacesRoot
    )

    $data = Get-EdtWtDataArgument -CommandLine $Owner.CommandLine
    if (-not $data) { return "PID $($Owner.ProcessId)" }

    $known = @(Get-EdtWtWorkspaceDirs -WorkspacesRoot $WorkspacesRoot |
            Where-Object { Test-EdtWtSamePath -A $_.FullName -B $data } |
            ForEach-Object { "$($_.Parent.Name)\$($_.Name)" })
    $label = $known ? $known[0] : $data
    return "PID $($Owner.ProcessId), рабочая область $label"
}

function Get-EdtWtMcpPortFix {
    <#
      Команда, переназначающая порт одной из областей Holders (Project, Worktree).
      Имя области - не имя ветки (edt open demo feature-T-1 создал бы новую ветку),
      поэтому ветка берётся из git. edt open <проект> <ветка> годится, только если
      Resolve-EdtWtBranchName не дополнит ветку префиксом; иначе команда выполняется
      из каталога worktree.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][EdtConfig]$Config,
        [Parameter(Mandatory)][object[]]$Holders
    )

    $prefix = $Config.git.branch_prefix ?? ''
    $fromDir = $null
    foreach ($holder in $Holders) {
        # edt open работает только с зарегистрированным проектом.
        if (-not $Config.projects.ContainsKey($holder.Project)) { continue }
        $worktree = (Get-EdtWtWorktreeMap -RepoPath (Join-Path $Config.paths.repos_root $holder.Project))[$holder.Worktree]
        if (-not $worktree -or -not (Test-Path -LiteralPath $worktree.Path)) { continue }

        if ($worktree.Branch -and (Resolve-EdtWtBranchName -Name $worktree.Branch -Prefix $prefix) -eq $worktree.Branch) {
            $project = ($holder.Project -match '\s') ? "`"$($holder.Project)`"" : $holder.Project
            return "edt open $project $($worktree.Branch) -McpPort auto"
        }
        $fromDir ??= "cd `"$($worktree.Path)`"; edt open -McpPort auto"
    }
    return ($fromDir ?? 'edt open -McpPort auto (из каталога worktree одной из этих областей)')
}

function Test-EdtWtMcpEndpoint {
    <#
      Опрос сервера EDT-MCP на 127.0.0.1:Port: initialize, затем list_projects.
      State: ready - все открытые EDT-проекты готовы; loading - ещё нет;
      unknown - сервер не ответил как ожидалось (причина в Error). Не бросает
      исключений. TimeoutSec действует на каждый запрос.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][int]$Port,
        [int]$TimeoutSec = 5
    )

    # Свойство объекта из JSON; $null, если объекта или свойства нет.
    $get = {
        param($Object, [string]$Name)
        if ($Object -is [pscustomobject] -and $Object.PSObject.Properties[$Name]) {
            $Object.PSObject.Properties[$Name].Value
        }
    }

    $url = "http://127.0.0.1:$Port/mcp"
    $client = $null
    $session = @{ Id = $null }

    # POST одного JSON-RPC сообщения в текущей сессии.
    $send = {
        param([hashtable]$Message)

        $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Post, $url)
        $null = $request.Headers.TryAddWithoutValidation('Accept', 'application/json, text/event-stream')
        if ($session.Id) { $null = $request.Headers.TryAddWithoutValidation('Mcp-Session-Id', $session.Id) }
        $json = $Message | ConvertTo-Json -Depth 5 -Compress
        $request.Content = [System.Net.Http.StringContent]::new($json, [System.Text.Encoding]::UTF8, 'application/json')

        $client.SendAsync($request).GetAwaiter().GetResult()
    }

    # Запрос; возвращает result ответа (простой JSON или SSE).
    $invoke = {
        param([int]$Id, [string]$Method, [hashtable]$Params)

        $response = & $send @{ jsonrpc = '2.0'; id = $Id; method = $Method; params = $Params }
        if (-not $response.IsSuccessStatusCode) { throw "HTTP $([int]$response.StatusCode) на $Method" }
        $header = $null
        if ($response.Headers.TryGetValues('Mcp-Session-Id', [ref]$header)) {
            $session.Id = @($header)[0]
        }

        $body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $messages = if ($response.Content.Headers.ContentType?.MediaType -eq 'text/event-stream') {
            foreach ($sseEvent in ($body -split '\r?\n\r?\n')) {
                $data = @($sseEvent -split '\r?\n' | Where-Object { $_.StartsWith('data:') } | ForEach-Object { $_.Substring(5).TrimStart() })
                if ($data) { ($data -join "`n") | ConvertFrom-Json }
            }
        } else {
            $body | ConvertFrom-Json
        }

        $message = $messages | Where-Object { (& $get $_ 'id') -eq $Id } | Select-Object -First 1
        if (-not $message) { throw "Нет ответа на $Method" }
        $rpcError = & $get $message 'error'
        if ($rpcError) { throw "Ошибка на ${Method}: $(& $get $rpcError 'message')" }
        return (& $get $message 'result')
    }

    try {
        $client = [System.Net.Http.HttpClient]::new()
        $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)

        $null = & $invoke 1 'initialize' @{
            protocolVersion = '2024-11-05'
            capabilities    = @{}
            clientInfo      = @{ name = 'EdtWorktree'; version = '5.0' }
        }
        try {
            $null = & $send @{ jsonrpc = '2.0'; method = 'notifications/initialized' }
        } catch {
            Write-Verbose "notifications/initialized не отправлено: $($_.Exception.Message)"
        }
        $result = & $invoke 2 'tools/call' @{ name = 'list_projects'; arguments = @{ format = 'json' } }

        $text = & $get (& $get $result 'content' | Select-Object -First 1) 'text'
        if ((& $get $result 'isError') -eq $true) { throw "list_projects: $text" }

        $payload = & $get $result 'structuredContent'
        if (-not ($payload -and $payload.PSObject.Properties['projects'])) {
            $payload = ($text -and $text.TrimStart().StartsWith('{')) ? ($text | ConvertFrom-Json) : $result
        }
        if (-not ($payload -and $payload.PSObject.Properties['projects'])) { throw 'В ответе list_projects нет списка проектов' }

        $all = @($payload.projects | Where-Object { $_ })
        $counted = @($all | Where-Object { (& $get $_ 'open') -ne $false -and (& $get $_ 'edtProject') -ne $false })
        $notReady = @($counted | Where-Object { (& $get $_ 'state') -ne 'ready' })

        return [pscustomobject]@{
            State    = ($counted.Count -gt 0 -and $notReady.Count -eq 0) ? 'ready' : 'loading'
            Projects = [pscustomobject[]]@($all | ForEach-Object {
                    [pscustomobject]@{ Name = [string](& $get $_ 'name'); State = [string](& $get $_ 'state') }
                })
            Error    = ''
        }
    } catch {
        return [pscustomobject]@{
            State    = 'unknown'
            Projects = [pscustomobject[]]@()
            Error    = $_.Exception.GetBaseException().Message
        }
    } finally {
        if ($client) {
            if ($session.Id) {
                try {
                    $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Delete, $url)
                    $null = $request.Headers.TryAddWithoutValidation('Mcp-Session-Id', $session.Id)
                    $null = $client.SendAsync($request).GetAwaiter().GetResult()
                } catch {
                    Write-Verbose "Сессия MCP не закрыта: $($_.Exception.Message)"
                }
            }
            $client.Dispose()
        }
    }
}

function Wait-EdtWtMcpReady {
    <#
      Ждёт, пока IDE рабочей области ответит на порту MCP и все проекты будут
      ready; возвращает последний результат Test-EdtWtMcpEndpoint. Ошибка - порт
      занял другой процесс, IDE закрылась или вышел TimeoutSec (по часам).
      Сама IDE не закрывается.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$WorkspaceDir,
        [Parameter(Mandatory)][int]$Port,
        [int]$TimeoutSec = 600,
        [int]$PollIntervalSec = 3
    )

    $deadline = [DateTime]::UtcNow.AddSeconds($TimeoutSec)
    $lastState = 'starting'
    $lastError = ''
    while ([DateTime]::UtcNow -lt $deadline) {
        $owner = Get-EdtWtPortOwner -Port $Port -WorkspaceDir $WorkspaceDir
        if ($owner.Listening -and -not $owner.IsOwner) {
            $root = (Get-EdtWtConfig).paths.workspaces_root -replace '/', '\'
            throw "Порт $Port занят другим процессом ($(Format-EdtWtPortOwner -Owner $owner -WorkspacesRoot $root)). Закройте IDE области $WorkspaceDir, если она открыта, и выполните из её worktree: edt open -McpPort auto"
        }
        if (-not $owner.Listening -and @(Get-EdtWtWorkspaceProcesses -WorkspaceDir $WorkspaceDir).Count -eq 0) {
            throw "IDE закрылась до готовности MCP на порту $Port (последнее состояние: $lastState)."
        }

        if ($owner.Listening) {
            $remaining = ($deadline - [DateTime]::UtcNow).TotalSeconds
            $probeTimeout = [int][Math]::Max(1, [Math]::Min(5, [Math]::Ceiling($remaining / 4)))
            $probe = Test-EdtWtMcpEndpoint -Port $Port -TimeoutSec $probeTimeout
            $lastState = $probe.State
            $lastError = $probe.Error
            if ($lastState -eq 'ready') { return $probe }
        } else {
            $lastState = 'no-mcp'
            $lastError = ''
        }

        $pause = [Math]::Min($PollIntervalSec * 1000, ($deadline - [DateTime]::UtcNow).TotalMilliseconds)
        if ($pause -gt 0) { Start-Sleep -Milliseconds ([int][Math]::Ceiling($pause)) }
    }
    $detail = $lastError ? " ($lastError)" : ''
    throw "Таймаут ожидания MCP на порту $Port ($TimeoutSec с). Последнее состояние: $lastState$detail."
}
