function Initialize-EdtWtWorktreeFiles {
    <#
      Наполняет worktree, только что созданный `git worktree add --no-checkout`.
      Если клон подходит (Get-EdtWtFastCopyBlocker) - копирует его файлы и индекс
      (Copy-EdtWtCloneFiles), иначе или при сбое копии выгружает всё обычным
      `git reset --hard`. Затем `git reset --hard` дописывает отличия ветки и убирает
      незакоммиченные правки клона, и запускается хук post-checkout (--no-checkout
      его не вызывает). Выполнять только в worktree, созданном этим же вызовом:
      при откате копии каталог очищается. Клон только читается.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$RepoPath,
        [Parameter(Mandatory)][string]$WorktreePath
    )

    $reason = Get-EdtWtFastCopyBlocker -RepoPath $RepoPath
    if (-not $reason) {
        Write-Host '    Файлы и индекс копируются из клона.' -ForegroundColor Gray
        try {
            Copy-EdtWtCloneFiles -RepoPath $RepoPath -WorktreePath $WorktreePath
        } catch {
            $reason = $_.Exception.Message
        }
    }

    if ($reason) {
        Write-Host "    Обычная выгрузка файлов: $reason." -ForegroundColor Yellow
        # Убрать всё, что успела скопировать быстрая ветка: индекс и файлы. Только если
        # это worktree (в нём .git - файл): чужой каталог не очищается.
        $index = Get-EdtWtGitIndexPath -Path $WorktreePath
        if ($index) { Remove-Item -LiteralPath $index -Force -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath (Join-Path $WorktreePath '.git') -PathType Leaf) {
            Get-ChildItem -LiteralPath $WorktreePath -Force |
                Where-Object Name -ne '.git' |
                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    $out = Invoke-EdtWtGit -C $WorktreePath reset --hard -q 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git reset --hard не удался: $out" }

    $head = [string](@(Invoke-EdtWtGit -C $WorktreePath rev-parse HEAD 2>$null)[0])
    if ($LASTEXITCODE -eq 0 -and $head) {
        # '--' в кавычках: иначе PowerShell съест его как конец параметров функции.
        Invoke-EdtWtGit -C $WorktreePath hook run --ignore-missing post-checkout '--' ('0' * $head.Length) $head 1 2>&1 |
            ForEach-Object { Write-Host "    $_" }
        if ($LASTEXITCODE -ne 0) {
            Write-Host "    [warn] Хук post-checkout завершился с кодом $LASTEXITCODE." -ForegroundColor Yellow
        }
    }
}
