# ==============================================================================
# Services/Edt.ps1 — Установка 1C:EDT, JVM, 1cedt.ini, запуск GUI/CLI и процессы
# Слой: Edt (может вызывать Common..Eclipse; без зависимостей вверх).
# ==============================================================================

function ConvertTo-EdtWtHeapMb {
    <#
      Единый парсер размера кучи из конфига ('16g', '8192m') в мегабайты.
    #>
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][string]$Value
    )

    if ($Value -notmatch '^\s*(\d+)\s*([gGmM])\s*$') {
        throw [EdtUsageException]::new("Неверный размер кучи '$Value': ожидается число с g или m, например 16g.")
    }
    [int64]$n = [int64]$Matches[1]
    if ($Matches[2] -in 'g', 'G') { return [int]($n * 1024) }
    return [int]$n
}

function Read-EdtWtIni {
    <#
      Единый помощник чтения 1cedt.ini рядом с 1cedt.exe / 1cedtcli.exe.
      Принимает путь к ini-файлу, исполняемому файлу или каталогу установки EDT.
      Возвращает объект с секциями до и после -vmargs либо $null, если файл не найден.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$EdtPath
    )

    $iniPath = if ($EdtPath.EndsWith('.ini', [System.StringComparison]::OrdinalIgnoreCase)) {
        $EdtPath
    } elseif (Test-Path -LiteralPath $EdtPath -PathType Container) {
        Join-Path $EdtPath '1cedt.ini'
    } else {
        Join-Path (Split-Path -Parent $EdtPath) '1cedt.ini'
    }

    if (-not (Test-Path -LiteralPath $iniPath -PathType Leaf)) {
        return $null
    }

    [string[]]$lines = @(Get-Content -LiteralPath $iniPath -Encoding UTF8)
    $vmargsIdx = [array]::FindIndex($lines, [Predicate[string]]{ param($l) $l.Trim() -eq '-vmargs' })

    $headLines = if ($vmargsIdx -gt 0) {
        @($lines[0..($vmargsIdx - 1)] | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    } elseif ($vmargsIdx -eq 0) {
        @()
    } else {
        @($lines | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    }

    $vmArgs = if ($vmargsIdx -ge 0 -and $vmargsIdx -lt ($lines.Count - 1)) {
        @($lines[($vmargsIdx + 1)..($lines.Count - 1)] | Where-Object { $_ -and $_.Trim() })
    } else {
        @()
    }

    $headArr = [string[]]@($headLines)
    $vmFlagIdx = ($headArr.Count -gt 0) ? [array]::IndexOf($headArr, '-vm') : -1
    $hasVm = $vmFlagIdx -ge 0
    $vmPath = ($hasVm -and ($vmFlagIdx + 1) -lt $headArr.Count) ? $headArr[$vmFlagIdx + 1] : $null

    return [PSCustomObject]@{
        Path     = $iniPath
        HasVm    = $hasVm
        VmPath   = $vmPath
        HeadArgs = $headArr
        VmArgs   = [string[]]@($vmArgs)
    }
}

function Find-EdtWtCli {
    <#
      Ищет установленные версии 1C:EDT на машине (лениво, без исключений при отсутствии).
      Сканирует стандартные каталоги установки и PATH в поисках 1cedtcli.exe / 1cedtcli.bat.
      Возвращает объекты с версией и путём, новейшая версия первой.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param(
        [string[]]$SearchRoots,
        [switch]$SkipPath
    )

    if (-not $PSBoundParameters.ContainsKey('SearchRoots')) {
        $SearchRoots = @(
            if ($env:ProgramFiles) { Join-Path -Path $env:ProgramFiles -ChildPath '1C' }
            if ($env:LOCALAPPDATA) { Join-Path -Path $env:LOCALAPPDATA -ChildPath 'Programs' -AdditionalChildPath '1C' }
            if (${env:ProgramFiles(x86)}) { Join-Path -Path ${env:ProgramFiles(x86)} -ChildPath '1C' }
        )
    }

    $results = [System.Collections.Generic.List[PSCustomObject]]::new()
    $seenPaths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $add = {
        param([string]$fullPath)
        if (-not $seenPaths.Add($fullPath)) { return }
        $folder = Split-Path -Parent $fullPath
        $leaf = Split-Path -Leaf $folder
        $ver = ($leaf -match '(\d+(\.\d+)+)') ? $Matches[1] : $null
        $sortKey = [version]'0.0'
        if ($ver) { try { $sortKey = [version]$ver } catch { $sortKey = [version]'0.0' } }
        $results.Add([PSCustomObject]@{
                Version = $ver ?? $leaf
                Path    = $fullPath
                Folder  = $folder
                SortKey = $sortKey
            })
    }

    if (-not $SkipPath) {
        foreach ($name in @('1cedtcli.exe', '1cedtcli.bat')) {
            $cmd = Get-Command $name -ErrorAction SilentlyContinue
            if ($cmd -and (Test-Path -LiteralPath $cmd.Source)) { & $add $cmd.Source }
        }
    }

    foreach ($root in $SearchRoots) {
        if (-not $root -or -not (Test-Path -LiteralPath $root)) { continue }
        $cliFiles = Get-ChildItem -LiteralPath $root -Filter '1cedtcli.*' -Recurse -Depth 5 -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -in @('.exe', '.bat') }
        foreach ($file in $cliFiles) { & $add $file.FullName }
    }

    return [PSCustomObject[]]@($results | Sort-Object SortKey -Descending | Select-Object Version, Path, Folder)
}

