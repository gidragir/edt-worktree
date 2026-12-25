# ==============================================================================
# Сервис конфигурации v3 (EdtWorktree v5.0)
# Зависимости слоя: Common, Interaction, Git.
# Миграция с v2.x полностью удалена: поддерживается только схема version: 3.
# ==============================================================================

function Get-EdtWtUserConfigPath {
    <#
      Путь к config.json: EDT_CONFIG_PATH, иначе %APPDATA%\EdtWorktree\config.json.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param()

    if ($env:EDT_CONFIG_PATH) { return $env:EDT_CONFIG_PATH }
    return (Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'EdtWorktree' 'config.json')
}

function New-EdtWtDefaultConfig {
    <#
      Типизированный конфиг v3 ([EdtConfig]) со значениями по умолчанию.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [CmdletBinding()]
    [OutputType([EdtConfig])]
    param()

    $profileDir = $env:USERPROFILE ? $env:USERPROFILE : $HOME
    $pick = {
        param([string]$Preferred, [string]$Fallback)
        (Test-Path -LiteralPath $Preferred) ? $Preferred : $Fallback
    }

    $cfg = [EdtConfig]::new()
    $cfg.version = 3

    $cfg.paths = [EdtPathsConfig]::new()
    $cfg.paths.repos_root = & $pick 'D:\projects\default' (Join-Path $profileDir 'projects')
    $cfg.paths.worktrees_root = & $pick 'D:\projects\worktree' (Join-Path $profileDir 'projects' 'worktree')
    $cfg.paths.workspaces_root = & $pick 'D:\workspaces\worktree' (Join-Path $profileDir 'edt-workspaces')

    $cfg.edt = [EdtToolConfig]::new()
    $cfg.edt.timeout_sec = 7200
    $cfg.edt.extra_vmargs = ''

    $cfg.git = [EdtGitConfig]::new()
    $cfg.git.remote = 'origin'
    $cfg.git.branch_prefix = 'feature/'

    $cfg.mcp = [EdtMcpConfig]::new()
    $cfg.mcp.port_range = '32911-32999'

    $cfg.projects = @{}
    $cfg.extra = @{}

    return $cfg
}

function ConvertTo-EdtWtProjectDef {
    <#
      Гидратирует запись проекта (hashtable / PSCustomObject / EdtProjectDef)
      в [EdtProjectDef] с применением дефолтов и сохранением неизвестных ключей в .extra.
    #>
    [CmdletBinding()]
    [OutputType([EdtProjectDef])]
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][object]$Data
    )

    $def = [EdtProjectDef]::new()
    $def.name = $Name
    $def.ref_branch = 'pre-prod'
    $def.cf_project = 'src/cf'
    $def.extensions = @()
    $def.extra = @{}

    if ($Data -is [EdtProjectDef]) {
        $def.name = [string]::IsNullOrWhiteSpace($Data.name) ? $Name : $Data.name
        if ($Data.repo) { $def.repo = $Data.repo }
        if (-not [string]::IsNullOrWhiteSpace($Data.ref_branch)) { $def.ref_branch = $Data.ref_branch }
        if (-not [string]::IsNullOrWhiteSpace($Data.cf_project)) { $def.cf_project = $Data.cf_project }
        $def.extensions = [string[]]@($Data.extensions ?? @())
        if ($null -ne $Data.extra) {
            foreach ($k in $Data.extra.Keys) { $def.extra[$k] = $Data.extra[$k] }
        }
        return $def
    }

    $ht = @{}
    if ($Data -is [System.Collections.IDictionary]) {
        foreach ($k in $Data.Keys) { $ht[$k] = $Data[$k] }
    } elseif ($Data -is [PSCustomObject]) {
        foreach ($prop in $Data.PSObject.Properties) { $ht[$prop.Name] = $prop.Value }
    } else {
        throw "Описание проекта '$Name' должно быть JSON-объектом."
    }

    foreach ($k in $ht.Keys) {
        $v = $ht[$k]
        switch ($k) {
            'name'       { if ($null -ne $v -and -not [string]::IsNullOrWhiteSpace([string]$v)) { $def.name = [string]$v } }
            'repo'       { if ($null -ne $v) { $def.repo = [string]$v } }
            'ref_branch' { if ($null -ne $v -and -not [string]::IsNullOrWhiteSpace([string]$v)) { $def.ref_branch = [string]$v } }
            'cf_project' { if ($null -ne $v -and -not [string]::IsNullOrWhiteSpace([string]$v)) { $def.cf_project = [string]$v } }
            'extensions' { if ($null -ne $v) { $def.extensions = [string[]]@($v | Where-Object { $null -ne $_ }) } }
            default      { $def.extra[$k] = $v }
        }
    }

    return $def
}

