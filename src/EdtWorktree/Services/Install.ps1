# ==============================================================================
# Сервис видов установки, постоянного shim и управления PATH.
# Поддерживаются только Gallery, Zip и Dev ([EdtInstallKind]).
# ==============================================================================

function Get-EdtWtGalleryInstall {
    <#
      Установлен ли модуль EdtWorktree этой версии из PowerShell Gallery.
      Сначала PSResourceGet (Get-InstalledPSResource), при его отсутствии - PowerShellGet
      (Get-InstalledModule). Любая ошибка даёт $false.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param([Parameter(Mandatory)][string]$Version)

    try {
        if (Get-Command -Name Get-InstalledPSResource -ErrorAction SilentlyContinue) {
            return [bool](Get-InstalledPSResource -Name EdtWorktree -Version $Version -ErrorAction Stop)
        }
        if (Get-Command -Name Get-InstalledModule -ErrorAction SilentlyContinue) {
            return [bool](Get-InstalledModule -Name EdtWorktree -RequiredVersion $Version -ErrorAction Stop)
        }
    } catch {
        return $false
    }
    return $false
}

function Get-EdtWtShimDir {
    <#
      Каталог постоянного shim: не зависит от версии модуля и каталога установки.
      EDT_SHIM_DIR переопределяет (тесты), иначе %LOCALAPPDATA%\Programs\EdtWorktree\bin.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    return ($env:EDT_SHIM_DIR ? $env:EDT_SHIM_DIR : (Join-Path $env:LOCALAPPDATA 'Programs' 'EdtWorktree' 'bin'))
}

