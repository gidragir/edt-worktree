# Общие помощники тестов. Подключаются точечно: . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
# Тесты не должны трогать реальный конфиг пользователя: любой тест, загружающий
# модуль, вызывает Use-EdtWtTestConfig с временным каталогом.

function Get-EdtWtTestRepoRoot {
    <# Корень репозитория (родитель каталога Tests). #>
    [OutputType([string])]
    param()

    return (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
}

function Get-EdtWtTestModulePath {
    <# Манифест тестируемого модуля: $env:EDT_TEST_MODULE, иначе src\EdtWorktree\EdtWorktree.psd1. #>
    [OutputType([string])]
    param()

    if ($env:EDT_TEST_MODULE) { return $env:EDT_TEST_MODULE }
    return Join-Path (Get-EdtWtTestRepoRoot) 'src\EdtWorktree\EdtWorktree.psd1'
}

function Get-EdtWtTestModuleRoot {
    <# Каталог тестируемого модуля (там лежат bin\ и манифест). #>
    [OutputType([string])]
    param()

    return Split-Path -Parent (Get-EdtWtTestModulePath)
}
function New-EdtWtTestRoot {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [OutputType([string])]
    param()

    $root = Join-Path ([System.IO.Path]::GetTempPath()) ('edtwt_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $root -Force | Out-Null
    return $root
}

function Use-EdtWtTestConfig {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [OutputType([string])]
    param([Parameter(Mandatory)][string]$Root)

    $path = Join-Path $Root 'config.json'
    $env:EDT_CONFIG_PATH = $path
    # Старый конфиг (Task 2) тоже уводим во временный каталог.
    $env:EDT_LEGACY_CONFIG_PATH = Join-Path $Root 'legacy-projects.json'
    return $path
}

function Enter-EdtWtTestConfig {
    <# Создаёт временный корень, уводит в него конфиг; возвращает состояние для Exit-EdtWtTestConfig. #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [OutputType([PSCustomObject])]
    param()

    $state = [PSCustomObject]@{
        Root       = New-EdtWtTestRoot
        Path       = $null
        PrevConfig = $env:EDT_CONFIG_PATH
        PrevLegacy = $env:EDT_LEGACY_CONFIG_PATH
        PrevShim   = $env:EDT_SHIM_DIR
        PrevScope  = $env:EDT_PATH_SCOPE
        PrevPath   = $env:Path
    }
    $state.Path = Use-EdtWtTestConfig -Root $state.Root
    # Setup ставит shim: он не должен попасть в реальный LOCALAPPDATA и PATH пользователя.
    $env:EDT_SHIM_DIR = Join-Path $state.Root 'shim-bin'
    $env:EDT_PATH_SCOPE = 'Process'
    return $state
}

function Exit-EdtWtTestConfig {
    <# Восстанавливает прежние EDT_CONFIG_PATH / EDT_LEGACY_CONFIG_PATH и удаляет временный корень. #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    param([Parameter(Mandatory)][PSCustomObject]$State)

    $env:EDT_CONFIG_PATH = $State.PrevConfig
    $env:EDT_LEGACY_CONFIG_PATH = $State.PrevLegacy
    $env:EDT_SHIM_DIR = $State.PrevShim
    $env:EDT_PATH_SCOPE = $State.PrevScope
    $env:Path = $State.PrevPath
    if (Test-Path -LiteralPath $State.Root) {
        Remove-Item -LiteralPath $State.Root -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Import-EdtWtTestModule {
    <# Импортирует тестируемый модуль, только если он ещё не загружен из того же каталога. #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [OutputType([System.Management.Automation.PSModuleInfo])]
    param([switch]$PassThru)

    $target = [System.IO.Path]::GetFullPath((Get-EdtWtTestModulePath))
    $targetBase = [System.IO.Path]::GetFullPath((Split-Path -Parent $target))
    $loaded = @(Get-Module -Name EdtWorktree -ErrorAction SilentlyContinue)
    if ($loaded.Count -eq 1 -and ([System.IO.Path]::GetFullPath($loaded[0].ModuleBase) -ieq $targetBase)) {
        if ($PassThru) { return $loaded[0] }
        return
    }
    $mod = Import-Module $target -Force -DisableNameChecking -PassThru
    if ($PassThru) { return $mod }
}

function Copy-EdtWtTestRepo {
    <# Копирует шаблонный git-репозиторий (и bare-remote при наличии) с сохранением дат файлов и обновляет origin URL без вызова git. #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][pscustomobject]$Template,
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Name
    )

    $copyTree = {
        param([string]$Source, [string]$Destination)
        [void][System.IO.Directory]::CreateDirectory($Destination)
        $srcLen = $Source.TrimEnd('\', '/').Length
        foreach ($dir in [System.IO.Directory]::EnumerateDirectories($Source, '*', [System.IO.SearchOption]::AllDirectories)) {
            [void][System.IO.Directory]::CreateDirectory($Destination + $dir.Substring($srcLen))
        }
        foreach ($file in [System.IO.Directory]::EnumerateFiles($Source, '*', [System.IO.SearchOption]::AllDirectories)) {
            $dstFile = $Destination + $file.Substring($srcLen)
            [System.IO.File]::Copy($file, $dstFile, $true)
            [System.IO.File]::SetLastWriteTimeUtc($dstFile, [System.IO.File]::GetLastWriteTimeUtc($file))
        }
    }

    $repo = Join-Path $Root $Name
    & $copyTree $Template.RepoPath $repo
    $remote = $null
    if ($Template.RemotePath -and (Test-Path -LiteralPath $Template.RemotePath)) {
        $remote = Join-Path $Root "$Name.git"
        & $copyTree $Template.RemotePath $remote
        $cfgPath = Join-Path $repo '.git\config'
        if (Test-Path -LiteralPath $cfgPath) {
            $utf8 = [System.Text.UTF8Encoding]::new($false)
            $cfg = [System.IO.File]::ReadAllText($cfgPath, $utf8)
            $newUrl = $remote -replace '\\', '/'
            $cfg = [regex]::Replace($cfg, '(?ms)(\[remote\s+"origin"\][^\[]*?^\s*url\s*=\s*)([^\r\n]+)', {
                param($m)
                $m.Groups[1].Value + $newUrl
            })
            [System.IO.File]::WriteAllText($cfgPath, $cfg, $utf8)
        }
    }
    return [pscustomobject]@{ RepoPath = $repo; RemotePath = $remote }
}

function New-EdtWtTestRepo {
    <# Тестовый git-репозиторий с EDT-проектами во временном корне (git вызывается напрямую - только тестовый помощник). #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Name,
        [string]$Branch = 'main',
        [hashtable]$Projects = @{},
        [switch]$WithRemote
    )

    $natures = @{
        Configuration = 'com._1c.g5.v8.dt.core.V8ConfigurationNature'
        Extension     = 'com._1c.g5.v8.dt.core.V8ExtensionNature'
    }
    $repo = Join-Path $Root $Name
    New-Item -ItemType Directory -Path $repo -Force | Out-Null
    # Подписи и хуки пользователя не должны влиять на фикстуру; ошибка git - ошибка теста.
    $noHooks = Join-Path $Root '.no-hooks'
    $git = {
        $out = & git -c user.name=test -c user.email=test@example.com -c core.autocrlf=false -c commit.gpgsign=false -c "core.hooksPath=$noHooks" -C $repo @args 2>&1
        if ($LASTEXITCODE -ne 0) { throw "git $args завершился с кодом ${LASTEXITCODE}: $out" }
    }

    & $git init -q -b $Branch
    foreach ($rel in $Projects.Keys) {
        $dir = Join-Path $repo $rel
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $projName = Split-Path $rel -Leaf
        $xml = "<?xml version=`"1.0`" encoding=`"UTF-8`"?>`n<projectDescription>`n`t<name>$projName</name>`n`t<natures>`n`t`t<nature>$($natures[$Projects[$rel]])</nature>`n`t</natures>`n</projectDescription>`n"
        [System.IO.File]::WriteAllText((Join-Path $dir '.project'), $xml, [System.Text.UTF8Encoding]::new($false))
    }
    [System.IO.File]::WriteAllText((Join-Path $repo 'README.md'), "test`n", [System.Text.UTF8Encoding]::new($false))
    & $git add -A
    & $git commit -q -m 'init'

    $remote = $null
    if ($WithRemote) {
        $remote = Join-Path $Root "$Name.git"
        $out = & git init -q --bare -b $Branch $remote 2>&1
        if ($LASTEXITCODE -ne 0) { throw "git init --bare завершился с кодом ${LASTEXITCODE}: $out" }
        & $git remote add origin $remote
        & $git push -q -u origin $Branch
    }
    return [pscustomobject]@{ RepoPath = $repo; RemotePath = $remote }
}
