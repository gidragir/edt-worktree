function Get-EdtWtSourceTimes {
    <#
      Даты изменения файлов EDT-проектов клона, содержимое которых совпадает с
      указанным коммитом: словарь "путь от корня клона" -> ticks UTC. Файлы вне
      проектов, неотслеживаемые и изменённые относительно коммита не входят.
      Нет такого коммита или git завершился с ошибкой - $null.
    #>
    [OutputType([System.Collections.Generic.Dictionary[string, long]])]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$Commit
    )

    $tracked = @(Invoke-EdtWtGit -C $RepoPath ls-tree -r --name-only $Commit 2>$null)
    if ($LASTEXITCODE -ne 0) { return $null }
    $changed = Get-EdtWtChangedFiles -RepoPath $RepoPath -Commit $Commit
    if ($null -eq $changed) { return $null }

    $roots = @($tracked -match '(^|/)\.project$' | ForEach-Object { [regex]::Escape($_.Substring(0, $_.Length - '.project'.Length)) })
    $inProject = [regex]::new("^(?:$($roots -join '|'))")
    $missing = [System.IO.File]::GetLastWriteTimeUtc((Join-Path $RepoPath ([guid]::NewGuid().ToString('N')))).Ticks

    $times = [System.Collections.Generic.Dictionary[string, long]]::new([System.StringComparer]::Ordinal)
    if ($roots.Count -eq 0) { return , $times }
    foreach ($rel in $tracked) {
        if (-not $inProject.IsMatch($rel) -or $changed.Contains($rel)) { continue }
        $ticks = [System.IO.File]::GetLastWriteTimeUtc("$RepoPath\$rel").Ticks
        if ($ticks -ne $missing) { $times[$rel] = $ticks }
    }
    return , $times
}
