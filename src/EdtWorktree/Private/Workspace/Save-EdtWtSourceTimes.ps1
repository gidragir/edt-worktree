function Save-EdtWtSourceTimes {
    <#
      Записывает рядом с отметкой сборки эталона даты файлов, из которых он
      собран (строки "ticks<TAB>путь"). По ним edt open выравнивает даты файлов
      worktree: см. Sync-EdtWtSourceTimes.
    #>
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$Commit,
        [Parameter(Mandatory)][string]$WorkspaceDir
    )

    $times = Get-EdtWtSourceTimes -RepoPath $RepoPath -Commit $Commit
    if ($null -eq $times) { return }
    $lines = [System.Collections.Generic.List[string]]::new($times.Count)
    foreach ($pair in $times.GetEnumerator()) { $lines.Add("$($pair.Value)`t$($pair.Key)") }
    [System.IO.File]::WriteAllLines((Join-Path $WorkspaceDir $script:EdtWtSourceTimesName), $lines, [System.Text.UTF8Encoding]::new($false))
}
