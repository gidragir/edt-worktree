function Get-EdtWtWorkspaceDirs {
    <#
      Каталоги рабочих областей <WorkspacesRoot>\<project>\<ws>, включая
      эталоны _reference; с ProjectName - только этого проекта. Нет корня - пусто.
    #>
    [CmdletBinding()]
    [OutputType([System.IO.DirectoryInfo])]
    param(
        [Parameter(Mandatory)][string]$WorkspacesRoot,
        [string]$ProjectName = ''
    )

    Get-ChildItem -LiteralPath $WorkspacesRoot -Directory -ErrorAction SilentlyContinue |
        Where-Object { -not $ProjectName -or $_.Name -eq $ProjectName } |
        Get-ChildItem -Directory -ErrorAction SilentlyContinue
}
