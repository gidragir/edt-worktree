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
        [Parameter(Mandatory)][PSCustomObject]$Config,
        [Parameter(Mandatory)][object[]]$Holders
    )

    $prefix = [string](Get-EdtWtProperty $Config.git 'branch_prefix' '')
    $fromDir = $null
    foreach ($holder in $Holders) {
        # edt open работает только с зарегистрированным проектом.
        if (-not $Config.projects.PSObject.Properties[$holder.Project]) { continue }
        $worktree = (Get-EdtWtWorktreeMap -RepoPath (Join-Path $Config.paths.repos_root $holder.Project))[$holder.Worktree]
        if (-not $worktree -or -not (Test-Path -LiteralPath $worktree.Path)) { continue }

        if ($worktree.Branch -and (Resolve-EdtWtBranchName -Name $worktree.Branch -Prefix $prefix) -eq $worktree.Branch) {
            $project = if ($holder.Project -match '\s') { "`"$($holder.Project)`"" } else { $holder.Project }
            return "edt open $project $($worktree.Branch) -McpPort auto"
        }
        if (-not $fromDir) { $fromDir = "cd `"$($worktree.Path)`"; edt open -McpPort auto" }
    }
    if ($fromDir) { return $fromDir }
    return 'edt open -McpPort auto (из каталога worktree одной из этих областей)'
}
