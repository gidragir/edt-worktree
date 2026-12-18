function Get-EdtWtGitIndexPath {
    <#
      Полный путь индекса каталога (клона или worktree). В worktree `.git` - файл,
      индекс лежит в .git\worktrees\<имя>, поэтому путь спрашивается у git.
      Нет репозитория - $null.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Path)

    $p = Invoke-EdtWtGit -C $Path rev-parse --git-path index 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $p) { return $null }
    $p = ([string]@($p)[0]) -replace '/', '\'
    if (-not [System.IO.Path]::IsPathRooted($p)) { $p = Join-Path $Path $p }
    return [System.IO.Path]::GetFullPath($p)
}