function ConvertTo-EdtWtConfig {
    <#
      Гидратирует хештаблицу v3 в типизированный [EdtConfig] поверх значений по умолчанию.
      Неизвестные ключи сохраняются в .extra на всех уровнях (корень, секции, проекты).
    #>
    [CmdletBinding()]
    [OutputType([EdtConfig])]
    param(
        [Parameter(Mandatory)][hashtable]$Data,
        [string]$SourcePath = ''
    )

    $cfg = New-EdtWtDefaultConfig
    $loc = $SourcePath ? "${SourcePath}: " : ''

    foreach ($topKey in $Data.Keys) {
        $section = $Data[$topKey]
        switch ($topKey) {
            'version' {
                $cfg.version = 3
            }
            'paths' {
                if ($null -eq $section) { continue }
                if ($section -isnot [System.Collections.IDictionary]) {
                    throw "Конфиг повреждён: ${loc}секция 'paths' должна быть JSON-объектом."
                }
                foreach ($k in $section.Keys) {
                    $v = $section[$k]
                    switch ($k) {
                        'repos_root'      { if ($null -ne $v) { $cfg.paths.repos_root = [string]$v } }
                        'worktrees_root'  { if ($null -ne $v) { $cfg.paths.worktrees_root = [string]$v } }
                        'workspaces_root' { if ($null -ne $v) { $cfg.paths.workspaces_root = [string]$v } }
                        default           { $cfg.paths.extra[$k] = $v }
                    }
                }
            }
            'edt' {
                if ($null -eq $section) { continue }
                if ($section -isnot [System.Collections.IDictionary]) {
                    throw "Конфиг повреждён: ${loc}секция 'edt' должна быть JSON-объектом."
                }
                foreach ($k in $section.Keys) {
                    $v = $section[$k]
                    switch ($k) {
                        'cli_path'     { if ($null -ne $v) { $cfg.edt.cli_path = [string]$v } }
                        'gui_path'     { if ($null -ne $v) { $cfg.edt.gui_path = [string]$v } }
                        'vm_path'      { if ($null -ne $v) { $cfg.edt.vm_path = [string]$v } }
                        'max_heap'     { if ($null -ne $v) { $cfg.edt.max_heap = [string]$v } }
                        'gui_max_heap' { if ($null -ne $v) { $cfg.edt.gui_max_heap = [string]$v } }
                        'timeout_sec'  { if ($null -ne $v) { $cfg.edt.timeout_sec = [int]$v } }
                        'extra_vmargs' { if ($null -ne $v) { $cfg.edt.extra_vmargs = [string]$v } }
                        'vrunner_path' { if ($null -ne $v) { $cfg.edt.vrunner_path = [string]$v } }
                        default        { $cfg.edt.extra[$k] = $v }
                    }
                }
            }
            'git' {
                if ($null -eq $section) { continue }
                if ($section -isnot [System.Collections.IDictionary]) {
                    throw "Конфиг повреждён: ${loc}секция 'git' должна быть JSON-объектом."
                }
                foreach ($k in $section.Keys) {
                    $v = $section[$k]
                    switch ($k) {
                        'remote'        { if ($null -ne $v) { $cfg.git.remote = [string]$v } }
                        'branch_prefix' { if ($null -ne $v) { $cfg.git.branch_prefix = [string]$v } }
                        default         { $cfg.git.extra[$k] = $v }
                    }
                }
            }
            'mcp' {
                if ($null -eq $section) { continue }
                if ($section -isnot [System.Collections.IDictionary]) {
                    throw "Конфиг повреждён: ${loc}секция 'mcp' должна быть JSON-объектом."
                }
                foreach ($k in $section.Keys) {
                    $v = $section[$k]
                    switch ($k) {
                        'port_range' { if ($null -ne $v) { $cfg.mcp.port_range = [string]$v } }
                        default      { $cfg.mcp.extra[$k] = $v }
                    }
                }
            }
            'projects' {
                if ($null -eq $section) { continue }
                if ($section -isnot [System.Collections.IDictionary]) {
                    throw "Конфиг повреждён: ${loc}секция 'projects' должна быть JSON-объектом."
                }
                foreach ($projName in $section.Keys) {
                    $projVal = $section[$projName]
                    if ($null -eq $projVal -or $projVal -isnot [System.Collections.IDictionary]) {
                        throw "Конфиг повреждён: ${loc}проект '$projName' должен быть JSON-объектом."
                    }
                    $cfg.projects[$projName] = ConvertTo-EdtWtProjectDef -Name $projName -Data $projVal
                }
            }
            default {
                $cfg.extra[$topKey] = $section
            }
        }
    }

    return $cfg
}

