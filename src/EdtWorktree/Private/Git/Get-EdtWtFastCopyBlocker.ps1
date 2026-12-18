function Get-EdtWtFastCopyBlocker {
    <#
      Можно ли взять клон за основу нового worktree (копия файлов и индекса).
      Возвращает причину отказа одной строкой, пустая строка - можно. Клон только
      читается. Отказ: нет индекса; в индексе есть записи skip-worktree,
      assume-unchanged или конфликт (assume-unchanged скрыл бы в новом worktree чужую
      незакоммиченную правку); индекс разделён; включён core.fsmonitor (его отметки
      относятся к клону); есть подмодули.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$RepoPath)

    $index = Get-EdtWtGitIndexPath -Path $RepoPath
    if (-not $index -or -not (Test-Path -LiteralPath $index -PathType Leaf)) { return 'у клона нет индекса' }

    $shared = Invoke-EdtWtGit -C $RepoPath rev-parse --shared-index-path 2>$null
    if ($LASTEXITCODE -ne 0) { return 'не удалось проверить, разделён ли индекс клона' }
    if ((@($shared) -join '').Trim()) { return 'индекс клона разделён (split index)' }

    $fsmonitor = Invoke-EdtWtGit -C $RepoPath config --get core.fsmonitor 2>$null
    if ($LASTEXITCODE -eq 0 -and ((@($fsmonitor) -join '').Trim() -notmatch '^(|false|0|no|off)$')) {
        return 'в клоне включён core.fsmonitor'
    }

    # Строка: <метка> <режим> <хеш> <стадия>\t<путь>; метка H - обычная запись.
    $listing = Invoke-EdtWtGit -C $RepoPath ls-files -v -s -z 2>$null
    if ($LASTEXITCODE -ne 0) { return 'не удалось прочитать индекс клона (git ls-files)' }
    foreach ($entry in ((@($listing) -join "`n") -split "`0")) {
        if (-not $entry.Trim()) { continue }
        if (-not $entry.StartsWith('H ')) { return 'в индексе клона есть записи skip-worktree, assume-unchanged или конфликт' }
        if ($entry.Substring(2).StartsWith('160000 ')) { return 'в клоне есть подмодули' }
    }
    return ''
}
