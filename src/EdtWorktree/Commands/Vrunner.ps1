# ==============================================================================
# Команды обёртки vrunner (EdtWorktree v5.0)
# Слой: Commands (может вызывать Services/* и Commands/*; без Cli/* и Public/*).
# ==============================================================================

function Resolve-EdtWtVrunnerPlan {
    <#
      Готовит запуск vrunner: аргументы, окружение VRUNNER_EDT_* и рабочий каталог.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]$Context,
        [AllowEmptyCollection()][string[]]$Arguments = @(),
        [AllowEmptyCollection()][string[]]$PresetEnv = @()
    )

    $hasSettings = [bool]($Arguments | Where-Object { $_ -match '^--settings(=.*)?$' })
    $settingsFile = Join-Path $Context.WorktreePath 'autumn-properties.json'
    if (-not $hasSettings -and -not (Test-Path -LiteralPath $settingsFile)) {
        throw "Файл autumn-properties.json не найден в $($Context.WorktreePath): vrunner не получит настройки базы."
    }
    if (-not (Test-Path -LiteralPath $Context.WorkspaceDir)) {
        throw "Рабочая область EDT не найдена: $($Context.WorkspaceDir). Создайте её: edt open -NoGui"
    }

    $notes = @()
    $full = $false
    $vrArgs = @()
    foreach ($item in @($Arguments | Where-Object { $_ })) {
        if ($item -match '^--?full$') { $full = $true } else { $vrArgs += $item }
    }

    $findLoad = {
        param($list)
        for ($i = 0; $i -lt ($list.Count - 1); $i++) {
            if ($list[$i] -in @('cf', 'cfe') -and $list[$i + 1] -eq 'load') { return $i + 1 }
        }
        return -1
    }
    if ((& $findLoad $vrArgs) -ge 0) {
        $explicit = [bool]($vrArgs | Where-Object { $_ -eq '--increment' })
        $vrArgs = @($vrArgs | Where-Object { $_ -ne '--increment' })
        if (-not $full) {
            $loadAt = & $findLoad $vrArgs
            $vrArgs = @($vrArgs[0..$loadAt]) + '--increment' + @($vrArgs | Select-Object -Skip ($loadAt + 1))
            if (-not $explicit) { $notes += 'инкрементальная загрузка (отключить: -Full)' }
        }
    }

    $toolCfg = ($Context -is [EdtContext] -and $Context.Config) ? $Context.Config.edt : $null
    $cliPath = if ($Context.PSObject.Properties['EdtCliPath'] -and $Context.EdtCliPath) {
        [string]$Context.EdtCliPath
    } else {
        (Find-EdtWtInstallation -ToolConfig $toolCfg)?.CliPath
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

    $jvm = Resolve-EdtWtJvmArgs -JvmArgs $baseJvmArgs
    $wanted = [ordered]@{
        VRUNNER_EDT_WORKSPACE = $Context.WorkspaceDir
        VRUNNER_EDT_PATH      = $cliPath
        VRUNNER_EDT_VMARGS    = $jvm.MaxHeapArg ? $jvm.MaxHeapArg : "-Xmx$($jvm.MaxHeapGb)g"
        VRUNNER_EDT_TIMEOUT   = [string]$timeoutSec
    }
    $envVars = [ordered]@{}
    foreach ($name in $wanted.Keys) {
        if ($PresetEnv -notcontains $name) { $envVars[$name] = $wanted[$name] }
    }

    return [PSCustomObject]@{
        WorkingDirectory = $Context.WorktreePath
        Arguments        = $vrArgs
        Env              = $envVars
        Notes            = $notes
    }
}

function Invoke-EdtWtVrunner {
    <#
      Запускает vrunner в текущем worktree с рабочей областью EDT этого worktree.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()][string[]]$Arguments = @()
    )

    $context = Get-EdtWtContext
    $preset = @(Get-ChildItem Env: | Where-Object { $_.Name -like 'VRUNNER_EDT_*' } | Select-Object -ExpandProperty Name)
    $plan = Resolve-EdtWtVrunnerPlan -Context $context -Arguments $Arguments -PresetEnv $preset
    $vrunnerExe = ($context.Config?.edt?.vrunner_path) ? $context.Config.edt.vrunner_path : 'vrunner'

    foreach ($note in $plan.Notes) { Write-Host "    -> $note" -ForegroundColor Gray }

    Push-Location -LiteralPath $plan.WorkingDirectory
    try {
        foreach ($name in $plan.Env.Keys) { Set-Item -Path "Env:$name" -Value $plan.Env[$name] }
        & $vrunnerExe @($plan.Arguments) | Out-Host
    } finally {
        foreach ($name in $plan.Env.Keys) { Remove-Item -Path "Env:$name" -ErrorAction SilentlyContinue }
        Pop-Location
    }
}