function ConvertTo-EdtWtConfigHashtable {
    <#
      Преобразует [EdtConfig] (или совместимый объект) в упорядоченную хештаблицу
      схемы v3 для сериализации в JSON с сохранением всех ключей из .extra.
    #>
    [CmdletBinding()]
    [OutputType([System.Collections.Specialized.OrderedDictionary])]
    param(
        [Parameter(Mandatory)][EdtConfig]$Config
    )

    $defaults = New-EdtWtDefaultConfig
    $paths = $Config.paths ?? $defaults.paths
    $edt = $Config.edt ?? $defaults.edt
    $git = $Config.git ?? $defaults.git
    $mcp = $Config.mcp ?? $defaults.mcp

    $nullIfEmpty = {
        param([string]$Value)
        [string]::IsNullOrEmpty($Value) ? $null : $Value
    }

    $pathsOut = [ordered]@{
        repos_root      = [string]::IsNullOrEmpty($paths.repos_root) ? $defaults.paths.repos_root : $paths.repos_root
        worktrees_root  = [string]::IsNullOrEmpty($paths.worktrees_root) ? $defaults.paths.worktrees_root : $paths.worktrees_root
        workspaces_root = [string]::IsNullOrEmpty($paths.workspaces_root) ? $defaults.paths.workspaces_root : $paths.workspaces_root
    }
    if ($null -ne $paths.extra) {
        foreach ($k in $paths.extra.Keys) {
            if (-not $pathsOut.Contains($k)) { $pathsOut[$k] = $paths.extra[$k] }
        }
    }

    $edtOut = [ordered]@{
        cli_path     = & $nullIfEmpty $edt.cli_path
        gui_path     = & $nullIfEmpty $edt.gui_path
        vm_path      = & $nullIfEmpty $edt.vm_path
        max_heap     = & $nullIfEmpty $edt.max_heap
        gui_max_heap = & $nullIfEmpty $edt.gui_max_heap
        extra_vmargs = $edt.extra_vmargs ?? ''
        timeout_sec  = $edt.timeout_sec ?? $defaults.edt.timeout_sec
        vrunner_path = & $nullIfEmpty $edt.vrunner_path
    }
    if ($null -ne $edt.extra) {
        foreach ($k in $edt.extra.Keys) {
            if (-not $edtOut.Contains($k)) { $edtOut[$k] = $edt.extra[$k] }
        }
    }

    $gitOut = [ordered]@{
        remote        = [string]::IsNullOrEmpty($git.remote) ? $defaults.git.remote : $git.remote
        branch_prefix = [string]::IsNullOrEmpty($git.branch_prefix) ? $defaults.git.branch_prefix : $git.branch_prefix
    }
    if ($null -ne $git.extra) {
        foreach ($k in $git.extra.Keys) {
            if (-not $gitOut.Contains($k)) { $gitOut[$k] = $git.extra[$k] }
        }
    }

    $mcpOut = [ordered]@{
        port_range = [string]::IsNullOrEmpty($mcp.port_range) ? $defaults.mcp.port_range : $mcp.port_range
    }
    if ($null -ne $mcp.extra) {
        foreach ($k in $mcp.extra.Keys) {
            if (-not $mcpOut.Contains($k)) { $mcpOut[$k] = $mcp.extra[$k] }
        }
    }

    $projectsOut = [ordered]@{}
    if ($null -ne $Config.projects) {
        foreach ($projName in $Config.projects.Keys) {
            $def = ConvertTo-EdtWtProjectDef -Name $projName -Data $Config.projects[$projName]
            $projOut = [ordered]@{}
            if (-not [string]::IsNullOrEmpty($def.repo)) {
                $projOut['repo'] = $def.repo
            }
            $projOut['ref_branch'] = $def.ref_branch
            $projOut['cf_project'] = $def.cf_project
            $projOut['extensions'] = [string[]]@($def.extensions ?? @())
            if ($null -ne $def.extra) {
                foreach ($k in $def.extra.Keys) {
                    if (-not $projOut.Contains($k)) { $projOut[$k] = $def.extra[$k] }
                }
            }
            $projectsOut[$projName] = $projOut
        }
    }

    $root = [ordered]@{
        version  = 3
        paths    = $pathsOut
        edt      = $edtOut
        git      = $gitOut
        mcp      = $mcpOut
        projects = $projectsOut
    }
    if ($null -ne $Config.extra) {
        foreach ($k in $Config.extra.Keys) {
            if (-not $root.Contains($k)) { $root[$k] = $Config.extra[$k] }
        }
    }

    return $root
}

