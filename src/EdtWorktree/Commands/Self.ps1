# ==============================================================================
# Команды самообновления и удаления модуля EdtWorktree v5.0
# Слой: Commands (может вызывать Services/* и Commands/*; без Cli/* и Public/*).
# Поддерживаются только виды установки Gallery, Zip и Dev ([EdtInstallKind]).
# ==============================================================================

function Update-EdtSelf {
    <#
    .SYNOPSIS
        Обновляет модуль EdtWorktree способом, подходящим виду установки.
    .DESCRIPTION
        Gallery - Update-PSResource (или Update-Module). Zip - скачивает install.ps1
        последнего выпуска и запускает его с -NoSetup. Dev - git pull --ff-only в клоне
        разработчика. После обновления модуль перезагружается в сессии.
    .EXAMPLE
        Update-EdtSelf
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param()

    $info = Get-EdtWtInstallInfo

    switch ($info.Kind) {
        ([EdtInstallKind]::Gallery) {
            if (-not $PSCmdlet.ShouldProcess('EdtWorktree', 'Обновить модуль из PowerShell Gallery')) { return }
            Write-Host '==> Обновление модуля EdtWorktree из PowerShell Gallery...' -ForegroundColor Cyan
            if (Get-Command -Name Update-PSResource -ErrorAction SilentlyContinue) {
                Update-PSResource -Name EdtWorktree -Repository PSGallery
            } else {
                Update-Module -Name EdtWorktree
            }
            Write-Host '==> Перезагрузка модуля в сессии...' -ForegroundColor Cyan
            Import-Module EdtWorktree -Force -DisableNameChecking
        }
        ([EdtInstallKind]::Zip) {
            $base = $env:EDT_RELEASE_URL ? $env:EDT_RELEASE_URL.TrimEnd('/') : 'https://github.com/gidragir/edt-worktree/releases/latest/download'
            $url = "$base/install.ps1"
            if (-not $PSCmdlet.ShouldProcess('EdtWorktree', "Обновить модуль установщиком из $url")) { return }
            Write-Host "==> Обновление модуля EdtWorktree: $url" -ForegroundColor Cyan
            $tmp = Join-Path ([IO.Path]::GetTempPath()) ('edtwt-install-' + [guid]::NewGuid().ToString('N') + '.ps1')
            try {
                Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing
                & pwsh -NoProfile -File $tmp -NoSetup
                if ($LASTEXITCODE -ne 0) {
                    throw [EdtProcessException]::new("Установщик завершился с кодом $LASTEXITCODE.", 'pwsh', $LASTEXITCODE)
                }
            } finally {
                Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            }
            Write-Host '==> Перезагрузка модуля в сессии...' -ForegroundColor Cyan
            Import-Module EdtWorktree -Force -DisableNameChecking
        }
        ([EdtInstallKind]::Dev) {
            if (-not (Get-Command -Name git -CommandType Application -ErrorAction SilentlyContinue)) {
                throw [EdtUsageException]::new('git не найден в PATH. Установите: winget install Git.Git')
            }
            $repoDir = $info.CloneDir
            if (-not $PSCmdlet.ShouldProcess($repoDir, 'Обновить модуль из Git-репозитория')) { return }
            Write-Host "==> Обновление модуля EdtWorktree из: $repoDir" -ForegroundColor Cyan

            $remotes = Invoke-EdtWtGit -C $repoDir remote
            if (-not $remotes) {
                Write-Host '    ! В репозитории не настроен remote (удалённый сервер).' -ForegroundColor Yellow
                Write-Host '    Для включения автообновлений добавьте remote: git remote add origin <url>' -ForegroundColor Yellow
                return
            }

            $out = Invoke-EdtWtGit -C $repoDir pull --ff-only 2>&1
            if ($LASTEXITCODE -ne 0) {
                Write-Host "    Ошибка git pull: $out" -ForegroundColor Red
                throw [EdtGitException]::new("Не удалось обновить репозиторий: $out", $LASTEXITCODE, 'pull --ff-only', ($out -join "`n"))
            }
            Write-Host "    $out" -ForegroundColor Gray

            Write-Host '==> Перезагрузка модуля в сессии...' -ForegroundColor Cyan
            $manifest = Join-Path $repoDir 'src' 'EdtWorktree' 'EdtWorktree.psd1'
            if (Test-Path -LiteralPath $manifest) {
                Import-Module $manifest -Force -DisableNameChecking
            } else {
                Import-Module EdtWorktree -Force -DisableNameChecking
            }
        }
    }

    Write-Host 'Модуль EdtWorktree обновлён.' -ForegroundColor Green
}

