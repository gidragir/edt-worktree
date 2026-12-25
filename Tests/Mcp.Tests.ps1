BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
    Import-Module (Get-EdtWtTestModulePath) -Force
    $script:Mod = Get-Module EdtWorktree
}

AfterAll {
    Exit-EdtWtTestConfig -State $script:TestCfg
}

Describe 'Write-EdtWtPropertiesFile и пропуск mcpServerPort в .epf' {
    It 'пишет ключи в Ordinal-порядке с CRLF и Latin1' {
        $file = Join-Path $TestDrive 'prefs\test.prefs'
        & $script:Mod {
            param($p)
            $d = [ordered]@{ 'z' = '1'; 'a' = '2'; 'eclipse.preferences.version' = '1' }
            Write-EdtWtPropertiesFile -Path $p -Values $d
        } $file
        $raw = [IO.File]::ReadAllText($file, [Text.Encoding]::Latin1)
        $raw | Should -Be "a=2`r`neclipse.preferences.version=1`r`nz=1`r`n"
    }

    It 'Import-EdtWtEpf пропускает com.ditrix.edt.mcp.server/mcpServerPort' {
        $ws = Join-Path $TestDrive 'ws-epf'
        $epf = Join-Path $TestDrive 'export.epf'
        $epfContent = @(
            'file_export_version=3.0'
            '/instance/com.ditrix.edt.mcp.server/mcpServerPort=8765'
            '/instance/com.ditrix.edt.mcp.server/someOtherKey=true'
        ) -join "`r`n"
        [IO.File]::WriteAllText($epf, $epfContent, [Text.Encoding]::Latin1)

        $res = & $script:Mod { param($e, $w) Import-EdtWtEpf -EpfPath $e -WorkspaceDir $w } $epf $ws
        $res.Skipped | Should -BeGreaterOrEqual 1

        $prefs = Join-Path $ws '.metadata\.plugins\org.eclipse.core.runtime\.settings\com.ditrix.edt.mcp.server.prefs'
        $vals = & $script:Mod { param($p) Read-EdtWtPropertiesFile -Path $p } $prefs
        $vals.Contains('mcpServerPort') | Should -BeFalse
        $vals['someOtherKey'] | Should -Be 'true'
    }
}

Describe 'Get-EdtWtMcpPort' {
    It 'возвращает $null, если файл настроек отсутствует' {
        $ws = Join-Path $TestDrive 'ws-missing'
        $port = & $script:Mod { param($w) Get-EdtWtMcpPort -WorkspaceDir $w } $ws
        $port | Should -BeNullOrEmpty
    }

    It 'возвращает $null, если ключ mcpServerPort отсутствует' {
        $ws = Join-Path $TestDrive 'ws-nokey'
        $prefs = Join-Path $ws '.metadata\.plugins\org.eclipse.core.runtime\.settings\com.ditrix.edt.mcp.server.prefs'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $prefs) | Out-Null
        [IO.File]::WriteAllText($prefs, "eclipse.preferences.version=1`r`nother=true`r`n", [Text.Encoding]::Latin1)

        $port = & $script:Mod { param($w) Get-EdtWtMcpPort -WorkspaceDir $w } $ws
        $port | Should -BeNullOrEmpty
    }

    It 'возвращает $null для некорректных значений: <Value>' -TestCases @(
        @{ Value = 'abc' }
        @{ Value = '80' }
        @{ Value = '70000' }
    ) {
        param($Value)
        $ws = Join-Path $TestDrive "ws-bad-$Value"
        $prefs = Join-Path $ws '.metadata\.plugins\org.eclipse.core.runtime\.settings\com.ditrix.edt.mcp.server.prefs'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $prefs) | Out-Null
        [IO.File]::WriteAllText($prefs, "eclipse.preferences.version=1`r`nmcpServerPort=$Value`r`n", [Text.Encoding]::Latin1)

        $port = & $script:Mod { param($w) Get-EdtWtMcpPort -WorkspaceDir $w } $ws
        $port | Should -BeNullOrEmpty
    }

    It 'возвращает int для корректного порта в диапазоне 1024..65535' {
        $ws = Join-Path $TestDrive 'ws-valid'
        $prefs = Join-Path $ws '.metadata\.plugins\org.eclipse.core.runtime\.settings\com.ditrix.edt.mcp.server.prefs'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $prefs) | Out-Null
        [IO.File]::WriteAllText($prefs, "eclipse.preferences.version=1`r`nmcpServerPort=8765`r`n", [Text.Encoding]::Latin1)

        $port = & $script:Mod { param($w) Get-EdtWtMcpPort -WorkspaceDir $w } $ws
        $port | Should -Be 8765
        $port | Should -BeOfType [int]
    }
}

Describe 'Set-EdtWtMcpPort' {
    It 'записывает mcpServerPort, сохраняя остальные ключи и eclipse.preferences.version=1' {
        $ws = Join-Path $TestDrive 'ws-set'
        $prefs = Join-Path $ws '.metadata\.plugins\org.eclipse.core.runtime\.settings\com.ditrix.edt.mcp.server.prefs'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $prefs) | Out-Null
        [IO.File]::WriteAllText($prefs, "customKey=keep`r`n", [Text.Encoding]::Latin1)

        & $script:Mod { param($w) Set-EdtWtMcpPort -WorkspaceDir $w -Port 9123 } $ws

        $vals = & $script:Mod { param($p) Read-EdtWtPropertiesFile -Path $p } $prefs
        $vals['mcpServerPort'] | Should -Be '9123'
        $vals['customKey'] | Should -Be 'keep'
        $vals['eclipse.preferences.version'] | Should -Be '1'
    }

    It 'отклоняет порты вне диапазона 1024..65535' {
        $ws = Join-Path $TestDrive 'ws-set-bad'
        { & $script:Mod { param($w) Set-EdtWtMcpPort -WorkspaceDir $w -Port 80 } $ws } | Should -Throw
        { & $script:Mod { param($w) Set-EdtWtMcpPort -WorkspaceDir $w -Port 70000 } $ws } | Should -Throw
    }
}

Describe 'Find-EdtWtFreeMcpPort' {
    It 'пропускает порты из .prefs других рабочих областей и учитывает ExcludeWorkspace' {
        $root = Join-Path $TestDrive 'workspaces-scan'
        $ws1 = Join-Path $root 'projA\ws1'
        $ws2 = Join-Path $root 'projB\ws2'
        New-Item -ItemType Directory -Force -Path $ws1, $ws2 | Out-Null

        & $script:Mod { param($w) Set-EdtWtMcpPort -WorkspaceDir $w -Port 18100 } $ws1
        & $script:Mod { param($w) Set-EdtWtMcpPort -WorkspaceDir $w -Port 18101 } $ws2

        $port = & $script:Mod {
            param($r)
            Find-EdtWtFreeMcpPort -WorkspacesRoot $r -PortRange '18100-18105' -ProbeScript { $true }
        } $root
        $port | Should -Be 18102

        $portExcl = & $script:Mod {
            param($r, $ex)
            Find-EdtWtFreeMcpPort -WorkspacesRoot $r -PortRange '18100-18105' -ExcludeWorkspace $ex -ProbeScript { $true }
        } $root $ws1
        $portExcl | Should -Be 18100
    }

    It 'пропускает порты, на которых ProbeScript возвращает $false' {
        $root = Join-Path $TestDrive 'workspaces-probe'
        New-Item -ItemType Directory -Force -Path $root | Out-Null

        $port = & $script:Mod {
            param($r)
            Find-EdtWtFreeMcpPort -WorkspacesRoot $r -PortRange '18200-18205' -ProbeScript { param($p) $p -ne 18200 -and $p -ne 18201 }
        } $root
        $port | Should -Be 18202
    }

    It 'пропускает реально занятый TcpListener на loopback' {
        $root = Join-Path $TestDrive 'workspaces-tcp'
        New-Item -ItemType Directory -Force -Path $root | Out-Null

        $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
        $listener.Start()
        try {
            $busyPort = ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port
            if ($busyPort -ge 65535) { throw "Неожиданный эфемерный порт $busyPort" }
            $range = "$busyPort-$($busyPort + 3)"
            $port = & $script:Mod {
                param($r, $rng)
                Find-EdtWtFreeMcpPort -WorkspacesRoot $r -PortRange $rng
            } $root $range
            $port | Should -BeGreaterThan $busyPort
            $port | Should -BeLessOrEqual ($busyPort + 3)
        } finally {
            $listener.Stop()
        }
    }

    It 'пропускает порт, который слушают на всех адресах (<Address>)' -TestCases @(
        @{ Address = '0.0.0.0' }
        @{ Address = '::' }
    ) {
        param($Address)
        # Проба на 127.0.0.1 такой порт занимает успешно, поэтому одной её мало.
        $root = Join-Path $TestDrive 'workspaces-any'
        New-Item -ItemType Directory -Force -Path $root | Out-Null
        # Не эфемерный порт: у верхней границы диапазон вышел бы за 65535.
        $listener = $null
        foreach ($busyPort in 18600..18690) {
            $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Parse($Address), $busyPort)
            try { $listener.Start(); break } catch { $listener = $null }
        }
        $listener | Should -Not -BeNullOrEmpty
        try {
            $port = & $script:Mod { param($r, $rng) Find-EdtWtFreeMcpPort -WorkspacesRoot $r -PortRange $rng } $root "$busyPort-$($busyPort + 5)"
            $port | Should -BeGreaterThan $busyPort
        } finally {
            $listener.Stop()
        }
    }

    It 'бросает ошибку при некорректном или исчерпанном диапазоне' {
        $root = Join-Path $TestDrive 'workspaces-err'
        $ws1 = Join-Path $root 'proj\ws1'
        New-Item -ItemType Directory -Force -Path $ws1 | Out-Null

        { & $script:Mod { param($r) Find-EdtWtFreeMcpPort -WorkspacesRoot $r -PortRange 'bad' } $root } | Should -Throw
        { & $script:Mod { param($r) Find-EdtWtFreeMcpPort -WorkspacesRoot $r -PortRange '80-90' } $root } | Should -Throw
        { & $script:Mod { param($r) Find-EdtWtFreeMcpPort -WorkspacesRoot $r -PortRange '18305-18300' } $root } | Should -Throw
        { & $script:Mod { param($r) Find-EdtWtFreeMcpPort -WorkspacesRoot $r -PortRange '18300-70000' } $root } | Should -Throw

        & $script:Mod { param($w) Set-EdtWtMcpPort -WorkspaceDir $w -Port 18300 } $ws1
        { & $script:Mod { param($r) Find-EdtWtFreeMcpPort -WorkspacesRoot $r -PortRange '18300-18300' -ProbeScript { $true } } $root } | Should -Throw
    }

    It 'два параллельных runspace с мьютексом (включая заброшенный) получают разные порты' {
        $root = Join-Path $TestDrive 'workspaces-parallel'
        $wsA = Join-Path $root 'proj\wsA'
        $wsB = Join-Path $root 'proj\wsB'
        New-Item -ItemType Directory -Force -Path $wsA, $wsB | Out-Null
        $modPath = Get-EdtWtTestModulePath

        # Намеренно забрасываем мьютекс в отдельном потоке/runspace без ReleaseMutex()
        $abandonPs = [powershell]::Create()
        $abandonPs.AddScript({
            $m = [System.Threading.Mutex]::new($false, 'Local\EdtWorktree.McpPort')
            [void]$m.WaitOne(5000)
        }) | Out-Null
        $abandonPs.Invoke() | Out-Null
        $abandonPs.Dispose()

        $workerScript = {
            param($ModulePath, $WorkspacesRoot, $WorkspaceDir, $PortRange)
            Import-Module $ModulePath -Force
            $mod = Get-Module EdtWorktree
            $mutex = [System.Threading.Mutex]::new($false, 'Local\EdtWorktree.McpPort')
            $acquired = $false
            try {
                try {
                    $acquired = $mutex.WaitOne(10000)
                } catch [System.Threading.AbandonedMutexException] {
                    $acquired = $true
                }
                if (-not $acquired) { throw 'Timeout waiting for mutex' }
                return & $mod {
                    param($r, $w, $rng)
                    $p = Find-EdtWtFreeMcpPort -WorkspacesRoot $r -PortRange $rng -ExcludeWorkspace $w -ProbeScript { $true }
                    Set-EdtWtMcpPort -WorkspaceDir $w -Port $p
                    return $p
                } $WorkspacesRoot $WorkspaceDir $PortRange
            } finally {
                if ($acquired) { $mutex.ReleaseMutex() }
                $mutex.Dispose()
            }
        }

        $ps1 = [powershell]::Create()
        $ps2 = [powershell]::Create()
        try {
            $ps1.AddScript($workerScript).AddArgument($modPath).AddArgument($root).AddArgument($wsA).AddArgument('18400-18410') | Out-Null
            $ps2.AddScript($workerScript).AddArgument($modPath).AddArgument($root).AddArgument($wsB).AddArgument('18400-18410') | Out-Null
            $ar1 = $ps1.BeginInvoke()
            $ar2 = $ps2.BeginInvoke()
            $res1 = @($ps1.EndInvoke($ar1))
            $res2 = @($ps2.EndInvoke($ar2))

            $ps1.Streams.Error.Count | Should -Be 0 -Because ($ps1.Streams.Error | Out-String)
            $ps2.Streams.Error.Count | Should -Be 0 -Because ($ps2.Streams.Error | Out-String)
            $res1[0] | Should -Not -Be $res2[0]
            @($res1[0], $res2[0]) | Should -Contain 18400
            @($res1[0], $res2[0]) | Should -Contain 18401
        } finally {
            $ps1.Dispose()
            $ps2.Dispose()
        }
    }
}