function Get-EdtWtInstallInfo {
    <#
      Вид и раскладка установки ([EdtInstallKind]).
        Dev     - ссылка модуля ведёт на <клон>\src\EdtWorktree (есть .git).
        Gallery - модуль этой версии установлен из PowerShell Gallery.
        Zip     - остальное (установщик из zip: обычный каталог в Modules).
      CloneDir задан только для Dev. Корень Modules переопределяется EDT_MODULES_DIR.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param()

    $modulesDir = $env:EDT_MODULES_DIR ? $env:EDT_MODULES_DIR : (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell' 'Modules')
    $link = Join-Path $modulesDir 'EdtWorktree'

    $mod = Get-Module -Name EdtWorktree | Select-Object -First 1
    $moduleBase = $mod ? $mod.ModuleBase : $script:EdtWtModuleRoot
    $version = $mod ? $mod.Version.ToString() : $null

    [Nullable[EdtInstallKind]]$kind = $null
    $cloneDir = $null
    $item = Get-Item -LiteralPath $link -Force -ErrorAction SilentlyContinue
    if ($item -and ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -and $item.Target) {
        $target = [string]@($item.Target)[0]
        $trimmed = $target.TrimEnd('\', '/')
        $root = [System.IO.Path]::GetFullPath((Join-Path $trimmed '..' '..'))
        if ($trimmed -like '*src\EdtWorktree' -and (Test-Path -LiteralPath (Join-Path $root '.git'))) {
            $kind = [EdtInstallKind]::Dev
            $cloneDir = $root
        }
    }
    if ($null -eq $kind) {
        $kind = ($version -and (Get-EdtWtGalleryInstall -Version $version)) ? [EdtInstallKind]::Gallery : [EdtInstallKind]::Zip
    }

    return [pscustomobject]@{
        Kind       = $kind
        ModuleBase = $moduleBase
        ModulesDir = $modulesDir
        ModuleLink = $link
        CloneDir   = $cloneDir
        ShimDir    = Get-EdtWtShimDir
        ConfigDir  = Split-Path -Parent (Get-EdtWtUserConfigPath)
    }
}

function Install-EdtWtShim {
    <#
      Копирует edt.cmd и edt.ps1 из bin\shim модуля в постоянный каталог
      Get-EdtWtShimDir и добавляет его в PATH пользователя (EDT_PATH_SCOPE=Process -
      только процесса) без дублей. Каталог всегда попадает в $env:Path текущего процесса.
      Запрещает установку внутрь любого клона EdtWorktree.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [CmdletBinding()]
    [OutputType([string])]
    param([switch]$NoPath)

    $dir = Get-EdtWtShimDir
    # Shim не кладётся внутрь клона EdtWorktree: иначе он перезапишет отслеживаемые
    # файлы и исчезнет вместе с клоном. Посторонние репозитории выше по пути не мешают.
    $probe = [System.IO.Path]::GetFullPath($dir)
    while ($probe) {
        $hasGit = Test-Path -LiteralPath (Join-Path $probe '.git')
        $hasManifest = (Test-Path -LiteralPath (Join-Path $probe 'EdtWorktree.psd1')) -or
            (Test-Path -LiteralPath (Join-Path $probe 'src' 'EdtWorktree' 'EdtWorktree.psd1'))
        if ($hasGit -and $hasManifest) {
            throw "Каталог shim $dir лежит внутри клона EdtWorktree $probe. Укажите другой каталог в EDT_SHIM_DIR."
        }
        $probe = Split-Path -Parent $probe
    }

    $template = Join-Path $script:EdtWtModuleRoot 'bin' 'shim'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    foreach ($name in 'edt.cmd', 'edt.ps1') {
        Copy-Item -LiteralPath (Join-Path $template $name) -Destination (Join-Path $dir $name) -Force
    }

    if (-not $NoPath -and $env:EDT_PATH_SCOPE -ne 'Process') {
        $userPath = [string][Environment]::GetEnvironmentVariable('Path', 'User')
        $has = $false
        foreach ($part in $userPath -split ';') {
            if ([string]::IsNullOrWhiteSpace($part)) { continue }
            try { if (Test-EdtWtSamePath -A $part -B $dir) { $has = $true; break } } catch { Write-Verbose $_.Exception.Message }
        }
        if (-not $has) {
            $newUser = $userPath ? ($userPath.TrimEnd(';') + ';' + $dir) : $dir
            [Environment]::SetEnvironmentVariable('Path', $newUser, 'User')
        }
    }

    $inProcess = $false
    foreach ($part in $env:Path -split ';') {
        if ([string]::IsNullOrWhiteSpace($part)) { continue }
        try { if (Test-EdtWtSamePath -A $part -B $dir) { $inProcess = $true; break } } catch { Write-Verbose $_.Exception.Message }
    }
    if (-not $inProcess) { $env:Path = $env:Path.TrimEnd(';') + ';' + $dir }
    return $dir
}

function Remove-EdtWtModuleLink {
    <#
      Удаляет ссылку модуля. Для junction/symlink удаляется только сама ссылка
      (нерекурсивное Directory.Delete), цель не затрагивается.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [CmdletBinding()]
    [OutputType([void])]
    param([Parameter(Mandatory)][string]$Path)

    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item) { return }
    $isLink = [bool]($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
    if ($isLink) {
        [System.IO.Directory]::Delete($Path)
    } else {
        Remove-Item -LiteralPath $Path -Recurse -Force
    }
}

function Remove-EdtWtPathEntry {
    <#
      Убирает из значения PATH все записи, равные Entry (Test-EdtWtSamePath: без учёта
      регистра и хвостового слеша). Пустые элементы выбрасываются.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$PathValue,
        [Parameter(Mandatory)][string]$Entry
    )

    $kept = foreach ($part in $PathValue -split ';') {
        if ([string]::IsNullOrWhiteSpace($part)) { continue }
        $same = $false
        try { $same = Test-EdtWtSamePath -A $part -B $Entry } catch { $same = $false }
        if (-not $same) { $part }
    }
    return (@($kept) -join ';')
}

function Remove-EdtWtShim {
    <#
      Удаляет файлы shim и каталог (если он пуст), убирает каталог из PATH
      (пользователя - если не EDT_PATH_SCOPE=Process - и процесса).
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [CmdletBinding()]
    [OutputType([void])]
    param()

    $dir = Get-EdtWtShimDir
    foreach ($name in 'edt.cmd', 'edt.ps1') {
        Remove-Item -LiteralPath (Join-Path $dir $name) -Force -ErrorAction SilentlyContinue
    }
    if ((Test-Path -LiteralPath $dir -PathType Container) -and -not (Get-ChildItem -LiteralPath $dir -Force)) {
        Remove-Item -LiteralPath $dir -Force
    }
    if ($env:EDT_PATH_SCOPE -ne 'Process') {
        $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
        if ($userPath) {
            $newUser = Remove-EdtWtPathEntry -PathValue $userPath -Entry $dir
            if ($newUser -ne $userPath) { [Environment]::SetEnvironmentVariable('Path', $newUser, 'User') }
        }
    }
    $env:Path = Remove-EdtWtPathEntry -PathValue $env:Path -Entry $dir
}

function Test-EdtWtDirtyWorkTree {
    <#
      Состояние рабочего дерева git (только чтение): 'clean' (или это не git-каталог),
      'dirty' (есть незафиксированные изменения) или 'unverified' (.git есть, но git
      недоступен или status завершился ошибкой). При неопределённости каталог считается занятым.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath (Join-Path $Path '.git'))) { return 'clean' }
    if (-not (Get-Command -Name git -CommandType Application -ErrorAction SilentlyContinue)) { return 'unverified' }
    try {
        $global:LASTEXITCODE = 0
        $out = Invoke-EdtWtGit -C $Path status --porcelain 2>$null
        if ($LASTEXITCODE -ne 0) { return 'unverified' }
    } catch {
        return 'unverified'
    }
    return $out ? 'dirty' : 'clean'
}

function Test-EdtWtShim {
    <#
      Статус постоянного shim: 'ok', если edt.cmd лежит в Get-EdtWtShimDir и
      каталог присутствует в PATH процесса; иначе 'warn'.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    $dir = Get-EdtWtShimDir
    if (-not (Test-Path -LiteralPath (Join-Path $dir 'edt.cmd') -PathType Leaf)) { return 'warn' }
    foreach ($part in $env:Path -split ';') {
        if ([string]::IsNullOrWhiteSpace($part)) { continue }
        try { if (Test-EdtWtSamePath -A $part -B $dir) { return 'ok' } } catch { Write-Verbose $_.Exception.Message }
    }
    return 'warn'
}