function Uninstall-EdtWorktree {
    <#
    .SYNOPSIS
        Удаляет установку модуля способом, подходящим виду установки.
    .DESCRIPTION
        Сначала печатает список удаляемого, затем (после подтверждения) удаляет модуль:
        Gallery - Uninstall-PSResource (или Uninstall-Module), Zip - каталог модуля в
        Modules, Dev - только ссылку на клон. Во всех случаях убирается shim edt и его
        запись в PATH. Конфиг, клоны проектов, worktree и рабочие области не трогает.
        -Purge дополнительно удаляет конфиг и (для Dev, если в нём нет незафиксированных
        изменений) клон репозитория.
        EDT_PATH_SCOPE=Process (для тестов) ограничивает правку PATH процессом.
    .PARAMETER Purge
        Удалить также каталог конфигурации и клон (Dev).
    .EXAMPLE
        Uninstall-EdtWorktree -WhatIf
    #>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param([switch]$Purge)

    $info = Get-EdtWtInstallInfo
    $processOnly = ($env:EDT_PATH_SCOPE -eq 'Process')
    $isDev = ($info.Kind -eq [EdtInstallKind]::Dev)
    $scope = $processOnly ? ' (только процесс)' : ' (пользователь)'

    Write-Host "==> Будет удалено (вид установки: $($info.Kind)):" -ForegroundColor Cyan
    switch ($info.Kind) {
        ([EdtInstallKind]::Gallery) { Write-Host '    модуль EdtWorktree из PowerShell Gallery (все версии)' }
        ([EdtInstallKind]::Zip) { Write-Host "    каталог модуля:  $($info.ModuleLink)" }
        ([EdtInstallKind]::Dev) { Write-Host "    ссылка модуля:  $($info.ModuleLink)" }
    }
    Write-Host "    shim edt:  $($info.ShimDir)  и запись в PATH$scope"
    if ($Purge) {
        if ($isDev) { Write-Host "    клон (если нет незафиксированных изменений): $($info.CloneDir)" }
        Write-Host "    каталог конфигурации: $($info.ConfigDir)"
    }
    Write-Host '    Клоны проектов, worktree и рабочие области не затрагиваются.' -ForegroundColor Gray

    if (-not $PSCmdlet.ShouldProcess($info.ModuleLink, 'Удалить установку EdtWorktree')) { return }

    # Решение о клоне принимается до удаления ссылки.
    $purgeClone = $false
    if ($Purge -and $isDev) {
        switch (Test-EdtWtDirtyWorkTree -Path $info.CloneDir) {
            'dirty' { Write-Warning "Клон не удалён: в нём есть незафиксированные изменения git ($($info.CloneDir)). Закоммитьте или уберите их (stash) либо удалите каталог вручную." }
            'unverified' { Write-Warning "Клон не удалён: не удалось проверить состояние git ($($info.CloneDir)). Проверьте каталог и удалите его вручную." }
            default { $purgeClone = $true }
        }
    }

    switch ($info.Kind) {
        ([EdtInstallKind]::Gallery) {
            if (Get-Command -Name Uninstall-PSResource -ErrorAction SilentlyContinue) {
                Uninstall-PSResource -Name EdtWorktree -Version '*'
            } else {
                Uninstall-Module -Name EdtWorktree -AllVersions -Force
            }
        }
        default {
            if (Get-Item -LiteralPath $info.ModuleLink -Force -ErrorAction SilentlyContinue) {
                Remove-EdtWtModuleLink -Path $info.ModuleLink
            }
        }
    }

    Remove-EdtWtShim

    if ($Purge) {
        if ($purgeClone -and (Get-Item -LiteralPath $info.CloneDir -Force -ErrorAction SilentlyContinue)) {
            Remove-Item -LiteralPath $info.CloneDir -Recurse -Force
        }
        # Только файлы конфигурации; каталог удаляется, лишь если после этого пуст.
        $cfgFile = Get-EdtWtUserConfigPath
        $cfgDir = $info.ConfigDir
        if ($cfgDir -and (Test-Path -LiteralPath $cfgDir -PathType Container)) {
            $leaf = Split-Path -Leaf $cfgFile
            $owned = Get-ChildItem -LiteralPath $cfgDir -Force -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -eq $leaf -or $_.Name -like "$leaf.v2.bak*" -or $_.Name -eq "$leaf.tmp" }
            foreach ($f in $owned) { Remove-Item -LiteralPath $f.FullName -Force }
            if (-not (Get-ChildItem -LiteralPath $cfgDir -Force -ErrorAction SilentlyContinue) -and (Split-Path -Parent $cfgDir)) {
                Remove-Item -LiteralPath $cfgDir -Force
            }
        }
    }

    Write-Host '==> EdtWorktree удалён. Откройте новую сессию PowerShell.' -ForegroundColor Green
}
