function Get-EdtWtMcpPort {
    <#
      Читает порт MCP-сервера из настроек рабочей области Eclipse
      (.metadata\.plugins\org.eclipse.core.runtime\.settings\com.ditrix.edt.mcp.server.prefs).
      Возвращает $null, если файл/ключ отсутствует или значение не является целым в 1024..65535.
    #>
    [OutputType([Nullable[int]])]
    param([Parameter(Mandatory)][string]$WorkspaceDir)

    $prefsPath = Join-Path $WorkspaceDir '.metadata\.plugins\org.eclipse.core.runtime\.settings\com.ditrix.edt.mcp.server.prefs'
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
