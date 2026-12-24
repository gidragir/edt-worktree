function Set-EdtWtMcpPort {
    <#
      Записывает порт MCP-сервера (1024..65535) в файл настроек рабочей области Eclipse.
      Сохраняет остальные ключи файла и гарантирует наличие eclipse.preferences.version=1.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)][string]$WorkspaceDir,
        [Parameter(Mandatory)][ValidateRange(1024, 65535)][int]$Port
    )

    $prefsPath = Join-Path $WorkspaceDir '.metadata\.plugins\org.eclipse.core.runtime\.settings\com.ditrix.edt.mcp.server.prefs'
    $vals = Read-EdtWtPropertiesFile -Path $prefsPath
    if (-not $vals.Contains('eclipse.preferences.version')) {
        $vals['eclipse.preferences.version'] = '1'
    }
    $vals['mcpServerPort'] = "$Port"
    Write-EdtWtPropertiesFile -Path $prefsPath -Values $vals
}