function Get-EdtWtConfig {
    <#
      Читает config.json v3 и возвращает типизированный [EdtConfig].
      Отсутствующий или пустой файл -> значения по умолчанию без записи на диск.
      Неподдерживаемая версия (!= 3) или битый JSON -> ошибка без перезаписи файла.
    #>
    [CmdletBinding()]
    [OutputType([EdtConfig])]
    param()

    $path = Get-EdtWtUserConfigPath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return (New-EdtWtDefaultConfig)
    }

    $data = $null
    $problem = $null
    try {
        $raw = Get-Content -Raw -LiteralPath $path -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) {
            return (New-EdtWtDefaultConfig)
        }
        $data = $raw | ConvertFrom-Json -AsHashtable -ErrorAction Stop
        if ($null -eq $data -or $data -isnot [hashtable]) {
            $problem = 'корнем конфига должен быть JSON-объект'
        }
    } catch {
        $problem = $_.Exception.Message
    }
    if ($problem) {
        throw "Конфиг повреждён: ${path}: $problem. Исправьте файл или удалите его и выполните edt setup."
    }

    $hasVersion = $data.ContainsKey('version')
    $version = $hasVersion ? $data['version'] : $null
    $isV3 = $hasVersion -and ($version -is [int] -or $version -is [long]) -and $version -eq 3
    if (-not $isV3) {
        $verText = $hasVersion ? [string]$version : 'отсутствует'
        throw "Неподдерживаемая версия конфига ($verText) в ${path}: требуется version: 3. Миграция с 2.x больше не поддерживается — обновите файл или выполните edt setup."
    }

    return (ConvertTo-EdtWtConfig -Data $data -SourcePath $path)
}

function Get-EdtWtConfigForCompletion {
    <#
      Конфиг для автодополнения: только чтение, без исключений и записи на диск.
      Файла нет, он повреждён или version != 3 -> $null.
    #>
    [CmdletBinding()]
    [OutputType([EdtConfig])]
    param()

    try {
        $path = Get-EdtWtUserConfigPath
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
        $raw = Get-Content -Raw -LiteralPath $path -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
        $data = $raw | ConvertFrom-Json -AsHashtable -ErrorAction Stop
        if ($null -eq $data -or $data -isnot [hashtable]) { return $null }
        if (-not $data.ContainsKey('version')) { return $null }
        $version = $data['version']
        if (-not (($version -is [int] -or $version -is [long]) -and $version -eq 3)) { return $null }
        return (ConvertTo-EdtWtConfig -Data $data -SourcePath $path)
    } catch {
        return $null
    }
}