function Find-EdtWtInstallation {
    <#
      Ленивый поиск установки 1C:EDT: сначала явные пути из [EdtToolConfig],
      затем сканирование через Find-EdtWtCli. Не бросает исключений при отсутствии EDT.
      Возвращает [PSCustomObject]@{ CliPath; GuiPath; IniPath; Source } либо $null.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [EdtToolConfig]$ToolConfig,
        [string[]]$SearchRoots,
        [switch]$SkipPath
    )

    if ($ToolConfig) {
        $cfgCli = $ToolConfig.cli_path ? ($ToolConfig.cli_path -replace '/', '\') : $null
        $cfgGui = $ToolConfig.gui_path ? ($ToolConfig.gui_path -replace '/', '\') : $null

        if ($cfgCli -and (Test-Path -LiteralPath $cfgCli -PathType Leaf)) {
            $folder = Split-Path -Parent $cfgCli
            $gui = ($cfgGui -and (Test-Path -LiteralPath $cfgGui -PathType Leaf)) ? $cfgGui : (Join-Path $folder '1cedt.exe')
            $ini = Join-Path $folder '1cedt.ini'
            return [PSCustomObject]@{
                CliPath = $cfgCli
                GuiPath = (Test-Path -LiteralPath $gui -PathType Leaf) ? $gui : $null
                IniPath = (Test-Path -LiteralPath $ini -PathType Leaf) ? $ini : $null
                Source  = 'config'
            }
        }

        if ($cfgGui -and (Test-Path -LiteralPath $cfgGui -PathType Leaf)) {
            $folder = Split-Path -Parent $cfgGui
            $cliExe = Join-Path $folder '1cedtcli.exe'
            $cliBat = Join-Path $folder '1cedtcli.bat'
            $cli = (Test-Path -LiteralPath $cliExe -PathType Leaf) ? $cliExe : ((Test-Path -LiteralPath $cliBat -PathType Leaf) ? $cliBat : $null)
            $ini = Join-Path $folder '1cedt.ini'
            return [PSCustomObject]@{
                CliPath = $cli
                GuiPath = $cfgGui
                IniPath = (Test-Path -LiteralPath $ini -PathType Leaf) ? $ini : $null
                Source  = 'config'
            }
        }
    }

    $findParams = @{}
    if ($PSBoundParameters.ContainsKey('SearchRoots')) { $findParams['SearchRoots'] = $SearchRoots }
    if ($SkipPath) { $findParams['SkipPath'] = $true }

    $found = @(Find-EdtWtCli @findParams)
    if ($found.Count -eq 0) { return $null }

    $cliPath = $found[0].Path
    $folder = $found[0].Folder
    $guiPath = Join-Path $folder '1cedt.exe'
    $iniPath = Join-Path $folder '1cedt.ini'
    return [PSCustomObject]@{
        CliPath = $cliPath
        GuiPath = (Test-Path -LiteralPath $guiPath -PathType Leaf) ? $guiPath : $null
        IniPath = (Test-Path -LiteralPath $iniPath -PathType Leaf) ? $iniPath : $null
        Source  = 'scan'
    }
}

function Test-EdtWtJdkHasJavaFx {
    <#
      JDK подходит для GUI EDT: версия 17+ (по файлу release) и есть JavaFX.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [Parameter(Mandatory)][string]$JdkHome
    )

    $fx = (Test-Path -LiteralPath (Join-Path -Path $JdkHome -ChildPath 'jmods' -AdditionalChildPath 'javafx.base.jmod')) -or
          (Test-Path -LiteralPath (Join-Path -Path $JdkHome -ChildPath 'lib' -AdditionalChildPath 'javafx-swt.jar'))
    if (-not $fx) { return $false }

    $release = Join-Path $JdkHome 'release'
    if (-not (Test-Path -LiteralPath $release)) { return $false }
    $line = Get-Content -LiteralPath $release -ErrorAction SilentlyContinue | Where-Object { $_ -match '^JAVA_VERSION=' } | Select-Object -First 1
    if ($line -notmatch 'JAVA_VERSION="?(\d+)') { return $false }
    return ([int]$Matches[1] -ge 17)
}

