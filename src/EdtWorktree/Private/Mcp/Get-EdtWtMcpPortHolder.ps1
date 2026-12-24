function Get-EdtWtMcpPortHolder {
    <#
      Рабочие области <WorkspacesRoot>\<project>\<ws>, в настройках которых записан
      порт MCP Port, кроме ExcludeWorkspace. Возвращает имена вида <project>\<ws>.
    #>
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$WorkspacesRoot,
        [Parameter(Mandatory)][int]$Port,
        [string]$ExcludeWorkspace = ''
    )

    Get-ChildItem -LiteralPath $WorkspacesRoot -Directory -ErrorAction SilentlyContinue |
        Get-ChildItem -Directory -ErrorAction SilentlyContinue |
        Where-Object { -not (Test-EdtWtSamePath $_.FullName $ExcludeWorkspace) -and (Get-EdtWtMcpPort -WorkspaceDir $_.FullName) -eq $Port } |
        ForEach-Object { "$($_.Parent.Name)\$($_.Name)" }
}