Describe 'Invoke-EdtWorktreeOpen -McpPort' {
    BeforeAll {
        $script:WsRoot = Join-Path $script:TestCfg.Root 'open-ws'
        $cfg = @{
            version = 3
            paths   = @{ workspaces_root = ($script:WsRoot -replace '\\', '/') }
            mcp     = @{ port_range = '18500-18540' }
        }
        [IO.File]::WriteAllText($env:EDT_CONFIG_PATH, ($cfg | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($false))

        function Write-TestPort($Ws, $Port) {
            InModuleScope EdtWorktree -Parameters @{ w = $Ws; p = $Port } { param($w, $p) Set-EdtWtMcpPort -WorkspaceDir $w -Port $p }
        }
        function Get-TestPort($Ws) {
            InModuleScope EdtWorktree -Parameters @{ w = $Ws } { param($w) Get-EdtWtMcpPort -WorkspaceDir $w }
        }
        function Get-TestPrefsPath($Ws) { Join-Path $Ws '.metadata\.plugins\org.eclipse.core.runtime\.settings\com.ditrix.edt.mcp.server.prefs' }
        function Invoke-TestOpen {
            [CmdletBinding()]
            param([hashtable]$OpenArgs = @{})
            InModuleScope EdtWorktree -Parameters @{ OpenArgs = $OpenArgs } {
                param($OpenArgs)
                Invoke-EdtWorktreeOpen @OpenArgs
            }
        }
    }

    AfterAll {
        Remove-Item -LiteralPath $env:EDT_CONFIG_PATH -Force -ErrorAction SilentlyContinue
    }

    BeforeEach {
        if (Test-Path -LiteralPath $script:WsRoot) { Remove-Item -LiteralPath $script:WsRoot -Recurse -Force }
        $projRoot = Join-Path $script:WsRoot 'proj'
        $script:Ws = Join-Path $projRoot 'feature-a'
        New-Item -ItemType Directory -Force -Path $script:Ws, (Join-Path $projRoot '_reference') | Out-Null
        $script:OpenCtx = InModuleScope EdtWorktree -Parameters @{
            ProjRoot = $projRoot; Ws = $script:Ws; Wt = (Join-Path $script:TestCfg.Root 'wt')
        } {
            param($ProjRoot, $Ws, $Wt)
            [EdtContext]@{
                ProjectName  = 'proj'
                WorktreeName = 'feature-a'
                WorktreePath = $Wt
                WorkspaceDir = $Ws
                ReferenceDir = (Join-Path $ProjRoot '_reference')
                CfProject    = 'src/cf'
                Extensions   = [string[]]@()
                Config       = (Get-EdtWtConfig)
            }
        }
        $script:PortAtCopy = 'не вызывался'
        $script:PortAtGui = 'не вызывался'

        Mock -ModuleName EdtWorktree Get-EdtWtContext { $script:OpenCtx }
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses { }
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner { [pscustomobject]@{ Listening = $false; ProcessId = $null; ProcessName = ''; CommandLine = ''; IsOwner = $false } }
        Mock -ModuleName EdtWorktree Wait-EdtWtMcpReady { $script:PortAtWait = $Port }
        Mock -ModuleName EdtWorktree Initialize-EdtWtWorkspace {
            if ($Refresh) {
                Remove-Item -LiteralPath $script:Ws -Recurse -Force
                New-Item -ItemType Directory -Force -Path $script:Ws | Out-Null
            }
            $true
        }
        Mock -ModuleName EdtWorktree Repair-EdtWtWorkspaceLocations { }
        Mock -ModuleName EdtWorktree Test-EdtWtWorkspaceFreshness { }
        Mock -ModuleName EdtWorktree Get-EdtWtImportTargets { [pscustomobject]@{ Targets = @(); Skipped = @(); Existing = @() } }
        Mock -ModuleName EdtWorktree Copy-EdtWtPreferences { $script:PortAtCopy = Get-TestPort $script:Ws }
        Mock -ModuleName EdtWorktree Start-EdtWtGui { $script:PortAtGui = Get-TestPort $script:Ws }
    }

    It 'отклоняет недопустимое значение до любых действий: "<Value>"' -TestCases @(
        @{ Value = 'abc' }
        @{ Value = '' }
        @{ Value = '1023' }
        @{ Value = '65536' }
        @{ Value = '-1' }
        @{ Value = '99999999999' }
    ) {
        { Invoke-TestOpen @{ McpPort = $Value } 6>$null } | Should -Throw '*1024*65535*'
        Should -Invoke Initialize-EdtWtWorkspace -ModuleName EdtWorktree -Exactly 0
    }

    It '-Refresh возвращает порт сразу после клонирования и ещё раз после Copy-EdtWtPreferences' {
        Write-TestPort $script:Ws 32950
        Mock -ModuleName EdtWorktree Copy-EdtWtPreferences {
            $script:PortAtCopy = Get-TestPort $script:Ws
            Remove-Item -LiteralPath (Get-TestPrefsPath $script:Ws)
        }
        Invoke-TestOpen @{ Refresh = $true } 6>$null
        $script:PortAtCopy | Should -Be 32950
        $script:PortAtGui | Should -Be 32950
        Get-TestPort $script:Ws | Should -Be 32950
    }

    It '-Refresh: сбой после клонирования (<Step>) не теряет порт' -TestCases @(
        @{ Step = 'Repair-EdtWtWorkspaceLocations' }
        @{ Step = 'Get-EdtWtImportTargets' }
        @{ Step = 'Copy-EdtWtPreferences' }
    ) {
        param($Step)
        Write-TestPort $script:Ws 32950
        Mock -ModuleName EdtWorktree $Step { throw 'сбой шага' }
        { Invoke-TestOpen @{ Refresh = $true } 6>$null } | Should -Throw '*сбой шага*'
        Get-TestPort $script:Ws | Should -Be 32950
    }

    It '-Refresh: сбой клонирования называет прежний порт и не создаёт область' {
        Write-TestPort $script:Ws 32950
        Mock -ModuleName EdtWorktree Initialize-EdtWtWorkspace {
            Remove-Item -LiteralPath $script:Ws -Recurse -Force
            throw 'robocopy завершился с ошибкой'
        }
        { Invoke-TestOpen @{ Refresh = $true } 6>$null } | Should -Throw '*robocopy завершился с ошибкой*32950*-Refresh -McpPort 32950*'
        Test-Path -LiteralPath $script:Ws | Should -BeFalse
    }

    It '-Refresh: сбой до удаления области порт не теряет и в ошибке его не называет' {
        Write-TestPort $script:Ws 32950
        Mock -ModuleName EdtWorktree Initialize-EdtWtWorkspace { throw 'область занята' }
        $err = { Invoke-TestOpen @{ Refresh = $true } 6>$null } | Should -Throw -PassThru
        $err.Exception.Message | Should -Be 'область занята'
        Get-TestPort $script:Ws | Should -Be 32950
    }

    It 'без -McpPort и без прежнего порта файл настроек MCP не создаётся и не меняется' {
        Invoke-TestOpen 6>$null
        $prefs = Get-TestPrefsPath $script:Ws
        Test-Path -LiteralPath $prefs | Should -BeFalse

        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $prefs) | Out-Null
        [IO.File]::WriteAllText($prefs, "z=1`na=2`n", [Text.Encoding]::Latin1)
        Invoke-TestOpen 6>$null
        [IO.File]::ReadAllText($prefs, [Text.Encoding]::Latin1) | Should -Be "z=1`na=2`n"
        Should -Invoke Start-EdtWtGui -ModuleName EdtWorktree -Exactly 2
    }

    It '-McpPort auto оставляет уже заданный порт' {
        Write-TestPort $script:Ws 32950
        Invoke-TestOpen @{ McpPort = 'AUTO' } 6>$null
        Get-TestPort $script:Ws | Should -Be 32950
    }

    It '-McpPort auto берёт свободный порт из mcp.port_range, минуя порты других областей' {
        Write-TestPort (Join-Path $script:WsRoot 'other\ws') 18500
        Invoke-TestOpen @{ McpPort = 'auto' } 6>$null
        $script:PortAtGui | Should -BeGreaterThan 18500
        $script:PortAtGui | Should -BeLessOrEqual 18540
    }

    It 'явный -McpPort записывается после настроек IDE и до запуска' {
        Write-TestPort $script:Ws 32940
        Invoke-TestOpen @{ McpPort = '32950' } 6>$null
        $script:PortAtCopy | Should -Be 32940
        $script:PortAtGui | Should -Be 32950
    }

    It 'открытая IDE с другим портом (<McpPort>, прежний <Previous>) - ошибка до изменений' -TestCases @(
        @{ McpPort = '32950'; Previous = 32940 }
        @{ McpPort = '32950'; Previous = $null }
        @{ McpPort = 'auto'; Previous = $null }
    ) {
        if ($Previous) { Write-TestPort $script:Ws $Previous }
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses { [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = 4242 } }
        { Invoke-TestOpen @{ McpPort = $McpPort } 6>$null } | Should -Throw '*4242*'
        Get-TestPort $script:Ws | Should -Be $Previous
        Should -Invoke Initialize-EdtWtWorkspace -ModuleName EdtWorktree -Exactly 0
    }

    It 'порт уже совпадает (<McpPort>): файл не переписывается, открытая IDE не мешает' -TestCases @(
        @{ McpPort = '32950' }
        @{ McpPort = 'auto' }
    ) {
        param($McpPort)
        $prefs = Get-TestPrefsPath $script:Ws
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $prefs) | Out-Null
        # Порядок ключей и LF не такие, как у Set-EdtWtMcpPort: любая запись их изменит.
        $text = "z=1`nmcpServerPort=32950`n"
        [IO.File]::WriteAllText($prefs, $text, [Text.Encoding]::Latin1)
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses { [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = 4242 } }
        Invoke-TestOpen @{ McpPort = $McpPort } 6>$null
        [IO.File]::ReadAllText($prefs, [Text.Encoding]::Latin1) | Should -Be $text
    }

    It '-NoGui -McpPort записывает порт и не запускает IDE' {
        Invoke-TestOpen @{ NoGui = $true; McpPort = '32950' } 6>$null
        Get-TestPort $script:Ws | Should -Be 32950
        Should -Invoke Start-EdtWtGui -ModuleName EdtWorktree -Exactly 0
    }

    It '-McpPort <McpPort> -WhatIf показывает порт и ничего не пишет' -TestCases @(
        @{ McpPort = 'auto'; Expected = '185\d\d' }
        @{ McpPort = '32950'; Expected = '32950' }
    ) {
        param($McpPort, $Expected)
        $out = Invoke-TestOpen @{ McpPort = $McpPort; WhatIf = $true } 6>&1 | Out-String
        $out | Should -Match "MCP порт \(будет записан\): $Expected"
        @(Get-ChildItem -LiteralPath $script:Ws -Recurse -Force).Count | Should -Be 0
    }

    It 'если область не создана без -WhatIf, порт не выбирается и не пишется' {
        Remove-Item -LiteralPath $script:Ws -Recurse -Force
        Mock -ModuleName EdtWorktree Initialize-EdtWtWorkspace { $false }
        $out = Invoke-TestOpen @{ McpPort = '32950' } 6>&1 | Out-String
        $out | Should -Not -Match 'MCP порт'
        Test-Path -LiteralPath $script:Ws | Should -BeFalse
    }

    It '-WhatIf без перемен не обещает запись уже заданного порта' {
        Write-TestPort $script:Ws 32950
        $out = Invoke-TestOpen @{ McpPort = 'auto'; WhatIf = $true } 6>&1 | Out-String
        $out | Should -Match 'MCP порт \(уже записан\): 32950'
        $out | Should -Not -Match 'будет записан'
    }

    It '-McpPort auto меняет порт, записанный и в другой области, на свободный' {
        Write-TestPort $script:Ws 32950
        Write-TestPort (Join-Path $script:WsRoot 'other\feature-b') 32950
        Invoke-TestOpen @{ McpPort = 'auto' } 6>$null
        $script:PortAtGui | Should -BeGreaterOrEqual 18500
        $script:PortAtGui | Should -BeLessOrEqual 18540
        Get-TestPort (Join-Path $script:WsRoot 'other\feature-b') | Should -Be 32950
    }

    It '-McpPort auto меняет порт, который слушает чужой процесс; -WhatIf показывает то же' {
        Write-TestPort $script:Ws 32950
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner {
            [pscustomobject]@{ Listening = $Port -eq 32950; ProcessId = 5151; ProcessName = 'node.exe'; CommandLine = 'node.exe server.js'; IsOwner = $false }
        }
        $out = Invoke-TestOpen @{ McpPort = 'auto'; WhatIf = $true } 6>&1 | Out-String
        $out | Should -Match 'MCP порт \(будет записан\): 185\d\d'
        Get-TestPort $script:Ws | Should -Be 32950

        Invoke-TestOpen @{ McpPort = 'auto' } 6>$null
        $script:PortAtGui | Should -BeGreaterOrEqual 18500
        $script:PortAtGui | Should -BeLessOrEqual 18540
    }

    It '-McpPort auto: порт слушает чужой процесс, а IDE области открыта - ошибка до изменений (-Wait: <UseWait>)' -TestCases @(
        @{ UseWait = $true }
        @{ UseWait = $false }
    ) {
        param($UseWait)
        Write-TestPort $script:Ws 32950
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses { [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = 4242 } }
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner {
            [pscustomobject]@{ Listening = $true; ProcessId = 5151; ProcessName = 'node.exe'; CommandLine = 'node.exe server.js'; IsOwner = $false }
        }
        $openArgs = @{ McpPort = 'auto'; Wait = $UseWait }
        { Invoke-TestOpen $openArgs 6>$null } | Should -Throw '*4242*'
        Get-TestPort $script:Ws | Should -Be 32950
        Should -Invoke Initialize-EdtWtWorkspace -ModuleName EdtWorktree -Exactly 0
        Should -Invoke Wait-EdtWtMcpReady -ModuleName EdtWorktree -Exactly 0
    }

    It '-McpPort auto: порт слушает IDE самой области - ничего не меняется' {
        Write-TestPort $script:Ws 32950
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses { [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = 4242 } }
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner {
            [pscustomobject]@{ Listening = $true; ProcessId = 4242; ProcessName = '1cedt.exe'; CommandLine = ''; IsOwner = $true }
        }
        Invoke-TestOpen @{ McpPort = 'auto' } 6>$null
        Get-TestPort $script:Ws | Should -Be 32950
    }

    It '-McpPort auto при совпадении портов и открытой IDE - ошибка, порт не меняется' {
        Write-TestPort $script:Ws 32950
        Write-TestPort (Join-Path $script:WsRoot 'other\feature-b') 32950
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses { [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = 4242 } }
        { Invoke-TestOpen @{ McpPort = 'auto' } 6>$null } | Should -Throw '*4242*'
        Get-TestPort $script:Ws | Should -Be 32950
        Should -Invoke Initialize-EdtWtWorkspace -ModuleName EdtWorktree -Exactly 0
    }

    It '-McpPort auto -WhatIf при совпадении портов показывает новый порт и не пишет его' {
        Write-TestPort $script:Ws 32950
        Write-TestPort (Join-Path $script:WsRoot 'other\feature-b') 32950
        $out = Invoke-TestOpen @{ McpPort = 'auto'; WhatIf = $true } 6>&1 | Out-String
        $out | Should -Match 'MCP порт \(будет записан\): 185\d\d'
        Get-TestPort $script:Ws | Should -Be 32950
    }

    It 'порт, записанный параллельной командой во время открытия, не затирается (<Name>)' -TestCases @(
        @{ Name = 'auto, порта не было'; Before = $null; OpenArgs = @{ McpPort = 'auto' } }
        @{ Name = 'auto, порт был'; Before = 32940; OpenArgs = @{ McpPort = 'auto' } }
        @{ Name = 'без -McpPort'; Before = 32940; OpenArgs = @{} }
    ) {
        if ($Before) { Write-TestPort $script:Ws $Before }
        Mock -ModuleName EdtWorktree Copy-EdtWtPreferences { Write-TestPort $script:Ws 32941 }
        Invoke-TestOpen $OpenArgs 6>$null
        $script:PortAtGui | Should -Be 32941
    }

    It 'IDE открылась во время подготовки - порт не пишется, ошибка (<Name>)' -TestCases @(
        @{ Name = 'явный порт'; OpenArgs = @{ McpPort = '32950' }; Left = 32940; DropPrefs = $false }
        @{ Name = 'auto, порт занят другой областью'; OpenArgs = @{ McpPort = 'auto' }; Left = 32940; DropPrefs = $false }
        @{ Name = '-Refresh, порт пропал при переносе настроек'; OpenArgs = @{ Refresh = $true }; Left = $null; DropPrefs = $true }
    ) {
        $script:DropPrefs = $DropPrefs
        Write-TestPort $script:Ws 32940
        Write-TestPort (Join-Path $script:WsRoot 'other\feature-b') 32940
        $script:IdeStarted = $false
        Mock -ModuleName EdtWorktree Copy-EdtWtPreferences {
            $script:IdeStarted = $true
            if ($script:DropPrefs) { Remove-Item -LiteralPath (Get-TestPrefsPath $script:Ws) }
        }
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses {
            if ($script:IdeStarted) { [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = 4242 } }
        }
        { Invoke-TestOpen $OpenArgs 6>$null } | Should -Throw '*4242*'
        Get-TestPort $script:Ws | Should -Be $Left
        Should -Invoke Start-EdtWtGui -ModuleName EdtWorktree -Exactly 0
    }

    It '-Refresh с явным -McpPort записывает новый порт, а не прежний' {
        Write-TestPort $script:Ws 32940
        Invoke-TestOpen @{ Refresh = $true; McpPort = '32950' } 6>$null
        $script:PortAtCopy | Should -Be 32940
        $script:PortAtGui | Should -Be 32950
    }

    It '-Refresh возвращает прежний порт, даже если свой порт записан в эталоне (<Name>)' -TestCases @(
        @{ Name = 'auto'; OpenArgs = @{ McpPort = 'auto' } }
        @{ Name = 'без -McpPort'; OpenArgs = @{} }
    ) {
        Write-TestPort $script:Ws 32950
        Write-TestPort $script:OpenCtx.ReferenceDir 32930
        Mock -ModuleName EdtWorktree Initialize-EdtWtWorkspace { Write-TestPort $script:Ws 32930; $true }
        $argsCopy = $OpenArgs.Clone()
        $argsCopy['Refresh'] = $true
        Invoke-TestOpen $argsCopy 6>$null
        $script:PortAtGui | Should -Be 32950
    }

    It '-Refresh -WhatIf показывает прежний порт как будущую запись и ничего не меняет' {
        Write-TestPort $script:Ws 32950
        Mock -ModuleName EdtWorktree Initialize-EdtWtWorkspace { $true }
        $prefs = Get-TestPrefsPath $script:Ws
        $before = [IO.File]::ReadAllBytes($prefs)
        $out = Invoke-TestOpen @{ Refresh = $true; WhatIf = $true } 6>&1 | Out-String
        $out | Should -Match 'MCP порт \(будет записан\): 32950'
        [IO.File]::ReadAllBytes($prefs) | Should -Be $before
    }

    It 'явный порт другой области - предупреждение с её именем, порт всё равно пишется' {
        Write-TestPort (Join-Path $script:WsRoot 'other\feature-b') 32950
        Invoke-TestOpen @{ McpPort = '32950' } -WarningVariable warn -WarningAction SilentlyContinue 6>$null
        "$warn" | Should -BeLike '*32950*other\feature-b*'
        Get-TestPort $script:Ws | Should -Be 32950

        # Собственный порт области дублем не считается.
        Remove-Item -LiteralPath (Join-Path $script:WsRoot 'other') -Recurse -Force
        Invoke-TestOpen @{ McpPort = '32950' } -WarningVariable warn2 -WarningAction SilentlyContinue 6>$null
        @($warn2).Count | Should -Be 0
    }

    It '-NoGui -Wait - ошибка до любых действий' {
        { Invoke-TestOpen @{ NoGui = $true; Wait = $true } 6>$null } | Should -Throw '*-NoGui*-Wait*'
        Should -Invoke Get-EdtWtContext -ModuleName EdtWorktree -Exactly 0
    }

    It '-Timeout вне 1..86400 отклоняется' {
        { Invoke-TestOpen @{ Wait = $true; Timeout = 0 } 6>$null } | Should -Throw
        Should -Invoke Initialize-EdtWtWorkspace -ModuleName EdtWorktree -Exactly 0
    }

    It 'явный порт слушает чужой процесс - ошибка с PID и областью до изменений (-Wait: <UseWait>)' -TestCases @(
        @{ UseWait = $true }
        @{ UseWait = $false }
    ) {
        param($UseWait)
        Write-TestPort $script:Ws 32940
        $script:OtherIde = Join-Path $script:WsRoot 'other\feature-b'
        Write-TestPort $script:OtherIde 32950
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner {
            [pscustomobject]@{ Listening = $true; ProcessId = 5151; ProcessName = '1cedt.exe'; CommandLine = "1cedt.exe -data `"$script:OtherIde`""; IsOwner = $false }
        }
        $openArgs = @{ McpPort = '32950'; Wait = $UseWait }
        { Invoke-TestOpen $openArgs 6>$null } | Should -Throw '*32950*5151*other\feature-b*'
        Get-TestPort $script:Ws | Should -Be 32940
        Should -Invoke Initialize-EdtWtWorkspace -ModuleName EdtWorktree -Exactly 0
        Should -Invoke Start-EdtWtGui -ModuleName EdtWorktree -Exactly 0
    }

    It 'явный порт слушает посторонний процесс - ошибка с PID' {
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner {
            [pscustomobject]@{ Listening = $true; ProcessId = 5151; ProcessName = 'node.exe'; CommandLine = 'node.exe server.js'; IsOwner = $false }
        }
        { Invoke-TestOpen @{ McpPort = '32950' } 6>$null } | Should -Throw '*32950*5151*'
        Should -Invoke Initialize-EdtWtWorkspace -ModuleName EdtWorktree -Exactly 0
    }

    It '-Wait после запуска ждёт на записанном порту с заданным пределом' {
        Invoke-TestOpen @{ McpPort = '32950'; Wait = $true; Timeout = 42 } 6>$null
        Should -Invoke Start-EdtWtGui -ModuleName EdtWorktree -Exactly 1
        Should -Invoke Wait-EdtWtMcpReady -ModuleName EdtWorktree -Exactly 1 -ParameterFilter {
            $Port -eq 32950 -and $TimeoutSec -eq 42 -and $WorkspaceDir -eq $script:Ws
        }
    }

    It '-Wait без порта ждёт на 8765 с пределом 600 и ничего не пишет' {
        Invoke-TestOpen @{ Wait = $true } 6>$null
        Should -Invoke Wait-EdtWtMcpReady -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Port -eq 8765 -and $TimeoutSec -eq 600 }
        Test-Path -LiteralPath (Get-TestPrefsPath $script:Ws) | Should -BeFalse
    }

    It '-Wait при открытой IDE только ждёт (<Name>)' -TestCases @(
        @{ Name = 'без -McpPort'; OpenArgs = @{} }
        @{ Name = 'тот же порт'; OpenArgs = @{ McpPort = '32950' } }
        @{ Name = 'auto'; OpenArgs = @{ McpPort = 'auto' } }
    ) {
        Write-TestPort $script:Ws 32950
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses { [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = 4242 } }
        $argsCopy = $OpenArgs.Clone()
        $argsCopy['Wait'] = $true
        Invoke-TestOpen $argsCopy 6>$null
        Should -Invoke Wait-EdtWtMcpReady -ModuleName EdtWorktree -Exactly 1 -ParameterFilter { $Port -eq 32950 }
        foreach ($step in 'Initialize-EdtWtWorkspace', 'Repair-EdtWtWorkspaceLocations', 'Get-EdtWtImportTargets', 'Copy-EdtWtPreferences', 'Start-EdtWtGui') {
            Should -Invoke $step -ModuleName EdtWorktree -Exactly 0
        }
    }

    It '-Wait при открытой IDE предупреждает, что явный порт записан в другой области' {
        Write-TestPort $script:Ws 32950
        Write-TestPort (Join-Path $script:WsRoot 'other\feature-b') 32950
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses { [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = 4242 } }
        Invoke-TestOpen @{ McpPort = '32950'; Wait = $true } -WarningVariable warn -WarningAction SilentlyContinue 6>$null
        "$warn" | Should -BeLike '*32950*other\feature-b*'
        Should -Invoke Wait-EdtWtMcpReady -ModuleName EdtWorktree -Exactly 1
    }

    It '-Wait при открытой IDE и другом порте - ошибка без ожидания' {
        Write-TestPort $script:Ws 32940
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses { [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = 4242 } }
        { Invoke-TestOpen @{ McpPort = '32950'; Wait = $true } 6>$null } | Should -Throw '*4242*'
        Should -Invoke Wait-EdtWtMcpReady -ModuleName EdtWorktree -Exactly 0
    }

    It '-Wait -WhatIf ничего не ждёт (IDE открыта: <Running>)' -TestCases @(
        @{ Running = $true }
        @{ Running = $false }
    ) {
        param($Running)
        if ($Running) {
            Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses { [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = 4242 } }
        }
        Invoke-TestOpen @{ Wait = $true; WhatIf = $true } 6>$null
        Should -Invoke Wait-EdtWtMcpReady -ModuleName EdtWorktree -Exactly 0
    }

    It 'переживает заброшенный мьютекс и освобождает его после себя' {
        $tryLock = {
            param([bool]$Release)
            $m = [System.Threading.Mutex]::new($false, 'Local\EdtWorktree.McpPort')
            $ok = $m.WaitOne(0)
            if ($ok -and $Release) { $m.ReleaseMutex() }
            $ok
        }
        # Свой дескриптор держит объект мьютекса живым после гибели потока-владельца.
        $keep = [System.Threading.Mutex]::new($false, 'Local\EdtWorktree.McpPort')
        try {
            $ps = [powershell]::Create()
            try { $ps.AddScript($tryLock).AddArgument($false).Invoke()[0] | Should -BeTrue } finally { $ps.Dispose() }

            Invoke-TestOpen @{ McpPort = '32950' } 6>$null
            Get-TestPort $script:Ws | Should -Be 32950

            $ps = [powershell]::Create()
            try { $ps.AddScript($tryLock).AddArgument($true).Invoke()[0] | Should -BeTrue } finally { $ps.Dispose() }
        } finally {
            $keep.Dispose()
        }
    }
}

Describe 'Invoke-EdtWorktreeOpen -McpPort -WhatIf без рабочей области' {
    # Initialize-EdtWtWorkspace здесь настоящий: под -WhatIf он возвращает $false.
    BeforeAll {
        $script:WsRoot = Join-Path $script:TestCfg.Root 'open-whatif'
        $cfg = @{
            version = 3
            paths   = @{ workspaces_root = $script:WsRoot }
            mcp     = @{ port_range = '18500-18540' }
        }
        [IO.File]::WriteAllText($env:EDT_CONFIG_PATH, ($cfg | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($false))
        $projRoot = Join-Path $script:WsRoot 'proj'
        New-Item -ItemType Directory -Force -Path (Join-Path $projRoot '_reference') | Out-Null
        $script:OpenCtx = InModuleScope EdtWorktree -Parameters @{
            ProjRoot = $projRoot; Wt = (Join-Path $script:TestCfg.Root 'wt')
        } {
            param($ProjRoot, $Wt)
            [EdtContext]@{
                ProjectName  = 'proj'
                WorktreeName = 'feature-a'
                WorktreePath = $Wt
                WorkspaceDir = (Join-Path $ProjRoot 'feature-a')
                ReferenceDir = (Join-Path $ProjRoot '_reference')
                CfProject    = 'src/cf'
                Extensions   = [string[]]@()
                Config       = (Get-EdtWtConfig)
            }
        }
    }

    AfterAll {
        Remove-Item -LiteralPath $env:EDT_CONFIG_PATH -Force -ErrorAction SilentlyContinue
    }

    It '-McpPort <McpPort> показывает порт и ничего не создаёт' -TestCases @(
        @{ McpPort = 'auto'; Expected = '185\d\d' }
        @{ McpPort = '32950'; Expected = '32950' }
    ) {
        param($McpPort, $Expected)
        Mock -ModuleName EdtWorktree Get-EdtWtContext { $script:OpenCtx }
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses { }
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner { [pscustomobject]@{ Listening = $false; IsOwner = $false } }
        Mock -ModuleName EdtWorktree Repair-EdtWtWorkspaceLocations { }
        Mock -ModuleName EdtWorktree Copy-EdtWtPreferences { }
        Mock -ModuleName EdtWorktree Start-EdtWtGui { }

        $out = InModuleScope EdtWorktree -Parameters @{ McpPort = $McpPort } {
            param($McpPort)
            Invoke-EdtWorktreeOpen -McpPort $McpPort -WhatIf
        } 6>&1 | Out-String
        $out | Should -Match "MCP порт \(будет записан\): $Expected"
        # Шаги над несуществующей областью не выполнялись.
        $out | Should -Not -Match 'Расширения:'
        @(Get-ChildItem -LiteralPath $script:WsRoot -Recurse -Force).FullName |
            Should -Be @((Split-Path -Parent $script:OpenCtx.WorkspaceDir), $script:OpenCtx.ReferenceDir)
        Should -Invoke Start-EdtWtGui -ModuleName EdtWorktree -Exactly 0
    }
}

Describe 'Get-EdtWtPortOwner' {
    BeforeAll {
        $script:OwnerWs = Join-Path $TestDrive 'ws-owner'
        $script:OtherWs = Join-Path $TestDrive 'ws-other'
    }

    BeforeEach {
        Mock -ModuleName EdtWorktree Get-CimInstance {
            $ws = switch -Regex ($Filter) { '= 1234$' { $script:OwnerWs } '= 5678$' { $script:OtherWs } }
            if ($ws) { [pscustomobject]@{ Name = '1cedt.exe'; CommandLine = "1cedt.exe -data `"$ws`"" } }
        }
    }

    It 'порт никто не слушает' {
        Mock -ModuleName EdtWorktree Get-NetTCPConnection { }
        $r = & $script:Mod { param($w) Get-EdtWtPortOwner -Port 18765 -WorkspaceDir $w } $script:OwnerWs
        $r.Listening | Should -BeFalse
        $r.IsOwner | Should -BeFalse
        $r.ProcessId | Should -BeNullOrEmpty
    }

    It 'слушает IDE этой рабочей области' {
        Mock -ModuleName EdtWorktree Get-NetTCPConnection { [pscustomobject]@{ OwningProcess = 1234 } }
        $r = & $script:Mod { param($w) Get-EdtWtPortOwner -Port 18765 -WorkspaceDir $w } $script:OwnerWs
        $r.Listening | Should -BeTrue
        $r.IsOwner | Should -BeTrue
        $r.ProcessId | Should -Be 1234
        $r.ProcessName | Should -Be '1cedt.exe'
        $r.CommandLine | Should -Match '-data'
        Should -Invoke Get-NetTCPConnection -ModuleName EdtWorktree -ParameterFilter { $LocalPort -contains 18765 }
    }

    It 'слушает IDE другой рабочей области' {
        Mock -ModuleName EdtWorktree Get-NetTCPConnection { [pscustomobject]@{ OwningProcess = 5678 } }
        $r = & $script:Mod { param($w) Get-EdtWtPortOwner -Port 18765 -WorkspaceDir $w } $script:OwnerWs
        $r.Listening | Should -BeTrue
        $r.IsOwner | Should -BeFalse
        $r.ProcessId | Should -Be 5678
    }

    It 'из нескольких слушателей берёт владельца рабочей области' {
        Mock -ModuleName EdtWorktree Get-NetTCPConnection {
            [pscustomobject]@{ OwningProcess = 5678 }
            [pscustomobject]@{ OwningProcess = 1234 }
        }
        $r = & $script:Mod { param($w) Get-EdtWtPortOwner -Port 18765 -WorkspaceDir $w } $script:OwnerWs
        $r.IsOwner | Should -BeTrue
        $r.ProcessId | Should -Be 1234
    }

    It 'без владельца берёт первого слушателя, даже если процесс недоступен' {
        Mock -ModuleName EdtWorktree Get-NetTCPConnection {
            [pscustomobject]@{ OwningProcess = 4 }
            [pscustomobject]@{ OwningProcess = 5678 }
        }
        $r = & $script:Mod { param($w) Get-EdtWtPortOwner -Port 18765 -WorkspaceDir $w } $script:OwnerWs
        $r.Listening | Should -BeTrue
        $r.IsOwner | Should -BeFalse
        $r.ProcessId | Should -Be 4
        $r.CommandLine | Should -BeNullOrEmpty
    }
}

