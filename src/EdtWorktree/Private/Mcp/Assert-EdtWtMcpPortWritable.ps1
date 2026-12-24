function Assert-EdtWtMcpPortWritable {
    <#
      Ошибка, если рабочая область открыта в IDE: EDT перезаписывает настройки при
      выходе, и записанный порт MCP пропал бы.
    #>
    param([Parameter(Mandatory)][string]$WorkspaceDir)

    $running = @(Get-EdtWtWorkspaceProcesses -WorkspaceDir $WorkspaceDir)
    if ($running.Count -eq 0) { return }

    $busy = ($running | ForEach-Object { "$($_.Name):$($_.ProcessId)" }) -join ', '
    $port = Get-EdtWtMcpPort -WorkspaceDir $WorkspaceDir
    $current = if ($null -ne $port) { "$port" } else { 'не задан' }
    throw "Порт MCP не изменить: рабочая область $WorkspaceDir открыта в EDT ($busy), а EDT перезаписывает настройки при выходе. Текущий порт: $current. Закройте IDE и повторите команду."
}
