function Copy-EdtWtCloneFiles {
    <#
      Шаги 2-4 быстрого создания worktree: копия индекса клона (первой, с его
      датой: по ней git узнаёт файлы, изменённые в одну секунду с индексом), копия
      отслеживаемых файлов вместе с датами, обновление индекса. Неотслеживаемое в
      клоне, включая игнорируемое, не копируется. Клон только читается. При сбое
      бросает исключение с причиной; вызывающий откатывает копию.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$WorktreePath
    )

    $srcIndex = Get-EdtWtGitIndexPath -Path $RepoPath
    $dstIndex = Get-EdtWtGitIndexPath -Path $WorktreePath
    if (-not $srcIndex -or -not $dstIndex) { throw 'не удалось определить путь индекса' }

    # Список неотслеживаемого читается до копирования индекса: сбой здесь ничего не оставляет.
    $others = Invoke-EdtWtGit -C $RepoPath ls-files --others --directory -z 2>$null
    if ($LASTEXITCODE -ne 0) { throw 'git ls-files --others не удался' }
    $excludeDirs = [System.Collections.Generic.List[string]]::new()
    $excludeFiles = [System.Collections.Generic.List[string]]::new()
    $excludeDirs.Add((Join-Path $RepoPath '.git'))
    foreach ($rel in ((@($others) -join "`n") -split "`0")) {
        if (-not $rel) { continue }
        $full = Join-Path $RepoPath ($rel.TrimEnd('/') -replace '/', '\')
        if ($rel.EndsWith('/')) { $excludeDirs.Add($full) } else { $excludeFiles.Add($full) }
    }
    # Исключения идут в командной строке: список длиннее предела Windows - обычная выгрузка.
    $size = 0
    foreach ($p in @($excludeDirs) + @($excludeFiles)) { $size += $p.Length + 3 }
    if ($size -gt 24000) { throw 'неотслеживаемых файлов слишком много для командной строки robocopy' }

    $srcTime = [System.IO.File]::GetLastWriteTimeUtc($srcIndex)
    [System.IO.File]::Copy($srcIndex, $dstIndex, $true)
    [System.IO.File]::SetLastWriteTimeUtc($dstIndex, $srcTime)

    $code = Invoke-EdtWtRobocopy -Source $RepoPath -Destination $WorktreePath -ExcludeDirs $excludeDirs.ToArray() -ExcludeFiles $excludeFiles.ToArray()
    if ($code -ge 8) { throw "robocopy завершился с кодом $code" }

    # Файл, у которого не совпали служебные отметки, сохраняет дату, если содержимое то же.
    Invoke-EdtWtGit -C $WorktreePath update-index -q --refresh 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "git update-index --refresh завершился с кодом $LASTEXITCODE" }
}