function Resolve-EdtWtGuiJvm {
    <#
      Выбор JVM для GUI (порядок AGENTS.md):
        1) edt.vm_path из конфига;
        2) если в 1cedt.ini рядом с 1cedt.exe уже есть -vm — -vm не передаётся (ini главнее);
        3) JAVA_HOME, только если это JDK 17+ с JavaFX;
        4) JDK с JavaFX в Program Files (Zulu, BellSoft, Axiom, Java);
        5) иначе Path = $null, Reason = 'none'.
      Path — полный путь к bin\server\jvm.dll либо $null.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$EdtGuiPath,
        [string]$VmPath,
        [string[]]$SearchRoots
    )

    $toDll = {
        param([string]$p)
        $norm = $p -replace '/', '\'
        if ($norm -match '\.dll$') { return $norm }
        return (Join-Path -Path $norm -ChildPath 'bin' -AdditionalChildPath 'server', 'jvm.dll')
    }
    $result = { param($path, $reason) [PSCustomObject]@{ Path = $path; Reason = $reason } }

    if ($VmPath) {
        $dll = & $toDll $VmPath
        if (Test-Path -LiteralPath $dll) { return (& $result $dll 'config') }
    }

    $ini = Read-EdtWtIni -EdtPath $EdtGuiPath
    if ($ini -and $ini.HasVm) { return (& $result $null 'ini') }

    if ($env:JAVA_HOME) {
        $javaHome = $env:JAVA_HOME -replace '/', '\'
        $dll = & $toDll $javaHome
        if ((Test-Path -LiteralPath $dll) -and (Test-EdtWtJdkHasJavaFx -JdkHome $javaHome)) {
            return (& $result $dll 'JAVA_HOME')
        }
    }

    if (-not $PSBoundParameters.ContainsKey('SearchRoots')) {
        $SearchRoots = if ($env:ProgramFiles) {
            @(
                (Join-Path -Path $env:ProgramFiles -ChildPath 'Zulu' -AdditionalChildPath '*'),
                (Join-Path -Path $env:ProgramFiles -ChildPath 'BellSoft' -AdditionalChildPath '*'),
                (Join-Path -Path $env:ProgramFiles -ChildPath 'Axiom*' -AdditionalChildPath '*'),
                (Join-Path -Path $env:ProgramFiles -ChildPath 'Java' -AdditionalChildPath '*')
            )
        } else {
            @()
        }
    }
    foreach ($root in $SearchRoots) {
        if (-not $root) { continue }
        $pattern = ($root -match '[\*\?]') ? $root : (Join-Path $root '*')
        # Числа в имени дополняются нулями: zulu17.10 новее zulu17.9.
        $versionKey = { [regex]::Replace($_.Name, '\d+', { param($m) $m.Value.PadLeft(10, '0') }) }
        $dirs = @(Get-ChildItem -Path $pattern -Directory -ErrorAction SilentlyContinue | Sort-Object $versionKey -Descending)
        foreach ($d in $dirs) {
            $dll = & $toDll $d.FullName
            if ((Test-Path -LiteralPath $dll) -and (Test-EdtWtJdkHasJavaFx -JdkHome $d.FullName)) {
                return (& $result $dll 'scan')
            }
        }
    }

    return (& $result $null 'none')
}

