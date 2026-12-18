function Get-EdtWtChangedFiles {
    <#
      Файлы рабочего каталога, отличающиеся от коммита (закоммиченные и
      незакоммиченные правки): множество путей от корня репозитория.
      Ошибка git (нет такого коммита) - $null.
    #>
    [OutputType([System.Collections.Generic.HashSet[string]])]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$Commit
    )

    $files = @(Invoke-EdtWtGit -C $RepoPath diff --no-ext-diff --no-renames --name-only $Commit 2>$null)
    if ($LASTEXITCODE -ne 0) { return $null }
    return , [System.Collections.Generic.HashSet[string]]::new([string[]]$files, [System.StringComparer]::Ordinal)
}