function Save-EdtWtConfig {
    <#
      Пишет схему v3 целиком в UTF-8 без BOM (включая все ключи из .extra):
      сначала во временный файл, затем атомарная подмена через Move-Item.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][object]$Config
    )

    $typed = $null
    if ($Config -is [EdtConfig]) {
        $typed = $Config
    } elseif ($Config -is [hashtable]) {
        $typed = ConvertTo-EdtWtConfig -Data $Config
    } elseif ($Config -is [PSCustomObject]) {
        $ht = $Config | ConvertTo-Json -Depth 10 | ConvertFrom-Json -AsHashtable
        $typed = ConvertTo-EdtWtConfig -Data $ht
    } else {
        throw "Save-EdtWtConfig: ожидается [EdtConfig], [hashtable] или [PSCustomObject]."
    }

    $path = Get-EdtWtUserConfigPath
    $dir = Split-Path -Parent $path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    $payload = ConvertTo-EdtWtConfigHashtable -Config $typed
    $json = ConvertTo-Json -InputObject $payload -Depth 10

    $tmp = "$path.tmp"
    [System.IO.File]::WriteAllText($tmp, $json, [System.Text.UTF8Encoding]::new($false))
    Move-Item -LiteralPath $tmp -Destination $path -Force
    return $path
}

function Get-EdtWtProjectDef {
    <#
      Описание зарегистрированного проекта из конфига в виде [EdtProjectDef]
      с применёнными значениями по умолчанию (ref_branch='pre-prod', cf_project='src/cf').
    #>
    [CmdletBinding()]
    [OutputType([EdtProjectDef])]
    param(
        [Parameter(Mandatory)][EdtConfig]$Config,
        [Parameter(Mandatory)][string]$Name
    )

    if ($null -eq $Config.projects -or -not $Config.projects.ContainsKey($Name)) {
        throw "Проект '$Name' не зарегистрирован. Зарегистрируйте: edt project add $Name"
    }
    return (ConvertTo-EdtWtProjectDef -Name $Name -Data $Config.projects[$Name])
}

function Assert-EdtWtProjectName {
    <#
      Имя проекта — имя папки клона в repos_root, а не путь.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Name
    )

    if ($Name -match '[\\/:]' -or $Name -in @('.', '..')) {
        throw "Недопустимое имя проекта '$Name': это имя папки клона в repos_root, а не путь."
    }
}

function Get-EdtWtCloneBranch {
    <#
      Текущая ветка клона; $null, если клона нет или HEAD отсоединён.
    #>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)][string]$RepoPath
    )

    if (-not (Test-Path -LiteralPath (Join-Path $RepoPath '.git'))) { return $null }
    $branch = Invoke-EdtWtGit -C $RepoPath branch --show-current 2>$null
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace("$branch")) { return $null }
    return "$branch".Trim()
}

function Set-EdtWtProjectProperty {
    <#
      Записывает свойство в [EdtProjectDef]. Известные поля пишутся напрямую,
      прочие (например, mcp_name) — в .extra.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][EdtProjectDef]$Def,
        [Parameter(Mandatory)][string]$Name,
        [AllowNull()]$Value
    )

    switch ($Name) {
        'name'       { $Def.name = [string]$Value }
        'repo'       { $Def.repo = [string]$Value }
        'ref_branch' { $Def.ref_branch = [string]$Value }
        'cf_project' { $Def.cf_project = [string]$Value }
        'extensions' { $Def.extensions = [string[]]@($Value | Where-Object { $null -ne $_ }) }
        default {
            $Def.extra ??= @{}
            $Def.extra[$Name] = $Value
        }
    }
}