function Resolve-EdtWtGuiVmArgs {
    <#
      Читает секцию -vmargs из 1cedt.ini и подменяет только размер кучи (-Xmx),
      поскольку аргументы после -vmargs в командной строке полностью заменяют секцию из ini.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]$Context,
        [string]$MaxHeap
    )

    $guiPath = if ($Context.PSObject.Properties['EdtGuiPath'] -and $Context.EdtGuiPath) {
        [string]$Context.EdtGuiPath
    } elseif ($Context -is [EdtContext] -and $Context.Config) {
        $inst = Find-EdtWtInstallation -ToolConfig $Context.Config.edt
        if ($inst) { $inst.GuiPath } else { $null }
    } else {
        $null
    }
    if (-not $guiPath) { return $null }

    $ini = Read-EdtWtIni -EdtPath $guiPath
    if (-not $ini -or $ini.VmArgs.Count -eq 0) { return $null }

    $xmxArg = $null
    $targetMb = 0
    if ($MaxHeap) {
        $targetMb = ConvertTo-EdtWtHeapMb -Value $MaxHeap
        $xmxArg = ($targetMb % 1024 -eq 0) ? "-Xmx$([int]($targetMb / 1024))g" : "-Xmx${targetMb}m"
        if ($targetMb -lt 4096) {
            Write-Warning "Рекомендуемый минимум кучи для GUI 1C:EDT — 4g; применяется заданное значение $xmxArg."
        }
    } else {
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
        $freeCommitGb = $os ? [math]::Floor($os.FreeVirtualMemory / 1MB) : 0
        # Половина свободного commit-лимита, но не больше 16 ГБ: оставляем место платформе 1С.
        $autoGb = [math]::Min(16, [math]::Floor($freeCommitGb / 2))
        if ($autoGb -lt 4) { return $null }
        $targetMb = [int]($autoGb * 1024)
        $xmxArg = "-Xmx${autoGb}g"
    }

    $vmargs = @($ini.VmArgs | Where-Object { $_ -notmatch '^-Xmx' })
    $vmargs += $xmxArg

    return [PSCustomObject]@{
        Args       = [string[]]$vmargs
        MaxHeapGb  = [int][math]::Floor($targetMb / 1024)
        MaxHeapMb  = $targetMb
        MaxHeapArg = $xmxArg
    }
}

function Resolve-EdtWtJvmArgs {
    <#
      Подгоняет -Xmx/-Xms под фактически доступную память.
      JVM резервирует всю кучу как virtual space при старте, поэтому -Xmx больше
      свободного commit-лимита падает с "insufficient memory ... G1 virtual space".
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][string]$JvmArgs,
        [string]$MaxHeap
    )

    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $freeCommitGb = $os ? [math]::Floor($os.FreeVirtualMemory / 1MB) : 0
    # Оставляем 4 ГБ запаса под саму JVM, EDT и остальную систему.
    $budgetMb = [math]::Max(2048, ($freeCommitGb - 4) * 1024)

    $explicitConfigured = $false
    $targetMb = 0
    if ($MaxHeap) {
        $targetMb = ConvertTo-EdtWtHeapMb -Value $MaxHeap
        $explicitConfigured = $true
    } elseif ($JvmArgs -match '-Xmx(\d+\s*[gGmM])') {
        $configuredMb = ConvertTo-EdtWtHeapMb -Value $Matches[1]
        $targetMb = [math]::Min($configuredMb, $budgetMb)
        $explicitConfigured = $true
    } else {
        $targetMb = $budgetMb
    }

    $xmxArg = ($targetMb % 1024 -eq 0) ? "-Xmx$([int]($targetMb / 1024))g" : "-Xmx${targetMb}m"
    if ($explicitConfigured -and $targetMb -lt 2048) {
        Write-Warning "Рекомендуемый минимум кучи для 1cedtcli — 2g; применяется заданное значение $xmxArg."
    }

    $minMb = [int][math]::Min($targetMb, [math]::Max(128, [math]::Min(2048, [math]::Floor($targetMb / 4))))
    $xmsArg = ($minMb % 1024 -eq 0) ? "-Xms$([int]($minMb / 1024))g" : "-Xms${minMb}m"

    $result = $JvmArgs -replace '-Xmx\d+[gGmM]', $xmxArg
    if ($result -notmatch '-Xmx') { $result = "$result $xmxArg".Trim() }
    $result = $result -replace '-Xms\d+[gGmM]', $xmsArg

    return [PSCustomObject]@{
        Args         = $result
        MaxHeapGb    = [int][math]::Floor($targetMb / 1024)
        MaxHeapMb    = $targetMb
        MaxHeapArg   = $xmxArg
        MinHeapGb    = [int][math]::Floor($minMb / 1024)
        MinHeapMb    = $minMb
        MinHeapArg   = $xmsArg
        FreeCommitGb = $freeCommitGb
    }
}

