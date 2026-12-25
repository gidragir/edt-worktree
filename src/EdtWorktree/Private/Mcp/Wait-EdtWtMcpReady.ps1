function Wait-EdtWtMcpReady {
    <#
      Ждёт, пока IDE рабочей области ответит на порту MCP и все проекты будут
      ready; возвращает последний результат Test-EdtWtMcpEndpoint. Ошибка - порт
      занял другой процесс, IDE закрылась или вышел TimeoutSec (по часам; в тексте -
      последнее состояние и причина от опроса). Сама IDE не закрывается.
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
            # Опрос - до четырёх запросов подряд, поэтому предел на запрос - доля остатка.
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
    throw "Таймаут ожидания MCP на порту $Port ($TimeoutSec с). Последнее состояние: $lastState$(if ($lastError) { " ($lastError)" })."
}
