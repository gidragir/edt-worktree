#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Запускает настоящий edt в песочнице: свой конфиг, клон, worktree и рабочие области.

.DESCRIPTION
    Во временном каталоге создаются проект demo (клон с удалённым репозиторием, эталонная
    ветка main), worktree ветки feature/T-1 и её рабочая область. Затем выполняется файл
    сценария. Настоящие конфиг, проекты и установка не затрагиваются, песочница удаляется.

    В сценарии доступны:
      edt <аргументы>   запуск bin\edt.ps1 дочерним pwsh, как у пользователя; печатает код
                        возврата, stdout и stderr, отдаёт объект с Exit, Out, Err
      $Sandbox          Root, Repo, Remote, Worktree, Workspace, Config

    1C:EDT в песочнице нет: open, warmup и update доходят только до запуска EDT.

.PARAMETER Scenario
    Файл сценария .ps1.

.PARAMETER ModulePath
    Манифест проверяемого модуля; по умолчанию src\EdtWorktree\EdtWorktree.psd1.

.PARAMETER Keep
    Не удалять песочницу.

.EXAMPLE
    pwsh -NoProfile -File .claude/skills/adding-edt-commands/Invoke-EdtSandbox.ps1 scratch/dirty.ps1

    Сценарий scratch/dirty.ps1:
        Set-Content (Join-Path $Sandbox.Worktree 'new.txt') 'правка'
        $r = edt remove demo T-1 -Yes
        "код $($r.Exit), worktree на месте: $(Test-Path $Sandbox.Worktree)"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)][string]$Scenario,
    [string]$ModulePath,
    [switch]$Keep
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$scenarioPath = (Resolve-Path -LiteralPath $Scenario).Path
. (Join-Path $PSScriptRoot '..\..\..\Tests\TestHelpers.ps1')
$manifest = if ($ModulePath) { (Resolve-Path -LiteralPath $ModulePath).Path } else { Get-EdtWtTestModulePath }
$edtScript = Join-Path (Split-Path -Parent $manifest) 'bin\edt.ps1'

function edt {
    $errFile = Join-Path $Sandbox.Root 'stderr.txt'
    $out = (& pwsh -NoProfile -File $edtScript @args 2>$errFile | Out-String).TrimEnd()
    $code = $LASTEXITCODE
    $err = "$(Get-Content -LiteralPath $errFile -Raw)".TrimEnd()
    Write-Host "> edt $args" -ForegroundColor Cyan
    Write-Host "  код: $code`n  stdout: $out`n  stderr: $err"
    return [pscustomobject]@{ Exit = $code; Out = $out; Err = $err }
}

$prevModules = $env:EDT_MODULES_DIR
$prevEncoding = [Console]::OutputEncoding
$state = Enter-EdtWtTestConfig
try {
    [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
    $env:EDT_MODULES_DIR = Join-Path $state.Root 'modules'
    $dirs = @{}
    foreach ($name in 'repos', 'worktrees', 'workspaces') {
        $dirs[$name] = (New-Item -ItemType Directory -Path (Join-Path $state.Root $name)).FullName
    }
    $cli = (New-Item -ItemType File -Path (Join-Path $state.Root '1cedtcli.exe')).FullName

    $repo = New-EdtWtTestRepo -Root $dirs.repos -Name 'demo' -Projects @{ 'src/cf' = 'Configuration' } -WithRemote
    $Sandbox = [pscustomobject]@{
        Root      = $state.Root
        Repo      = $repo.RepoPath
        Remote    = $repo.RemotePath
        Worktree  = Join-Path $dirs.worktrees 'demo\feature-T-1'
        Workspace = Join-Path $dirs.workspaces 'demo\feature-T-1'
        Config    = $state.Path
    }
    $added = & git -C $Sandbox.Repo worktree add -q -b feature/T-1 $Sandbox.Worktree 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git worktree add: $added" }
    New-Item -ItemType Directory -Path (Join-Path $Sandbox.Workspace '.metadata') -Force | Out-Null

    $config = [ordered]@{
        version  = 3
        paths    = [ordered]@{ repos_root = $dirs.repos; worktrees_root = $dirs.worktrees; workspaces_root = $dirs.workspaces }
        edt      = [ordered]@{ cli_path = $cli }
        git      = [ordered]@{ remote = 'origin'; branch_prefix = 'feature/' }
        projects = [ordered]@{ demo = [ordered]@{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @() } }
    }
    [IO.File]::WriteAllText($Sandbox.Config, ($config | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($false))

    Push-Location -LiteralPath $Sandbox.Root
    try { . $scenarioPath } finally { Pop-Location }
} finally {
    [Console]::OutputEncoding = $prevEncoding
    $env:EDT_MODULES_DIR = $prevModules
    $root = $state.Root
    # Exit-EdtWtTestConfig удаляет каталог: для -Keep он сначала переименовывается.
    if ($Keep) {
        Rename-Item -LiteralPath $root -NewName ((Split-Path -Leaf $root) + '_keep')
        Write-Host "Песочница: ${root}_keep"
    }
    Exit-EdtWtTestConfig -State $state
}