Describe 'Test-EdtWtMcpEndpoint' {
    BeforeAll {
        function Get-FreeLoopbackPort {
            $l = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
            $l.Start()
            try { $l.LocalEndpoint.Port } finally { $l.Stop() }
        }

        # Поддельный сервер MCP в отдельном runspace; останавливается закрытием listener.
        function Enter-FakeMcp {
            param([hashtable]$Options = @{})
            $port = Get-FreeLoopbackPort
            $listener = [Net.HttpListener]::new()
            $listener.Prefixes.Add("http://127.0.0.1:$port/")
            $listener.Start()
            $log = [Collections.ArrayList]::Synchronized([Collections.ArrayList]::new())
            $ps = [powershell]::Create()
            $null = $ps.AddScript({
                    param($listener, $log, $opt)
                    while ($listener.IsListening) {
                        try { $c = $listener.GetContext() } catch { break }
                        $body = [IO.StreamReader]::new($c.Request.InputStream).ReadToEnd()
                        $rpc = if ($body) { $body | ConvertFrom-Json }
                        $null = $log.Add([pscustomobject]@{
                                Verb = $c.Request.HttpMethod; Path = $c.Request.Url.AbsolutePath
                                Method = $rpc.method; Arguments = $rpc.params.arguments; Tool = $rpc.params.name
                                Session = $c.Request.Headers['Mcp-Session-Id']; Origin = $c.Request.Headers['Origin']
                            })
                        $res = $c.Response
                        if ($opt.Status) {
                            $res.StatusCode = $opt.Status
                        } elseif ($rpc.method -like 'notifications/*') {
                            $res.StatusCode = if ($opt.NotifyStatus) { $opt.NotifyStatus } else { 202 }
                        } elseif ($c.Request.HttpMethod -eq 'POST') {
                            $result = '{}'
                            if ($rpc.method -eq 'initialize') {
                                if ($opt.SessionId) { $res.AddHeader('Mcp-Session-Id', $opt.SessionId) }
                            } else { $result = $opt.CallResult }
                            $json = '{"jsonrpc":"2.0","id":' + $rpc.id + ',"result":' + $result + '}'
                            if ($opt.Sse) {
                                $res.ContentType = 'text/event-stream'
                                $note = '{"jsonrpc":"2.0","method":"notifications/progress","params":{}}'
                                $json = "event: message`ndata: $note`n`nevent: message`ndata: $json`n`n"
                            } else { $res.ContentType = 'application/json' }
                            if ($opt.Raw) { $json = $opt.Raw }
                            $bytes = [Text.Encoding]::UTF8.GetBytes($json)
                            $res.OutputStream.Write($bytes, 0, $bytes.Length)
                        }
                        $res.Close()
                    }
                }).AddArgument($listener).AddArgument($log).AddArgument($Options)
            [pscustomobject]@{ Port = $port; Log = $log; Listener = $listener; PowerShell = $ps; Async = $ps.BeginInvoke() }
        }

        function Exit-FakeMcp($Server) {
            $Server.Listener.Close()
            if (-not $Server.Async.AsyncWaitHandle.WaitOne(5000)) { $Server.PowerShell.Stop() }
            $Server.PowerShell.Dispose()
        }

        function Invoke-Probe([int]$Port, [int]$TimeoutSec = 5) {
            & $script:Mod { param($p, $t) Test-EdtWtMcpEndpoint -Port $p -TimeoutSec $t } $Port $TimeoutSec
        }

        function Get-CallResult([object[]]$Projects) {
            @{
                content           = @(@{ type = 'text'; text = 'digest' })
                structuredContent = @{ workspace = 'w'; projects = $Projects }
            } | ConvertTo-Json -Depth 6 -Compress
        }
    }

    AfterEach {
        if ($script:Server) { Exit-FakeMcp $script:Server; $script:Server = $null }
    }

    It 'SSE и Mcp-Session-Id: все проекты ready' {
        $script:Server = Enter-FakeMcp @{
            Sse = $true; SessionId = 'test-sess'
            CallResult = Get-CallResult @(@{ name = 'Conf'; state = 'ready' }, @{ name = 'Ext'; state = 'ready'; open = $true; edtProject = $true })
        }
        $r = Invoke-Probe $script:Server.Port
        $r.Error | Should -BeNullOrEmpty
        $r.State | Should -Be 'ready'
        $r.Projects.Name | Should -Be @('Conf', 'Ext')
        $r.Projects.State | Should -Be @('ready', 'ready')

        $log = @($script:Server.Log)
        $log.Verb | Should -Be @('POST', 'POST', 'POST', 'DELETE')
        $log.Path | Should -Be @('/mcp', '/mcp', '/mcp', '/mcp')
        $log.Method[0..2] | Should -Be @('initialize', 'notifications/initialized', 'tools/call')
        $log[2].Tool | Should -Be 'list_projects'
        $log[2].Arguments.format | Should -Be 'json'
        $log[0].Session | Should -BeNullOrEmpty
        $log[1].Session | Should -Be 'test-sess'
        $log[2].Session | Should -Be 'test-sess'
        $log[3].Session | Should -Be 'test-sess'
        @($log.Origin | Where-Object { $_ }) | Should -BeNullOrEmpty
    }

    It 'обычный JSON без сессии: ready, DELETE не отправляется' {
        $script:Server = Enter-FakeMcp @{ CallResult = Get-CallResult @(@{ name = 'Conf'; state = 'ready' }) }
        (Invoke-Probe $script:Server.Port).State | Should -Be 'ready'
        @($script:Server.Log).Verb | Should -Be @('POST', 'POST', 'POST')
    }

    It 'отказ на notifications/initialized не мешает опросу' {
        $script:Server = Enter-FakeMcp @{ NotifyStatus = 400; CallResult = Get-CallResult @(@{ name = 'Conf'; state = 'ready' }) }
        (Invoke-Probe $script:Server.Port).State | Should -Be 'ready'
    }

    It 'проект в состоянии <Value> -> loading' -TestCases @(
        @{ Value = 'building' }
        @{ Value = 'loading' }
        @{ Value = 'not_available' }
        @{ Value = 'unknown' }
    ) {
        param($Value)
        $script:Server = Enter-FakeMcp @{ CallResult = Get-CallResult @(@{ name = 'A'; state = 'ready' }, @{ name = 'B'; state = $Value }) }
        $r = Invoke-Probe $script:Server.Port
        $r.State | Should -Be 'loading'
        $r.Projects.State | Should -Be @('ready', $Value)
    }

    It 'закрытые и не-EDT проекты не мешают готовности' {
        $script:Server = Enter-FakeMcp @{
            CallResult = Get-CallResult @(
                @{ name = 'A'; state = 'ready' }
                @{ name = 'Closed'; state = 'not_available'; open = $false }
                @{ name = 'Plain'; state = 'unknown'; edtProject = $false })
        }
        (Invoke-Probe $script:Server.Port).State | Should -Be 'ready'
    }

    It 'нет ни одного учитываемого проекта -> loading (<Name>)' -TestCases @(
        @{ Name = 'пусто'; Projects = @() }
        @{ Name = 'только закрытый'; Projects = @(@{ name = 'C'; state = 'ready'; open = $false }) }
    ) {
        param($Projects)
        $script:Server = Enter-FakeMcp @{ CallResult = Get-CallResult $Projects }
        $r = Invoke-Probe $script:Server.Port
        $r.State | Should -Be 'loading'
        $r.Error | Should -BeNullOrEmpty
    }

    It 'без structuredContent берёт список из <Name>' -TestCases @(
        @{ Name = 'content[0].text'; CallResult = '{"content":[{"type":"text","text":"{\"projects\":[{\"name\":\"A\",\"state\":\"ready\"}]}"}]}' }
        @{ Name = 'result.projects'; CallResult = '{"projects":[{"name":"A","state":"ready"}]}' }
    ) {
        param($CallResult)
        $script:Server = Enter-FakeMcp @{ CallResult = $CallResult }
        $r = Invoke-Probe $script:Server.Port
        $r.State | Should -Be 'ready'
        $r.Projects.Name | Should -Be 'A'
    }

    It 'неожиданный ответ -> unknown (<Name>)' -TestCases @(
        @{ Name = 'isError'; Options = @{ CallResult = '{"isError":true,"content":[{"type":"text","text":"boom"}]}' }; Expected = 'boom' }
        @{ Name = 'только дайджест'; Options = @{ CallResult = '{"content":[{"type":"text","text":"digest"}]}' }; Expected = '.' }
        @{ Name = 'не JSON'; Options = @{ Raw = '<html>' }; Expected = '.' }
        @{ Name = 'ошибка JSON-RPC'; Options = @{ Raw = '{"jsonrpc":"2.0","id":1,"error":{"code":-1,"message":"nope"}}' }; Expected = 'nope' }
        @{ Name = 'HTTP 401'; Options = @{ Status = 401 }; Expected = '401' }
        @{ Name = 'HTTP 403'; Options = @{ Status = 403 }; Expected = '403' }
    ) {
        param($Options, $Expected)
        $script:Server = Enter-FakeMcp $Options
        $r = Invoke-Probe $script:Server.Port
        $r.State | Should -Be 'unknown'
        $r.Error | Should -Match $Expected
        @($r.Projects).Count | Should -Be 0
    }

    It 'на порту никого -> unknown' {
        $r = Invoke-Probe (Get-FreeLoopbackPort)
        $r.State | Should -Be 'unknown'
        $r.Error | Should -Not -BeNullOrEmpty
    }

    It 'сервер молчит -> unknown по таймауту' {
        $silent = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
        $silent.Start()
        try {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $r = Invoke-Probe $silent.LocalEndpoint.Port 1
            $sw.Elapsed.TotalSeconds | Should -BeLessThan 4
            $r.State | Should -Be 'unknown'
            $r.Error | Should -Not -BeNullOrEmpty
        } finally {
            $silent.Stop()
        }
    }
}

