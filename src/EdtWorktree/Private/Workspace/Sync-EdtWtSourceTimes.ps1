function Sync-EdtWtSourceTimes {
    <#
      Ставит файлам worktree, совпадающим с коммитом эталона, даты, которые эти
      файлы имели при сборке эталона. Eclipse решает по дате, менялся ли файл, а
      git worktree add даёт всем файлам новую: без выравнивания EDT заново
      сверяет и пересобирает все проекты, хотя эталон прогрет.

      Вызывается только для области, только что склонированной из эталона: EDT
      обжитой области уже запомнил нынешние даты, их смена вызвала бы такую же
      полную сверку. Возвращает число выровненных файлов. Сбой не мешает открыть
      область, она лишь загрузится медленнее.

      Файл с уже верной датой пропускается; git update-index вызывается, только
      если изменена хотя бы одна дата (у worktree, созданного `edt new`, даты уже
      верны, и обновлять индекс незачем).
    #>
    [OutputType([int])]
    param([Parameter(Mandatory)]$Context)

    $stamp = Get-EdtWtReferenceStamp -WorkspaceDir $Context.ReferenceWsDir
    $commit = Get-EdtWtProperty $stamp 'commit' ''
    if (-not $commit) { return 0 }

    # Файл дат есть только у эталона с индексом полнотекстового поиска (см. warmup).
    # Без него выравнивать нельзя: EDT индексирует лишь файлы, которые счёл
    # изменёнными, и поиск по тексту в новой области остался бы почти пустым.
    $file = Join-Path $Context.ReferenceWsDir $script:EdtWtSourceTimesName
    if (-not (Test-Path -LiteralPath $file)) {
        Write-Host "    [warn] Эталон собран прежней версией модуля: первая загрузка EDT будет долгой. Пересоберите его: edt warmup $($Context.ProjectId)" -ForegroundColor Yellow
        return 0
    }
    $times = [System.Collections.Generic.Dictionary[string, long]]::new([System.StringComparer]::Ordinal)
    foreach ($line in [System.IO.File]::ReadLines($file)) {
        $tab = $line.IndexOf("`t")
        if ($tab -gt 0) { $times[$line.Substring($tab + 1)] = [long]$line.Substring(0, $tab) }
    }

    $changed = Get-EdtWtChangedFiles -RepoPath $Context.WorktreePath -Commit $commit
    if ($null -eq $changed) {
        Write-Host "    [warn] Не удалось сравнить worktree с эталоном (коммит $commit): первая загрузка EDT будет долгой." -ForegroundColor Yellow
        return 0
    }

    $aligned = 0
    $failed = 0
    foreach ($pair in $times.GetEnumerator()) {
        if ($changed.Contains($pair.Key)) { continue }
        $path = "$($Context.WorktreePath)\$($pair.Key)"
        if (-not [System.IO.File]::Exists($path)) { continue }
        try {
            if ([System.IO.File]::GetLastWriteTimeUtc($path).Ticks -eq $pair.Value) { continue }
            [System.IO.File]::SetLastWriteTimeUtc($path, [datetime]::new($pair.Value, [System.DateTimeKind]::Utc))
            $aligned++
        } catch {
            $failed++
        }
    }
    # git помнит прежние даты: без обновления индекса первый git status перечитал бы все файлы.
    if ($aligned -gt 0) {
        Invoke-EdtWtGit -C $Context.WorktreePath update-index -q --refresh 2>$null | Out-Null
    }

    Write-Host "    ✓ Даты файлов выровнены по эталону: $aligned, отличаются от эталона: $($changed.Count)." -ForegroundColor Green
    if ($failed -gt 0) {
        Write-Host "    [warn] Не удалось изменить дату файлов: $failed (заняты или только для чтения)." -ForegroundColor Yellow
    }
    return $aligned
}
