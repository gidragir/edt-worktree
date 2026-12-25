function Get-EdtMcpEndpoint {
    <#
    .SYNOPSIS
        Показывает адреса MCP-серверов рабочих областей 1C:EDT.

    .DESCRIPTION
        Строка на рабочую область, у которой задан порт MCP или запущена IDE.
        Только чтение. Без заданного порта берётся умолчание плагина EDT-MCP,
        8765. State: ready - порт слушает IDE области и все проекты готовы;
        loading - проекты ещё не готовы; no-mcp - IDE запущена, порт не
        слушается; conflict - порт слушает другой процесс; unknown - порт её,
        но MCP не ответил; closed - IDE не запущена.

    .PARAMETER ProjectName
        Ограничить выборку одним проектом.

    .PARAMETER Json
        Вернуть одну строку с JSON-массивом, без сообщений для человека. Символы
        вне ASCII записаны как \uXXXX, поэтому кодировка консоли их не искажает.

    .EXAMPLE
        Get-EdtMcpEndpoint

    .EXAMPLE
        Get-EdtMcpEndpoint -ProjectName retail -Json
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject], [string])]
    param(
        [string]$ProjectName,
        [switch]$Json
    )

    # Первое чтение конфига 2.x переносит его и печатает отчёт. С -Json stdout - только JSON,
    # поэтому отчёт уходит в stderr.
    $cfg = if ($Json) {
        Get-EdtWtConfig 6>&1 | ForEach-Object {
            if ($_ -is [System.Management.Automation.InformationRecord]) { [Console]::Error.WriteLine("$_") } else { $_ }
        }
    } else { Get-EdtWtConfig }
    $root = $cfg.paths.workspaces_root -replace '/', '\'

    $rows = [System.Collections.Generic.List[object]]::new()
    $worktrees = @{}   # проект -> карта Get-EdtWtWorktreeMap

    foreach ($wsDir in Get-EdtWtWorkspaceDirs -WorkspacesRoot $root -ProjectName $ProjectName) {
        $workspace = $wsDir.FullName
        $port = Get-EdtWtMcpPort -WorkspaceDir $workspace
        $procs = @(Get-EdtWtWorkspaceProcesses -WorkspaceDir $workspace)
        if ($null -eq $port -and $procs.Count -eq 0) { continue }
        if ($null -eq $port) { $port = 8765 }

        $project = $wsDir.Parent.Name
        if (-not $worktrees.ContainsKey($project)) {
            $worktrees[$project] = if ($cfg.paths.repos_root) { Get-EdtWtWorktreeMap -RepoPath (Join-Path $cfg.paths.repos_root $project) } else { @{} }
        }

        $processId = $null
        $state = 'closed'
        if ($procs.Count -gt 0) {
            $processId = [int]$procs[0].ProcessId
            $owner = Get-EdtWtPortOwner -Port $port -WorkspaceDir $workspace
            if (-not $owner.Listening) {
                $state = 'no-mcp'
            } elseif (-not $owner.IsOwner) {
                $state = 'conflict'
            } else {
                $processId = [int]$owner.ProcessId
                $state = (Test-EdtWtMcpEndpoint -Port $port).State
            }
        }

        $rows.Add([pscustomobject]@{
                PSTypeName = 'EdtWorktree.McpEndpoint'
                Project    = $project
                Worktree   = $wsDir.Name
                CodePath   = [string](Get-EdtWtProperty $worktrees[$project][$wsDir.Name] 'Path')
                Workspace  = $workspace
                Port       = $port
                Url        = "http://localhost:$port/mcp"
                ProcessId  = $processId
                State      = $state
            })
    }

    if ($Json) {
        return (ConvertTo-Json -InputObject @($rows.ToArray()) -Depth 5 -Compress -EscapeHandling EscapeNonAscii)
    }
    if ($rows.Count -eq 0) {
        Write-Host "Рабочие области с портом MCP или запущенной IDE не найдены в $root" -ForegroundColor Yellow
        return
    }
    return $rows.ToArray()
}