function Get-EdtWtDataArgument {
    <#
      Значение ключа -data из командной строки процесса: в кавычках или до пробела.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [AllowEmptyString()][AllowNull()][string]$CommandLine
    )

    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return $null }
    $m = [regex]::Match($CommandLine, '(?i)(?:^|\s)-data\s+(?:"([^"]*)"|(\S+))')
    if (-not $m.Success) { return $null }
    return $m.Groups[1].Success ? $m.Groups[1].Value : $m.Groups[2].Value
}

function Test-EdtWtProcessOnWorkspace {
    <#
      Процесс работает на рабочей области: -data равен пути (нормализованное сравнение).
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [AllowEmptyString()][AllowNull()][string]$CommandLine,
        [Parameter(Mandatory)][string]$WorkspaceDir
    )

    $data = Get-EdtWtDataArgument -CommandLine $CommandLine
    if (-not $data) { return $false }
    try { return (Test-EdtWtSamePath $data $WorkspaceDir) } catch { return $false }
}

function Get-EdtWtWorkspaceProcesses {
    <#
      Процессы, занимающие рабочую область: EDT держит .metadata/.lock, поэтому
      headless-импорт при запущенной IDE невозможен. Совпадение - по значению -data
      (равенство нормализованных путей), а не по подстроке.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject[]])]
    param(
        [Parameter(Mandatory)][string]$WorkspaceDir,
        [switch]$IncludeHeadless
    )

    $names = @('1cedt.exe', '1cedtc.exe', 'javaw.exe', 'java.exe')
    if ($IncludeHeadless) { $names += '1cedtcli.exe' }

    $filter = ($names | ForEach-Object { "Name = '$_'" }) -join ' OR '

    return [PSCustomObject[]]@(Get-CimInstance -ClassName Win32_Process -Filter $filter -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and (Test-EdtWtProcessOnWorkspace -CommandLine $_.CommandLine -WorkspaceDir $WorkspaceDir) })
}

