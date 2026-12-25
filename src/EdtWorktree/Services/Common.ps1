# ==============================================================================
# Базовые утилиты, файловые операции и блокировки (слой Common, без зависимостей)
# ==============================================================================

function Test-EdtWtSamePath {
    <#
      Равенство путей: полный путь, без хвостовых слешей, без учёта регистра.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$A,
        [Parameter(Mandatory)][AllowEmptyString()][string]$B
    )

    if ([string]::IsNullOrWhiteSpace($A) -or [string]::IsNullOrWhiteSpace($B)) { return $false }
    $na = [IO.Path]::GetFullPath($A).TrimEnd('\', '/')
    $nb = [IO.Path]::GetFullPath($B).TrimEnd('\', '/')
    return [string]::Equals($na, $nb, [StringComparison]::OrdinalIgnoreCase)
}

function ConvertTo-EdtWtSafeName {
    <#
      Заменяет недопустимые для имени каталога символы на дефис и обрезает края.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$Name
    )

    $sanitized = $Name
    foreach ($ch in @('/', '\', ':', '*', '?', '"', '<', '>', '|')) {
        $sanitized = $sanitized.Replace($ch, '-')
    }
    return $sanitized.Trim('-')
}

function Invoke-EdtWtInLocation {
    <#
      Выполняет действие в указанном каталоге, возвращая прежний. Если каталог
      не задан, действие выполняется там, где пользователь находится сейчас.
    #>
    [CmdletBinding()]
    param(
        [string]$Path,
        [Parameter(Mandatory)][scriptblock]$Action
    )

    if (-not $Path) {
        & $Action
        return
    }

    if (-not (Test-Path -LiteralPath $Path)) {
        Write-Host "    Каталог задачи не создан (сухой прогон): $Path" -ForegroundColor Gray
        return
    }

    Push-Location -LiteralPath $Path
    try { & $Action } finally { Pop-Location }
}

function Invoke-EdtWtRobocopy {
    <#
      Единая точка вызова robocopy с сохранением дат файлов и каталогов.
      По умолчанию ограничивает повторы (/R:2 /W:1), если вызывающий не передал
      явные /R: или /W: в ExtraArgs. Возвращает код robocopy (0-7 успех, >= 8 сбой).
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Destination,
        [string[]]$ExcludeDirs = @(),
        [string[]]$ExcludeFiles = @(),
        [string[]]$ExtraArgs = @(),
        [int]$RetryCount = 2,
        [int]$RetryWaitSec = 1
    )

    $rc = [System.Collections.Generic.List[string]]@(
        $Source,
        $Destination,
        '/E',
        '/COPY:DAT',
        '/DCOPY:DAT',
        '/MT:8',
        '/NFL',
        '/NDL',
        '/NJH',
        '/NJS',
        '/NP'
    )

    $hasRetry = @($ExtraArgs | Where-Object { $_ -imatch '^/R:' }).Count -gt 0
    $hasWait = @($ExtraArgs | Where-Object { $_ -imatch '^/W:' }).Count -gt 0
    if (-not $hasRetry) { $rc.Add("/R:$RetryCount") }
    if (-not $hasWait) { $rc.Add("/W:$RetryWaitSec") }

    if ($ExcludeDirs.Count -gt 0) {
        $rc.Add('/XD')
        foreach ($d in $ExcludeDirs) { $rc.Add($d) }
    }
    if ($ExcludeFiles.Count -gt 0) {
        $rc.Add('/XF')
        foreach ($f in $ExcludeFiles) { $rc.Add($f) }
    }
    if ($ExtraArgs.Count -gt 0) {
        foreach ($arg in $ExtraArgs) { $rc.Add($arg) }
    }

    & robocopy @rc 2>&1 | Out-Null
    return [int]($LASTEXITCODE ?? 0)
}

function Enter-EdtWtFileLock {
    <#
      Захватывает эксклюзивную файловую блокировку по указанному пути и
      записывает в неё PID и время захвата. При занятой блокировке бросает
      [EdtLockException]. Возвращает открытый [IO.FileStream].
    #>
    [CmdletBinding()]
    [OutputType([IO.FileStream])]
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$Description = ''
    )

    $parent = Split-Path -Path $Path -Parent
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        $null = New-Item -ItemType Directory -Path $parent -Force
    }

    try {
        $stream = [IO.File]::Open($Path, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
    } catch [IO.IOException] {
        $suffix = $Description ? " ($Description)" : ''
        throw [EdtLockException]::new("Блокировка занята: $Path$suffix", $Path)
    }

    try {
        $stream.SetLength(0)
        $meta = "pid=$PID`ntimestamp=$([DateTimeOffset]::UtcNow.ToString('o'))`n"
        $bytes = [Text.Encoding]::UTF8.GetBytes($meta)
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush()
    } catch {
        $stream.Dispose()
        throw
    }

    return $stream
}

function Exit-EdtWtFileLock {
    <#
      Освобождает дескриптор файловой блокировки и при передаче $Path удаляет
      lock-файл, игнорируя ошибки ввода-вывода.
    #>
    [CmdletBinding()]
    param(
        [AllowNull()][IO.FileStream]$Handle,
        [string]$Path
    )

    if ($null -ne $Handle) {
        try {
            $Handle.Dispose()
        } catch [IO.IOException] {
            Write-Verbose "Ошибка освобождения блокировки: $($_.Exception.Message)"
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($Path)) {
        try {
            if ([IO.File]::Exists($Path)) {
                [IO.File]::Delete($Path)
            }
        } catch [IO.IOException] {
            Write-Verbose "Не удалось удалить файл блокировки ${Path}: $($_.Exception.Message)"
        } catch [UnauthorizedAccessException] {
            Write-Verbose "Нет доступа к удалению файла блокировки ${Path}: $($_.Exception.Message)"
        }
    }
}
