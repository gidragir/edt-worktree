function Get-EdtWtWorktreeMap {
    <#
      Worktree клона по именам их рабочих областей (как в Get-EdtWtContext: ветка,
      без ветки - имя каталога): имя -> Path, Branch (у отсоединённого HEAD - $null).
      Нет клона - пустая таблица.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param([Parameter(Mandatory)][string]$RepoPath)

    $map = @{}
    if (-not (Test-Path -LiteralPath (Join-Path $RepoPath '.git'))) { return $map }

    $path = $null
    foreach ($line in Invoke-EdtWtGit -C $RepoPath worktree list --porcelain 2>$null) {
        if ($line -match '^worktree\s+(.+)$') {
            $path = $Matches[1] -replace '/', '\'
        } elseif ($line -match '^branch\s+refs/heads/(.+)$') {
            $map[(ConvertTo-EdtWtSafeName $Matches[1])] = [pscustomobject]@{ Path = $path; Branch = $Matches[1] }
        } elseif ($line -eq 'detached') {
            $map[(ConvertTo-EdtWtSafeName (Split-Path -Leaf $path))] = [pscustomobject]@{ Path = $path; Branch = $null }
        }
    }
    return $map
}