Describe 'Wait-EdtWtMcpReady' {
    BeforeAll {
        $script:WaitWs = Join-Path $TestDrive 'ws-wait'
        $script:WaitRoot = Join-Path $script:TestCfg.Root 'wait-ws'
        $cfg = @{ version = 3; paths = @{ workspaces_root = $script:WaitRoot } }
        [IO.File]::WriteAllText($env:EDT_CONFIG_PATH, ($cfg | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($false))
        function Get-TestOwner([bool]$Listening, [bool]$IsOwner, $ProcessId, [string]$CommandLine) {
            [pscustomobject]@{ Listening = $Listening; IsOwner = $IsOwner; ProcessId = $ProcessId; CommandLine = $CommandLine }
        }
        function Invoke-Wait([int]$TimeoutSec = 30, [int]$PollIntervalSec = 3) {
            & $script:Mod {
                param($w, $t, $i)
                Wait-EdtWtMcpReady -WorkspaceDir $w -Port 18765 -TimeoutSec $t -PollIntervalSec $i
            } $script:WaitWs $TimeoutSec $PollIntervalSec
        }
    }

    AfterAll {
        Remove-Item -LiteralPath $env:EDT_CONFIG_PATH -Force -ErrorAction SilentlyContinue
    }

    BeforeEach {
        Mock -ModuleName EdtWorktree Start-Sleep { }
        Mock -ModuleName EdtWorktree Stop-Process { }
        Mock -ModuleName EdtWorktree Stop-EdtWtProcesses { }
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses { [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = 4242 } }
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner { Get-TestOwner $true $true 4242 }
        Mock -ModuleName EdtWorktree Test-EdtWtMcpEndpoint { [pscustomobject]@{ State = 'ready'; Error = '' } }
    }

    It 'loading -> ready: возвращает последний результат опроса' {
        $script:Probes = 0
        Mock -ModuleName EdtWorktree Test-EdtWtMcpEndpoint {
            $script:Probes++
            [pscustomobject]@{ State = if ($script:Probes -lt 3) { 'loading' } else { 'ready' }; Error = '' }
        }
        (Invoke-Wait).State | Should -Be 'ready'
        Should -Invoke Test-EdtWtMcpEndpoint -ModuleName EdtWorktree -Exactly 3
        Should -Invoke Start-Sleep -ModuleName EdtWorktree -Exactly 2
    }

    It 'ждёт, пока порт не начнут слушать, при живой IDE' {
        $script:Looks = 0
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner {
            $script:Looks++
            if ($script:Looks -lt 2) { Get-TestOwner $false $false $null } else { Get-TestOwner $true $true 4242 }
        }
        (Invoke-Wait).State | Should -Be 'ready'
        Should -Invoke Test-EdtWtMcpEndpoint -ModuleName EdtWorktree -Exactly 1
    }

    It 'чужой процесс на порту - сразу ошибка с PID, ложной готовности нет' {
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner { Get-TestOwner $true $false 5151 }
        { Invoke-Wait } | Should -Throw '*18765*5151*edt open -McpPort auto*'
        Should -Invoke Test-EdtWtMcpEndpoint -ModuleName EdtWorktree -Exactly 0
        Should -Invoke Start-Sleep -ModuleName EdtWorktree -Exactly 0
    }

    It 'порт слушает IDE другой области - ошибка называет эту область' {
        $script:OtherWs = Join-Path $script:WaitRoot 'other\feature-b'
        New-Item -ItemType Directory -Force -Path $script:OtherWs | Out-Null
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner { Get-TestOwner $true $false 5151 "1cedt.exe -data `"$script:OtherWs`"" }
        { Invoke-Wait } | Should -Throw '*PID 5151, рабочая область other\feature-b*'
    }

    It 'таймаут называет причину последнего опроса, а устаревшую - нет (<Name>)' -TestCases @(
        @{ Name = 'сервер требует токен'; Last = 'unknown'; LastError = 'HTTP 401 на initialize'; Expected = '*unknown (HTTP 401 на initialize).' }
        @{ Name = 'после сбоя - loading'; Last = 'loading'; LastError = ''; Expected = '*состояние: loading.' }
    ) {
        param($Last, $LastError, $Expected)
        $script:Last = $Last
        $script:LastError = $LastError
        $script:Probes = 0
        Mock -ModuleName EdtWorktree Test-EdtWtMcpEndpoint {
            $script:Probes++
            if ($script:Probes -eq 1) { [pscustomobject]@{ State = 'unknown'; Error = 'первый сбой' } }
            else { [pscustomobject]@{ State = $script:Last; Error = $script:LastError } }
        }
        Mock -ModuleName EdtWorktree Start-Sleep { [Threading.Thread]::Sleep(200) }
        { Invoke-Wait -TimeoutSec 1 } | Should -Throw $Expected
    }

    It 'IDE закрылась - ошибка раньше срока' {
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses { }
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner { Get-TestOwner $false $false $null }
        { Invoke-Wait } | Should -Throw '*IDE закрылась*starting*'
    }

    It 'таймаут называет последнее состояние (<State>) и не трогает процессы' -TestCases @(
        @{ State = 'loading'; Listening = $true }
        @{ State = 'no-mcp'; Listening = $false }
    ) {
        param($State, $Listening)
        $script:Listening = $Listening
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner { Get-TestOwner $script:Listening $script:Listening 4242 }
        Mock -ModuleName EdtWorktree Test-EdtWtMcpEndpoint { [pscustomobject]@{ State = 'loading'; Error = '' } }
        # Срок меряется по часам, а не по числу опросов: здесь Start-Sleep настоящий быть не может.
        Mock -ModuleName EdtWorktree Start-Sleep { [Threading.Thread]::Sleep(200) }
        $sw = [Diagnostics.Stopwatch]::StartNew()
        { Invoke-Wait -TimeoutSec 1 } | Should -Throw "*Таймаут*18765*(1 с)*$State*"
        $sw.Elapsed.TotalSeconds | Should -BeGreaterOrEqual 0.9
        $sw.Elapsed.TotalSeconds | Should -BeLessThan 5
        Should -Invoke Stop-Process -ModuleName EdtWorktree -Exactly 0
        Should -Invoke Stop-EdtWtProcesses -ModuleName EdtWorktree -Exactly 0
    }

    It 'предел опроса и паузы не выходит за оставшееся время' {
        Mock -ModuleName EdtWorktree Test-EdtWtMcpEndpoint { [pscustomobject]@{ State = 'loading'; Error = '' } }
        Mock -ModuleName EdtWorktree Start-Sleep { [Threading.Thread]::Sleep(1100) }
        { Invoke-Wait -TimeoutSec 1 -PollIntervalSec 60 } | Should -Throw '*Таймаут*'
        Should -Invoke Test-EdtWtMcpEndpoint -ModuleName EdtWorktree -ParameterFilter { $TimeoutSec -eq 1 }
        Should -Invoke Start-Sleep -ModuleName EdtWorktree -ParameterFilter { $Milliseconds -le 1000 }
    }

    It 'при большом запасе времени опрос идёт с пределом 5 с' {
        $null = Invoke-Wait -TimeoutSec 600
        Should -Invoke Test-EdtWtMcpEndpoint -ModuleName EdtWorktree -ParameterFilter { $TimeoutSec -eq 5 }
    }
}

Describe 'Get-EdtMcpEndpoint' {
    BeforeAll {
        $script:EpRoot = Join-Path $script:TestCfg.Root 'endpoint'
        $script:EpWs = Join-Path $script:EpRoot 'ws'
        $repos = Join-Path $script:EpRoot 'repos'
        $repo = (New-EdtWtTestRepo -Root $repos -Name 'retail').RepoPath
        $script:CodeA = Join-Path $script:EpRoot 'wt\task-a'
        $script:CodeB = Join-Path $script:EpRoot 'wt\Задача б'
        foreach ($pair in @(@($script:CodeA, 'feature/a'), @($script:CodeB, 'feature/b'))) {
            $out = & git -C $repo worktree add -q -b $pair[1] $pair[0] 2>&1
            if ($LASTEXITCODE -ne 0) { throw "git worktree add: $out" }
        }
        $cfg = @{ version = 3; paths = @{ repos_root = $repos; workspaces_root = ($script:EpWs -replace '\\', '/') } }
        [IO.File]::WriteAllText($env:EDT_CONFIG_PATH, ($cfg | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($false))

        # Область; Port - записать в prefs, Run - PID запущенной на ней IDE.
        function Add-TestWs([string]$Name, $Port, $Run) {
            $ws = Join-Path $script:EpWs $Name
            New-Item -ItemType Directory -Force -Path $ws | Out-Null
            if ($Port) { InModuleScope EdtWorktree -Parameters @{ w = $ws; p = $Port } { param($w, $p) Set-EdtWtMcpPort -WorkspaceDir $w -Port $p } }
            if ($Run) { $script:Running[$ws] = $Run }
        }
        function Invoke-TestGetEndpoint([string]$ProjectName = '') {
            InModuleScope EdtWorktree -Parameters @{ ProjectName = $ProjectName } {
                param($ProjectName)
                if ($ProjectName) { Get-EdtMcpEndpoint -ProjectName $ProjectName } else { Get-EdtMcpEndpoint }
            }
        }
    }

    AfterAll {
        Remove-Item -LiteralPath $env:EDT_CONFIG_PATH -Force -ErrorAction SilentlyContinue
    }

    BeforeEach {
        if (Test-Path -LiteralPath $script:EpWs) { Remove-Item -LiteralPath $script:EpWs -Recurse -Force }
        $script:Running = @{}
        # Порт -> слушатель: own, foreign; нет ключа - никто.
        $script:Listeners = @{}
        $script:Probe = @{}
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses {
            if ($script:Running.ContainsKey($WorkspaceDir)) { [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = $script:Running[$WorkspaceDir] } }
        }
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner {
            $who = $script:Listeners[$Port]
            [pscustomobject]@{
                Listening = [bool]$who
                IsOwner   = $who -eq 'own'
                ProcessId = if ($who -eq 'own') { $script:Running[$WorkspaceDir] } elseif ($who) { 999 }
            }
        }
        Mock -ModuleName EdtWorktree Test-EdtWtMcpEndpoint { [pscustomobject]@{ State = $script:Probe[$Port] } }
    }

    It 'две области retail возвращают типизированные EdtMcpEndpoint с ветками и WorkspaceDir' {
        Add-TestWs 'retail\feature-a' 32911 101
        Add-TestWs 'retail\feature-b' 32912 102
        $rows = @(Invoke-TestGetEndpoint)
        $rows.Count | Should -Be 2
        $rows.Project | Should -Be @('retail', 'retail')
        $rows.Worktree | Should -Be @('feature-a', 'feature-b')
        $rows.Branch | Should -Be @('feature/a', 'feature/b')
        $rows[0].WorkspaceDir | Should -Be (Join-Path $script:EpWs 'retail\feature-a')
        $rows[1].WorkspaceDir | Should -Be (Join-Path $script:EpWs 'retail\feature-b')
    }

    It 'строка - только у области с портом или запущенной IDE; без клона Branch пуст' {
        Add-TestWs 'retail\feature-a' $null $null
        Add-TestWs 'retail\_reference' $null $null
        Add-TestWs 'retail\feature-b' 32912 $null
        Add-TestWs 'noclone\x' $null 103
        $rows = @(Invoke-TestGetEndpoint)
        $rows.Project | Should -Be @('noclone', 'retail')
        $rows.Worktree | Should -Be @('x', 'feature-b')
        $rows[0].Branch | Should -Be ''
    }

    It 'запущенная IDE без mcpServerPort - порт 8765, его URL и точный набор полей EdtMcpEndpoint' {
        Add-TestWs 'retail\feature-a' $null 101
        $row = Invoke-TestGetEndpoint
        $row.Port | Should -Be 8765
        $row.Url | Should -Be 'http://localhost:8765/mcp'
        $row.IsRunning | Should -BeTrue
        $row.IsListening | Should -BeFalse
        $row.Pid | Should -Be 101
        $row.PSObject.TypeNames | Should -Contain 'EdtMcpEndpoint'
        $row.PSObject.Properties.Name | Should -Be @('Project', 'Worktree', 'Branch', 'WorkspaceDir', 'Port', 'Url', 'IsRunning', 'IsListening', 'Pid')
        $row.PSObject.Properties.Name | Should -Not -Contain 'Token'
    }

    It 'заполняет IsRunning, IsListening, Pid и опрашивает только свой слушающий порт' {
        Add-TestWs 'p\1ready' 32901 1
        Add-TestWs 'p\2loading' 32902 2
        Add-TestWs 'p\3nomcp' 32903 3
        Add-TestWs 'p\4conflict' 32904 4
        Add-TestWs 'p\5unknown' 32905 5
        Add-TestWs 'p\6closed' 32906 $null
        $script:Listeners = @{ 32901 = 'own'; 32902 = 'own'; 32904 = 'foreign'; 32905 = 'own'; 32906 = 'foreign' }
        $script:Probe = @{ 32901 = 'ready'; 32902 = 'loading'; 32905 = 'unknown' }
        $rows = @(Invoke-TestGetEndpoint)
        $rows.IsRunning | Should -Be @($true, $true, $true, $true, $true, $false)
        $rows.IsListening | Should -Be @($true, $true, $false, $true, $true, $false)
        $rows.Pid | Should -Be @(1, 2, 3, 999, 5, $null)
        Should -Invoke Test-EdtWtMcpEndpoint -ModuleName EdtWorktree -Exactly 3
    }

    It '-ProjectName ограничивает выборку' {
        Add-TestWs 'retail\feature-a' 32911 $null
        Add-TestWs 'other\x' 32912 $null
        @(Invoke-TestGetEndpoint -ProjectName 'retail').Project | Should -Be @('retail')
    }

    It 'Invoke-EdtCommand mcp --json без строк - [] (корень: <Name>)' -TestCases @(
        @{ Name = 'нет'; Create = $false }
        @{ Name = 'пустой'; Create = $true }
    ) {
        param($Create)
        if ($Create) { New-Item -ItemType Directory -Force -Path $script:EpWs | Out-Null }
        $out = @(Invoke-EdtCommand mcp --json *>&1)
        $out.Count | Should -Be 1
        $out[0] | Should -BeExactly '[]'
    }

    It 'Invoke-EdtCommand mcp --json возвращает валидный JSON-массив (областей: <Count>)' -TestCases @(
        @{ Count = 1 }
        @{ Count = 2 }
    ) {
        param($Count)
        foreach ($i in 1..$Count) { Add-TestWs "retail\w$i" (32910 + $i) $null }
        $out = Invoke-EdtCommand mcp --json | Out-String
        $data = $out | ConvertFrom-Json -NoEnumerate
        $data.Count | Should -Be $Count
        $data[0].IsRunning | Should -BeFalse
        $data[0].IsListening | Should -BeFalse
        $data[0].Port | Should -Be 32911
        $data[0].Pid | Should -BeNullOrEmpty
    }

    It 'Invoke-EdtCommand mcp --json сохраняет кириллицу в проекте и путях' {
        Add-TestWs 'retail\feature-b' 32912 $null
        Add-TestWs 'Розница\ветка' 32913 $null
        $out = Invoke-EdtCommand mcp --json | Out-String
        $data = $out | ConvertFrom-Json -NoEnumerate
        ($data | Where-Object Project -EQ 'retail').Branch | Should -Be 'feature/b'
        ($data | Where-Object Project -EQ 'Розница').WorkspaceDir | Should -Be (Join-Path $script:EpWs 'Розница\ветка')
    }

    It 'без строк не возвращает объектов' {
        @(Invoke-TestGetEndpoint).Count | Should -Be 0
    }
}

Describe 'Sync-EdtMcpConfig' {
    BeforeAll {
        $cfg = @{
            version  = 3
            projects = @{ retail = @{ ref_branch = 'main' }; amadeo = @{ ref_branch = 'main'; mcp_name = 'edt-ama' } }
        }
        [IO.File]::WriteAllText($env:EDT_CONFIG_PATH, ($cfg | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($false))

        function Get-TestEndpoint([string]$Project, [string]$Worktree, [string]$CodePath, [int]$Port) {
            $script:CodePaths["$Project\$Worktree"] = $CodePath
            InModuleScope EdtWorktree -Parameters @{
                Project = $Project; Worktree = $Worktree; Port = $Port
            } {
                param($Project, $Worktree, $Port)
                [EdtMcpEndpoint]@{
                    Project      = $Project
                    Worktree     = $Worktree
                    Branch       = $Worktree
                    WorkspaceDir = "X:\ws\$Project\$Worktree"
                    Port         = $Port
                    Url          = "http://localhost:$Port/mcp"
                    IsRunning    = $false
                    IsListening  = $false
                    Pid          = $null
                }
            }
        }
        function Invoke-TestSync([hashtable]$SyncArgs = @{}) {
            InModuleScope EdtWorktree -Parameters @{ SyncArgs = $SyncArgs } {
                param($SyncArgs)
                Sync-EdtMcpConfig @SyncArgs
            }
        }
        function Write-TestMcp([string]$Text) { [IO.File]::WriteAllText($script:McpFile, $Text, [Text.UTF8Encoding]::new($false)) }
        function Read-TestMcp { Get-Content -LiteralPath $script:McpFile -Raw | ConvertFrom-Json }
    }

    AfterAll {
        Remove-Item -LiteralPath $env:EDT_CONFIG_PATH -Force -ErrorAction SilentlyContinue
    }

    BeforeEach {
        $script:Dir = Join-Path $TestDrive ('sync ' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $script:Dir | Out-Null
        $script:McpFile = Join-Path $script:Dir '.mcp.json'
        $script:CodePaths = @{}
        $script:Endpoints = @(Get-TestEndpoint retail feature-a $script:Dir 32911)
        Mock -ModuleName EdtWorktree Get-EdtMcpEndpoint { $script:Endpoints }
        Mock -ModuleName EdtWorktree Get-EdtWtWorktreeMap {
            $proj = Split-Path -Leaf $RepoPath
            $map = @{}
            foreach ($e in $script:Endpoints) {
                if ($e.Project -eq $proj -and $script:CodePaths.ContainsKey("$($e.Project)\$($e.Worktree)")) {
                    $map[$e.Worktree] = [pscustomobject]@{ Path = $script:CodePaths["$($e.Project)\$($e.Worktree)"]; Branch = $e.Branch }
                }
            }
            return $map
        }
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner { [pscustomobject]@{ Listening = $false; ProcessId = $null; CommandLine = ''; IsOwner = $false } }
    }

    It 'меняет только url своих серверов; чужие серверы, поля и ключи сохраняются' {
        Write-TestMcp (@'
{
  "$schema": "x",
  "mcpServers": {
    "jira": { "command": "jira", "args": [ "one" ], "env": {} },
    "edt-retail": { "type": "sse", "url": "http://localhost:1/mcp", "headers": { "X-Имя": "значение" } }
  }
}
'@)
        Invoke-TestSync @{ Path = $script:Dir } 6>$null
        $text = Get-Content -LiteralPath $script:McpFile -Raw
        $json = $text | ConvertFrom-Json
        $json.'$schema' | Should -Be 'x'
        $json.mcpServers.'edt-retail'.url | Should -Be 'http://localhost:32911/mcp'
        $json.mcpServers.'edt-retail'.type | Should -Be 'sse'
        $json.mcpServers.'edt-retail'.headers.'X-Имя' | Should -Be 'значение'
        $json.mcpServers.jira.command | Should -Be 'jira'
        $text | Should -Match '"args": \[\s*"one"\s*\]'
        @($json.mcpServers.PSObject.Properties.Name) | Should -Be @('jira', 'edt-retail')
    }

    It 'создаёт файл без BOM и без временных остатков; имя - mcp_name, иначе edt- и имя проекта' {
        $script:Endpoints = @(
            Get-TestEndpoint retail feature-a (Join-Path $script:Dir 'retail') 32911
            Get-TestEndpoint amadeo feature-a (Join-Path $script:Dir 'amadeo') 32912
        )
        Invoke-TestSync @{ Path = $script:Dir } 6>$null
        $json = Read-TestMcp
        @($json.mcpServers.PSObject.Properties.Name) | Should -Be @('edt-retail', 'edt-ama')
        $json.mcpServers.'edt-ama'.type | Should -Be 'http'
        $json.mcpServers.'edt-ama'.url | Should -Be 'http://localhost:32912/mcp'
        [IO.File]::ReadAllBytes($script:McpFile)[0] | Should -Be ([byte][char]'{')
        @(Get-ChildItem -LiteralPath $script:Dir -Force).Name | Should -Be @('.mcp.json')
    }

    It 'добавляет mcpServers в файл без этого ключа' {
        Write-TestMcp '{ "other": 1 }'
        Invoke-TestSync @{ Path = $script:Dir } 6>$null
        (Read-TestMcp).other | Should -Be 1
        (Read-TestMcp).mcpServers.'edt-retail'.url | Should -Be 'http://localhost:32911/mcp'
    }

    It 'берёт только области, чей worktree равен каталогу или лежит в нём' {
        $script:Endpoints = @(
            Get-TestEndpoint retail same ($script:Dir.ToUpper()) 32911
            Get-TestEndpoint amadeo sibling "$($script:Dir)2" 32912
            Get-TestEndpoint other nocode '' 32913
        )
        Invoke-TestSync @{ Path = "$($script:Dir)\" } 6>$null
        @((Read-TestMcp).mcpServers.PSObject.Properties.Name) | Should -Be @('edt-retail')
    }

    It 'относительный -Path и вызов без -Path считаются от текущего каталога PowerShell' {
        Push-Location -LiteralPath $script:Dir
        try {
            Invoke-TestSync 6>$null
            Test-Path -LiteralPath $script:McpFile | Should -BeTrue
            Remove-Item -LiteralPath $script:McpFile
            Invoke-TestSync @{ Path = '.' } 6>$null
            Test-Path -LiteralPath $script:McpFile | Should -BeTrue
        } finally { Pop-Location }
    }

    It 'нет подходящих областей - файл не создаётся' {
        $script:Endpoints = @()
        $out = Invoke-TestSync @{ Path = $script:Dir } 6>&1 | Out-String
        $out | Should -Match ([regex]::Escape($script:Dir))
        Test-Path -LiteralPath $script:McpFile | Should -BeFalse
    }

    It 'несуществующий каталог - ошибка' {
        { Invoke-TestSync @{ Path = (Join-Path $script:Dir 'нет') } } | Should -Throw '*Каталог не найден*'
    }

    It 'файл под git - отказ, файл не меняется (на диске: <OnDisk>)' -TestCases @(
        @{ OnDisk = $true }
        @{ OnDisk = $false }
    ) {
        param($OnDisk)
        $repo = (New-EdtWtTestRepo -Root $script:Dir -Name 'repo').RepoPath
        $file = Join-Path $repo '.mcp.json'
        [IO.File]::WriteAllText($file, '{"mcpServers":{}}', [Text.UTF8Encoding]::new($false))
        $out = & git -C $repo add .mcp.json 2>&1
        if ($LASTEXITCODE -ne 0) { throw "git add: $out" }
        if (-not $OnDisk) { Remove-Item -LiteralPath $file }
        $script:Endpoints = @(Get-TestEndpoint retail feature-a $repo 32911)
        { Invoke-TestSync @{ Path = $repo } 6>$null } | Should -Throw '*отслеживается git*'
        if ($OnDisk) { [IO.File]::ReadAllText($file) | Should -Be '{"mcpServers":{}}' }
        else { Test-Path -LiteralPath $file | Should -BeFalse }
    }

    It 'в git-репозитории неотслеживаемый .mcp.json записывается' {
        $repo = (New-EdtWtTestRepo -Root $script:Dir -Name 'repo').RepoPath
        $script:Endpoints = @(Get-TestEndpoint retail feature-a $repo 32911)
        $out = @(Invoke-TestSync @{ Path = $repo } 6>$null)
        $out.Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $repo '.mcp.json') | Should -BeTrue
    }

    It 'git не смог прочитать репозиторий (<Name>) - отказ с его сообщением, файл не меняется' -TestCases @(
        @{ Name = 'повреждён индекс'; Sub = ''; Break = 'index'; Expected = '*index*' }
        @{ Name = 'повреждён индекс, -Path - подкаталог'; Sub = 'sub'; Break = 'index'; Expected = '*index*' }
        @{ Name = '.git - файл с неверной ссылкой'; Sub = ''; Break = 'gitfile'; Expected = '*fatal*' }
    ) {
        param($Sub, $Break, $Expected)
        $repo = (New-EdtWtTestRepo -Root $script:Dir -Name 'repo').RepoPath
        $dir = if ($Sub) { (New-Item -ItemType Directory -Path (Join-Path $repo $Sub)).FullName } else { $repo }
        $file = Join-Path $dir '.mcp.json'
        [IO.File]::WriteAllText($file, '{"mcpServers":{}}', [Text.UTF8Encoding]::new($false))
        $out = & git -C $dir add .mcp.json 2>&1
        if ($LASTEXITCODE -ne 0) { throw "git add: $out" }
        if ($Break -eq 'index') {
            [IO.File]::WriteAllText((Join-Path $repo '.git\index'), 'garbage')
        } else {
            Remove-Item -LiteralPath (Join-Path $repo '.git') -Recurse -Force
            [IO.File]::WriteAllText((Join-Path $repo '.git'), "gitdir: ./missing`n")
        }
        $script:Endpoints = @(Get-TestEndpoint retail feature-a $dir 32911)
        $err = { Invoke-TestSync @{ Path = $dir } 6>$null } | Should -Throw -PassThru
        $err.Exception.Message | Should -BeLike $Expected
        $err.Exception.Message | Should -BeLike '*.mcp.json*не изменён*'
        [IO.File]::ReadAllText($file) | Should -BeExactly '{"mcpServers":{}}'
    }

    It 'git не запускается - отказ, даже если прошлый код возврата был <Stale>' -TestCases @(
        @{ Stale = 1 }
        @{ Stale = 128 }
    ) {
        param($Stale)
        $prevPath = $env:Path
        try {
            $env:Path = ''
            $global:LASTEXITCODE = $Stale
            { Invoke-TestSync @{ Path = $script:Dir } 6>$null } | Should -Throw '*git не запускается*'
        } finally {
            $env:Path = $prevPath
        }
        Test-Path -LiteralPath $script:McpFile | Should -BeFalse
    }

    It 'порт области (Running=<Running>) слушает чужой процесс - ошибка с областью и PID, ничего не пишется' -TestCases @(
        @{ Running = $false; Listening = $false }
        @{ Running = $true; Listening = $true }
    ) {
        param($Running, $Listening)
        $script:Endpoints = @(
            Get-TestEndpoint amadeo feature-c (Join-Path $script:Dir 'c') 32913
            Get-TestEndpoint retail feature-a $script:Dir 32911
        )
        $script:Endpoints[1].IsRunning = $Running
        $script:Endpoints[1].IsListening = $Listening
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner {
            [pscustomobject]@{ Listening = $Port -eq 32911; ProcessId = 5151; CommandLine = 'node.exe server.js'; IsOwner = $false }
        }
        Write-TestMcp '{}'
        { Invoke-TestSync @{ Path = $script:Dir } 6>$null } | Should -Throw '*32911*retail\feature-a*PID 5151*edt open -McpPort auto*'
        [IO.File]::ReadAllText($script:McpFile) | Should -BeExactly '{}'
        Should -Invoke Get-EdtWtPortOwner -ModuleName EdtWorktree -ParameterFilter { $Port -eq 32911 -and $WorkspaceDir -eq 'X:\ws\retail\feature-a' }
    }

    It 'порт слушает IDE самой области - адрес записывается' {
        Mock -ModuleName EdtWorktree Get-EdtWtPortOwner { [pscustomobject]@{ Listening = $true; ProcessId = 4242; CommandLine = ''; IsOwner = $true } }
        Invoke-TestSync @{ Path = $script:Dir } 6>$null
        (Read-TestMcp).mcpServers.'edt-retail'.url | Should -Be 'http://localhost:32911/mcp'
    }

    It 'две подходящие области с одним портом - ошибка с их именами, ничего не пишется' {
        $script:Endpoints = @(
            Get-TestEndpoint retail feature-a (Join-Path $script:Dir 'a') 32911
            Get-TestEndpoint amadeo feature-c (Join-Path $script:Dir 'c') 32911
        )
        { Invoke-TestSync @{ Path = $script:Dir } 6>$null } | Should -Throw '*32911*retail\feature-a, amadeo\feature-c*'
        Test-Path -LiteralPath $script:McpFile | Should -BeFalse
    }

    It '-As задаёт имя, когда подходит ровно одна область' {
        Invoke-TestSync @{ Path = $script:Dir; As = '1c-mcp-edt' } 6>$null
        @((Read-TestMcp).mcpServers.PSObject.Properties.Name) | Should -Be @('1c-mcp-edt')
    }

    It '-As - ошибка, когда областей <Count>; файл не трогается' -TestCases @(
        @{ Count = 0 }
        @{ Count = 2 }
    ) {
        param($Count)
        $script:Endpoints = @(for ($i = 0; $i -lt $Count; $i++) { Get-TestEndpoint retail "w$i" (Join-Path $script:Dir "w$i") (32911 + $i) })
        Write-TestMcp '{}'
        { Invoke-TestSync @{ Path = $script:Dir; As = '1c-mcp-edt' } 6>$null } | Should -Throw "*-As*найдено: $Count*"
        [IO.File]::ReadAllText($script:McpFile) | Should -Be '{}'
    }

    It 'без -As две области с одним именем сервера - ошибка с их именами, ничего не пишется' {
        $script:Endpoints = @(
            Get-TestEndpoint retail feature-a (Join-Path $script:Dir 'a') 32911
            Get-TestEndpoint amadeo feature-c (Join-Path $script:Dir 'c') 32913
            Get-TestEndpoint retail feature-b (Join-Path $script:Dir 'b') 32912
        )
        { Invoke-TestSync @{ Path = $script:Dir } 6>$null } | Should -Throw '*edt-retail*retail\feature-a, retail\feature-b*'
        Test-Path -LiteralPath $script:McpFile | Should -BeFalse
    }

    It 'повреждённый файл (<Name>) - ошибка, файл не трогается' -TestCases @(
        @{ Name = 'не JSON'; Text = '{ not json' }
        @{ Name = 'пустой'; Text = '' }
        @{ Name = 'пробелы'; Text = "  `n " }
        @{ Name = 'массив в корне'; Text = '[{"a":1}]' }
        @{ Name = 'строка в корне'; Text = '"abc"' }
        @{ Name = 'null в корне'; Text = 'null' }
        @{ Name = 'mcpServers - массив'; Text = '{"mcpServers":[]}' }
        @{ Name = 'mcpServers - null'; Text = '{"mcpServers":null}' }
        @{ Name = 'свой сервер - не объект'; Text = '{"mcpServers":{"edt-retail":"x"}}' }
    ) {
        param($Text)
        Write-TestMcp $Text
        { Invoke-TestSync @{ Path = $script:Dir } 6>$null } | Should -Throw '*повреждён*'
        [IO.File]::ReadAllText($script:McpFile) | Should -BeExactly $Text
    }

    It 'вложенность глубже предела JSON не обрезается: ошибка, файл не трогается' {
        $text = '{"deep":' + ('{"a":' * 110) + '1' + ('}' * 110) + '}'
        Write-TestMcp $text
        { Invoke-TestSync @{ Path = $script:Dir } 3>$null 6>$null } | Should -Throw
        [IO.File]::ReadAllText($script:McpFile) | Should -BeExactly $text
    }

    It 'строки с датами не переписываются' -Skip:(-not (Get-Command ConvertFrom-Json).Parameters.ContainsKey('DateKind')) {
        Write-TestMcp '{"since":"2025-01-02T03:04:05+03:00"}'
        Invoke-TestSync @{ Path = $script:Dir } 6>$null
        Get-Content -LiteralPath $script:McpFile -Raw | Should -Match ([regex]::Escape('"2025-01-02T03:04:05+03:00"'))
    }

    It '-WhatIf не создаёт и не меняет файл' {
        Invoke-TestSync @{ Path = $script:Dir; WhatIf = $true } 6>$null
        Test-Path -LiteralPath $script:McpFile | Should -BeFalse
        Write-TestMcp '{}'
        Invoke-TestSync @{ Path = $script:Dir; WhatIf = $true } 6>$null
        [IO.File]::ReadAllText($script:McpFile) | Should -Be '{}'
    }
}

Describe 'edt mcp и open -Wait через bin\edt.ps1 (дочерний процесс)' {
    BeforeAll {
        $script:CliRoot = Join-Path $script:TestCfg.Root 'cli'
        $script:CliWs = Join-Path $script:CliRoot 'ws'
        $repos = Join-Path $script:CliRoot 'repos'
        $repo = (New-EdtWtTestRepo -Root $repos -Name 'demo' -Projects @{ 'src/cf' = 'Configuration' }).RepoPath
        $script:CliWt = Join-Path $script:CliRoot 'wt\feature T1'
        $out = & git -C $repo worktree add -q -b feature/T-1 $script:CliWt 2>&1
        if ($LASTEXITCODE -ne 0) { throw "git worktree add: $out" }
        $cli = (New-Item -ItemType File -Force -Path (Join-Path $script:CliRoot '1cedtcli.exe')).FullName
        $script:CliConfig = @{
            version  = 3
            paths    = @{ repos_root = $repos; worktrees_root = (Join-Path $script:CliRoot 'wt'); workspaces_root = $script:CliWs }
            edt      = @{ cli_path = $cli }
            projects = @{ demo = @{ ref_branch = 'main'; cf_project = 'src/cf'; extensions = @() } }
        }
        $script:Bin = Join-Path (Get-EdtWtTestModuleRoot) 'bin\edt.ps1'
        $script:PrevEncoding = [Console]::OutputEncoding
        [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)

        function Write-CliConfig($Config) {
            [IO.File]::WriteAllText($env:EDT_CONFIG_PATH, ($Config | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($false))
        }
        # Stdout и stderr дочернего pwsh раздельно, как их видит агент.
        function Invoke-Cli([string]$File, [string[]]$CliArgs) {
            $errFile = Join-Path $script:CliRoot 'stderr.txt'
            $stdout = (& pwsh -NoProfile -File $File @CliArgs 2>$errFile | Out-String).Trim()
            $code = $LASTEXITCODE
            [pscustomobject]@{ Exit = $code; Out = $stdout; Err = "$(Get-Content -LiteralPath $errFile -Raw)" }
        }
    }

    AfterAll {
        [Console]::OutputEncoding = $script:PrevEncoding
        Remove-Item -LiteralPath $env:EDT_CONFIG_PATH -Force -ErrorAction SilentlyContinue
        Remove-Item -Path "$($env:EDT_CONFIG_PATH).v2.bak*" -Force -ErrorAction SilentlyContinue
    }

    BeforeEach {
        if (Test-Path -LiteralPath $script:CliWs) { Remove-Item -LiteralPath $script:CliWs -Recurse -Force }
        Remove-Item -LiteralPath (Join-Path $script:CliWt '.mcp.json') -Force -ErrorAction SilentlyContinue
        $script:Ws = Join-Path $script:CliWs 'demo\feature-T-1'
        New-Item -ItemType Directory -Force -Path (Join-Path $script:Ws '.metadata') | Out-Null
        & $script:Mod { param($w) Set-EdtWtMcpPort -WorkspaceDir $w -Port 32977 } $script:Ws
        Write-CliConfig $script:CliConfig
    }

    It 'mcp -Json: stdout - только JSON-массив' {
        $r = Invoke-Cli $script:Bin @('mcp', '-Json')
        $r.Exit | Should -Be 0
        $data = $r.Out | ConvertFrom-Json -NoEnumerate
        $data.Count | Should -Be 1
        $data[0].Project | Should -Be 'demo'
        $data[0].Worktree | Should -Be 'feature-T-1'
        $data[0].Branch | Should -Be 'feature/T-1'
        $data[0].WorkspaceDir | Should -Be $script:Ws
        $data[0].Port | Should -Be 32977
        $data[0].IsRunning | Should -BeFalse
        $data[0].IsListening | Should -BeFalse
        $data[0].Pid | Should -BeNullOrEmpty
    }

    It 'mcp --json без областей: stdout ровно []' {
        Remove-Item -LiteralPath $script:CliWs -Recurse -Force
        $r = Invoke-Cli $script:Bin @('mcp', '--json')
        $r.Exit | Should -Be 0
        $r.Out | Should -BeExactly '[]'
    }

    It 'mcp без -Json - таблица' {
        $r = Invoke-Cli $script:Bin @('mcp')
        $r.Exit | Should -Be 0
        $r.Out | Should -Match 'Worktree\s+Port\s+State'
        $r.Out | Should -Match 'feature-T-1\s+32977\s+closed'
    }

    It 'mcp sync -Path пишет .mcp.json; -As без подходящей области - код 2' {
        $r = Invoke-Cli $script:Bin @('mcp', 'sync', '-Path', $script:CliWt)
        $r.Exit | Should -Be 0
        $json = Get-Content -LiteralPath (Join-Path $script:CliWt '.mcp.json') -Raw | ConvertFrom-Json
        $json.mcpServers.'edt-demo'.url | Should -Be 'http://localhost:32977/mcp'

        $dry = Invoke-Cli $script:Bin @('mcp', 'sync', '--path', $script:CliRoot, '--as', 'x', '--what-if')
        $dry.Exit | Should -Be 0
        Test-Path -LiteralPath (Join-Path $script:CliRoot '.mcp.json') | Should -BeFalse
        $bad = Invoke-Cli $script:Bin @('mcp', 'sync', '--path', $script:Ws, '--as', 'x')
        $bad.Exit | Should -Be 2
        $bad.Err | Should -Match 'найдено: 0'
    }

    It 'ошибка вызова - код 2' {
        (Invoke-Cli $script:Bin @('mcp', '-Nope')).Exit | Should -Be 2
        (Invoke-Cli $script:Bin @('mcp', 'list', 'a', 'b')).Exit | Should -Be 2
    }

    It 'open -Wait: IDE закрылась до готовности - код 1' {
        # IDE подменяется в дочернем процессе: первый опрос видит её на области,
        # следующие - уже нет; порт никто не слушает.
        $fake = Join-Path $script:CliRoot 'fake-ide.ps1'
        [IO.File]::WriteAllText($fake, @'
param($Bin, $Workspace, $Worktree)
$global:FakeWorkspace = $Workspace
$global:Looks = 0
function global:Get-CimInstance {
    $global:Looks++
    if ($global:Looks -eq 1) {
        [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = 4242; CommandLine = "1cedt.exe -data `"$global:FakeWorkspace`"" }
    }
}
function global:Get-NetTCPConnection { }
Set-Location -LiteralPath $Worktree
& $Bin open -Wait -Timeout 30
exit $LASTEXITCODE
'@, [Text.UTF8Encoding]::new($true))
        $r = Invoke-Cli $fake @($script:Bin, $script:Ws, $script:CliWt)
        $r.Err | Should -Match 'IDE закрылась до готовности MCP на порту 32977'
        $r.Exit | Should -Be 1
    }
}