function Stop-EdtWtProcesses {
    <#
      Завершает все процессы EDT (включая headless при наличии), занимающие рабочую область.
      Возвращает число завершённых процессов.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [CmdletBinding()]
    [OutputType([int])]
    param(
        [Parameter(Mandatory)][string]$WorkspaceDir
    )

    $procs = @(Get-EdtWtWorkspaceProcesses -WorkspaceDir $WorkspaceDir -IncludeHeadless)

    if ($procs.Count -eq 0) {
        Write-Host '    Активных процессов EDT на этой рабочей области не найдено.' -ForegroundColor Gray
        return 0
    }

    foreach ($p in $procs) {
        Write-Host "    Завершение процесса $($p.Name) (PID $($p.ProcessId))..." -ForegroundColor Yellow
        Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Seconds 1
    return $procs.Count
}

function Start-EdtWtGui {
    <#
      Единая точка запуска IDE 1C:EDT на рабочей области.
      Куча - edt.gui_max_heap либо авто; JVM - Resolve-EdtWtGuiJvm.
      Пути с пробелами экранируются кавычками, -vm передаётся перед -data.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]$Context
    )

    $toolCfg = ($Context -is [EdtContext] -and $Context.Config) ? $Context.Config.edt : $null
    $guiPath = if ($Context.PSObject.Properties['EdtGuiPath'] -and $Context.EdtGuiPath) {
        [string]$Context.EdtGuiPath
    } else {
        (Find-EdtWtInstallation -ToolConfig $toolCfg)?.GuiPath
    }

    if (-not $guiPath -or -not (Test-Path -LiteralPath $guiPath)) {
        throw [EdtProcessException]::new("Не найден GUI 1C:EDT: $guiPath", '1cedt.exe', -1)
    }

    $vmPath = if ($Context.PSObject.Properties['VmPath'] -and $Context.VmPath) {
        [string]$Context.VmPath
    } else {
        ${toolCfg}?.vm_path
    }
    $guiMaxHeap = if ($Context.PSObject.Properties['GuiMaxHeap'] -and $Context.GuiMaxHeap) {
        [string]$Context.GuiMaxHeap
    } else {
        ${toolCfg}?.gui_max_heap
    }
    $workspaceDir = [string]$Context.WorkspaceDir

    $guiArgs = @()
    $jvm = Resolve-EdtWtGuiJvm -EdtGuiPath $guiPath -VmPath $vmPath
    if ($jvm.Path) {
        $guiArgs += @('-vm', "`"$($jvm.Path)`"")
    } elseif ($jvm.Reason -eq 'none') {
        Write-Warning 'JDK 17 с JavaFX не найдена, см. edt doctor. EDT запускается без -vm.'
    }
    $guiArgs += @('-data', "`"$workspaceDir`"")
    $guiVm = Resolve-EdtWtGuiVmArgs -Context $Context -MaxHeap $guiMaxHeap
    if ($guiVm) {
        Write-Host "    JVM GUI: $($guiVm.MaxHeapArg) (в 1cedt.ini задано 4g)" -ForegroundColor Gray
        $guiArgs += '-vmargs'
        # Start-Process не берёт элементы в кавычки: строка ini с пробелом
        # (-XX:CompileCommand=exclude <метод>) рвётся надвое и ломает запуск JVM.
        $guiArgs += @($guiVm.Args | ForEach-Object { ($_ -match '\s' -and $_ -notmatch '^".*"$') ? "`"$_`"" : $_ })
    }

    if (-not $PSCmdlet.ShouldProcess($workspaceDir, 'Запустить 1C:EDT')) {
        return
    }

    Write-Host '==> Запуск 1C:EDT...' -ForegroundColor Cyan
    Start-Process -FilePath $guiPath -ArgumentList $guiArgs
    Write-Host "✓ 1C:EDT запущен на рабочей области $workspaceDir" -ForegroundColor Green
}

function Invoke-EdtWtCli {
    <#
      Запускает пакетную обработку 1cedtcli на рабочей области.
      -vm НИКОГДА не передаётся в 1cedtcli; каталог bin выбранной JDK ставится
      первым в PATH и задаётся JAVA_HOME дочернего процесса.
    #>
    [CmdletBinding()]
    [OutputType([void])]
    param(
        [Parameter(Mandatory)]$Context,
        [Parameter(Mandatory)][string]$WorkspaceDir,
        [Parameter(Mandatory)][string[]]$Commands,
        [string]$BatchName = 'edt_wt_batch.txt',
        [string]$MaxHeap
    )

    $toolCfg = ($Context -is [EdtContext] -and $Context.Config) ? $Context.Config.edt : $null
    $cliPath = if ($Context.PSObject.Properties['EdtCliPath'] -and $Context.EdtCliPath) {
        [string]$Context.EdtCliPath
    } else {
        (Find-EdtWtInstallation -ToolConfig $toolCfg)?.CliPath
    }
    if (-not $cliPath) {
        throw [EdtProcessException]::new('Путь к 1cedtcli не настроен. Установите 1C:EDT или укажите edt.cli_path в конфигурации (edt config set edt.cli_path <путь>).', '1cedtcli', -1)
    }

    $vmPath = if ($Context.PSObject.Properties['VmPath'] -and $Context.VmPath) {
        [string]$Context.VmPath
    } else {
        ${toolCfg}?.vm_path
    }
    $timeoutSec = if ($Context.PSObject.Properties['TimeoutSec'] -and $Context.TimeoutSec) {
        [int]$Context.TimeoutSec
    } else {
        ${toolCfg}?.timeout_sec ?? 7200
    }
    $baseJvmArgs = if ($Context.PSObject.Properties['JvmArgs'] -and $null -ne $Context.JvmArgs) {
        [string]$Context.JvmArgs
    } else {
        $xmx = ${toolCfg}?.max_heap ? "-Xmx$($toolCfg.max_heap) " : ''
        "$xmx-Xms2g $(${toolCfg}?.extra_vmargs)".Trim()
    }

    if (-not (Test-Path -LiteralPath $WorkspaceDir)) {
        New-Item -ItemType Directory -Force -Path $WorkspaceDir | Out-Null
    }

    $batchFile = Join-Path $WorkspaceDir $BatchName
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($batchFile, ($Commands -join "`n"), $utf8NoBom)

    Write-Host '    -> 1cedtcli batch:' -ForegroundColor Gray
    $Commands | ForEach-Object { Write-Host "       $_" -ForegroundColor DarkGray }

    $jvm = Resolve-EdtWtJvmArgs -JvmArgs $baseJvmArgs -MaxHeap $MaxHeap
    Write-Host "    -> JVM: $($jvm.MaxHeapArg) $($jvm.MinHeapArg) (свободный commit: $($jvm.FreeCommitGb) ГБ)" -ForegroundColor Gray

    $edtArgs = "-data `"$WorkspaceDir`" -timeout $timeoutSec -file `"$batchFile`" -vmargs $($jvm.Args) -Dorg.eclipse.core.resources.refresh=true"

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $cliPath
    $psi.Arguments = $edtArgs
    $psi.WorkingDirectory = $WorkspaceDir
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    # 1cedtcli пишет в кодировке консоли (cp866 по умолчанию), а не в UTF-8.
    $psi.StandardOutputEncoding = [Console]::OutputEncoding
    $psi.StandardErrorEncoding = [Console]::OutputEncoding

    # 1cedtcli не принимает -vm (передаёт его в java), поэтому выбранная JDK
    # кладётся первой в PATH и в JAVA_HOME дочернего процесса.
    $cliJvm = Resolve-EdtWtGuiJvm -EdtGuiPath (Join-Path (Split-Path -Parent $cliPath) '1cedt.exe') -VmPath $vmPath
    if ($cliJvm.Path) {
        $jdkBin = Split-Path -Parent (Split-Path -Parent $cliJvm.Path)
        $psi.Environment['PATH'] = "$jdkBin;$($psi.Environment['PATH'])"
        $psi.Environment['JAVA_HOME'] = Split-Path -Parent $jdkBin
    } elseif ($cliJvm.Reason -eq 'none') {
        Write-Warning 'JDK 17 с JavaFX не найдена, см. edt doctor. 1cedtcli возьмёт JVM из PATH или реестра.'
    }

    $started = [Diagnostics.Stopwatch]::StartNew()
    $proc = [System.Diagnostics.Process]::Start($psi)
    # stderr читается асинхронно ДО синхронного чтения stdout, иначе переполнение буфера вешает процесс.
    $stderrTask = $proc.StandardError.ReadToEndAsync()
    $stdout = $proc.StandardOutput.ReadToEnd()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    $proc.WaitForExit()

    if ($proc.ExitCode -ne 0) {
        if ([string]::IsNullOrWhiteSpace($stdout) -and [string]::IsNullOrWhiteSpace($stderr)) {
            Write-Host '    (вывод пуст: причина - в журналах рабочей области .metadata\.log и 1cedtcli.log)' -ForegroundColor Yellow
        } else {
            Write-Host $stdout
            Write-Host $stderr -ForegroundColor Red
        }
        throw [EdtProcessException]::new("1cedtcli завершился с ошибкой (ExitCode $($proc.ExitCode)) через $([int]$started.Elapsed.TotalSeconds) с", '1cedtcli', $proc.ExitCode)
    }

    # import печатает эту строку XML-парсера на каждый .settings\*.prefs проекта
    # (EDT 2025.2 и 2026.2), на результат она не влияет. При сбое вывод не фильтруется.
    $prefsNoise = '[Fatal Error] :1:1: Premature end of file.'
    $lines = @($stdout -split '\r?\n')
    $noise = @($lines | Where-Object { $_.Trim() -eq $prefsNoise }).Count
    Write-Host (($lines | Where-Object { $_.Trim() -ne $prefsNoise }) -join [Environment]::NewLine)
    if ($noise -gt 0) {
        Write-Host "    (EDT: строк парсера при чтении .prefs проектов скрыто: $noise, безвредно)" -ForegroundColor DarkGray
    }
}
