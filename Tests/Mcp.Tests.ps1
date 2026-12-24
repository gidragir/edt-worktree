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

        function Write-TestPort($Ws, $Port) { & $script:Mod { param($w, $p) Set-EdtWtMcpPort -WorkspaceDir $w -Port $p } $Ws $Port }
        function Get-TestPort($Ws) { & $script:Mod { param($w) Get-EdtWtMcpPort -WorkspaceDir $w } $Ws }
        function Get-TestPrefsPath($Ws) { Join-Path $Ws '.metadata\.plugins\org.eclipse.core.runtime\.settings\com.ditrix.edt.mcp.server.prefs' }
    }

    AfterAll {
        Remove-Item -LiteralPath $env:EDT_CONFIG_PATH -Force -ErrorAction SilentlyContinue
    }

    BeforeEach {
        if (Test-Path -LiteralPath $script:WsRoot) { Remove-Item -LiteralPath $script:WsRoot -Recurse -Force }
        $projRoot = Join-Path $script:WsRoot 'proj'
        $script:Ws = Join-Path $projRoot 'feature-a'
        New-Item -ItemType Directory -Force -Path $script:Ws, (Join-Path $projRoot '_reference') | Out-Null
        $script:OpenCtx = [pscustomobject]@{
            ProjectId      = 'proj'
            WorktreeId     = 'feature-a'
            WorktreePath   = Join-Path $script:TestCfg.Root 'wt'
            ProjectWsRoot  = $projRoot
            WorkspaceDir   = $script:Ws
            ReferenceWsDir = Join-Path $projRoot '_reference'
            Extensions     = [string[]]@()
        }
        $script:PortAtCopy = 'не вызывался'
        $script:PortAtGui = 'не вызывался'

        Mock -ModuleName EdtWorktree Get-EdtWtContext { $script:OpenCtx }
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses { }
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
        { Invoke-EdtWorktreeOpen -McpPort $Value 6>$null } | Should -Throw '*1024*65535*'
        Should -Invoke Initialize-EdtWtWorkspace -ModuleName EdtWorktree -Exactly 0
    }

    It '-Refresh читает порт до удаления области и возвращает его после Copy-EdtWtPreferences' {
        Write-TestPort $script:Ws 32950
        Invoke-EdtWorktreeOpen -Refresh 6>$null
        $script:PortAtCopy | Should -BeNullOrEmpty
        $script:PortAtGui | Should -Be 32950
        Get-TestPort $script:Ws | Should -Be 32950
    }

    It 'без -McpPort и без прежнего порта файл настроек MCP не создаётся и не меняется' {
        Invoke-EdtWorktreeOpen 6>$null
        $prefs = Get-TestPrefsPath $script:Ws
        Test-Path -LiteralPath $prefs | Should -BeFalse

        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $prefs) | Out-Null
        [IO.File]::WriteAllText($prefs, "z=1`na=2`n", [Text.Encoding]::Latin1)
        Invoke-EdtWorktreeOpen 6>$null
        [IO.File]::ReadAllText($prefs, [Text.Encoding]::Latin1) | Should -Be "z=1`na=2`n"
        Should -Invoke Start-EdtWtGui -ModuleName EdtWorktree -Exactly 2
    }

    It '-McpPort auto оставляет уже заданный порт' {
        Write-TestPort $script:Ws 32950
        Invoke-EdtWorktreeOpen -McpPort AUTO 6>$null
        Get-TestPort $script:Ws | Should -Be 32950
    }

    It '-McpPort auto берёт свободный порт из mcp.port_range, минуя порты других областей' {
        Write-TestPort (Join-Path $script:WsRoot 'other\ws') 18500
        Invoke-EdtWorktreeOpen -McpPort auto 6>$null
        $script:PortAtGui | Should -BeGreaterThan 18500
        $script:PortAtGui | Should -BeLessOrEqual 18540
    }

    It 'явный -McpPort записывается после настроек IDE и до запуска' {
        Write-TestPort $script:Ws 32940
        Invoke-EdtWorktreeOpen -McpPort 32950 6>$null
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
        { Invoke-EdtWorktreeOpen -McpPort $McpPort 6>$null } | Should -Throw '*4242*'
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
        Invoke-EdtWorktreeOpen -McpPort $McpPort 6>$null
        [IO.File]::ReadAllText($prefs, [Text.Encoding]::Latin1) | Should -Be $text
    }

    It '-NoGui -McpPort записывает порт и не запускает IDE' {
        Invoke-EdtWorktreeOpen -NoGui -McpPort 32950 6>$null
        Get-TestPort $script:Ws | Should -Be 32950
        Should -Invoke Start-EdtWtGui -ModuleName EdtWorktree -Exactly 0
    }

    It '-McpPort <McpPort> -WhatIf показывает порт и ничего не пишет' -TestCases @(
        @{ McpPort = 'auto'; Expected = '185\d\d' }
        @{ McpPort = '32950'; Expected = '32950' }
    ) {
        param($McpPort, $Expected)
        $out = Invoke-EdtWorktreeOpen -McpPort $McpPort -WhatIf 6>&1 | Out-String
        $out | Should -Match "MCP порт \(будет записан\): $Expected"
        @(Get-ChildItem -LiteralPath $script:Ws -Recurse -Force).Count | Should -Be 0
    }

    It 'если область не создана без -WhatIf, порт не выбирается и не пишется' {
        Remove-Item -LiteralPath $script:Ws -Recurse -Force
        Mock -ModuleName EdtWorktree Initialize-EdtWtWorkspace { $false }
        $out = Invoke-EdtWorktreeOpen -McpPort 32950 6>&1 | Out-String
        $out | Should -Not -Match 'MCP порт'
        Test-Path -LiteralPath $script:Ws | Should -BeFalse
    }

    It '-WhatIf без перемен не обещает запись уже заданного порта' {
        Write-TestPort $script:Ws 32950
        $out = Invoke-EdtWorktreeOpen -McpPort auto -WhatIf 6>&1 | Out-String
        $out | Should -Match 'MCP порт \(уже записан\): 32950'
        $out | Should -Not -Match 'будет записан'
    }

    It '-McpPort auto меняет порт, записанный и в другой области, на свободный' {
        Write-TestPort $script:Ws 32950
        Write-TestPort (Join-Path $script:WsRoot 'other\feature-b') 32950
        Invoke-EdtWorktreeOpen -McpPort auto 6>$null
        $script:PortAtGui | Should -BeGreaterOrEqual 18500
        $script:PortAtGui | Should -BeLessOrEqual 18540
        Get-TestPort (Join-Path $script:WsRoot 'other\feature-b') | Should -Be 32950
    }

    It '-McpPort auto при совпадении портов и открытой IDE - ошибка, порт не меняется' {
        Write-TestPort $script:Ws 32950
        Write-TestPort (Join-Path $script:WsRoot 'other\feature-b') 32950
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses { [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = 4242 } }
        { Invoke-EdtWorktreeOpen -McpPort auto 6>$null } | Should -Throw '*4242*'
        Get-TestPort $script:Ws | Should -Be 32950
        Should -Invoke Initialize-EdtWtWorkspace -ModuleName EdtWorktree -Exactly 0
    }

    It '-McpPort auto -WhatIf при совпадении портов показывает новый порт и не пишет его' {
        Write-TestPort $script:Ws 32950
        Write-TestPort (Join-Path $script:WsRoot 'other\feature-b') 32950
        $out = Invoke-EdtWorktreeOpen -McpPort auto -WhatIf 6>&1 | Out-String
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
        Invoke-EdtWorktreeOpen @OpenArgs 6>$null
        $script:PortAtGui | Should -Be 32941
    }

    It 'IDE открылась во время подготовки - порт не пишется, ошибка (<Name>)' -TestCases @(
        @{ Name = 'явный порт'; OpenArgs = @{ McpPort = '32950' }; Left = 32940 }
        @{ Name = 'auto, порт занят другой областью'; OpenArgs = @{ McpPort = 'auto' }; Left = 32940 }
        @{ Name = '-Refresh'; OpenArgs = @{ Refresh = $true }; Left = $null }
    ) {
        Write-TestPort $script:Ws 32940
        Write-TestPort (Join-Path $script:WsRoot 'other\feature-b') 32940
        $script:IdeStarted = $false
        Mock -ModuleName EdtWorktree Copy-EdtWtPreferences { $script:IdeStarted = $true }
        Mock -ModuleName EdtWorktree Get-EdtWtWorkspaceProcesses {
            if ($script:IdeStarted) { [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = 4242 } }
        }
        { Invoke-EdtWorktreeOpen @OpenArgs 6>$null } | Should -Throw '*4242*'
        Get-TestPort $script:Ws | Should -Be $Left
        Should -Invoke Start-EdtWtGui -ModuleName EdtWorktree -Exactly 0
    }

    It '-Refresh с явным -McpPort записывает новый порт, а не прежний' {
        Write-TestPort $script:Ws 32940
        Invoke-EdtWorktreeOpen -Refresh -McpPort 32950 6>$null
        $script:PortAtCopy | Should -BeNullOrEmpty
        $script:PortAtGui | Should -Be 32950
    }

    It '-Refresh возвращает прежний порт, даже если свой порт записан в эталоне (<Name>)' -TestCases @(
        @{ Name = 'auto'; OpenArgs = @{ McpPort = 'auto' } }
        @{ Name = 'без -McpPort'; OpenArgs = @{} }
    ) {
        Write-TestPort $script:Ws 32950
        Write-TestPort $script:OpenCtx.ReferenceWsDir 32930
        Mock -ModuleName EdtWorktree Initialize-EdtWtWorkspace { Write-TestPort $script:Ws 32930; $true }
        Invoke-EdtWorktreeOpen -Refresh @OpenArgs 6>$null
        $script:PortAtGui | Should -Be 32950
    }

    It '-Refresh -WhatIf показывает прежний порт как будущую запись и ничего не меняет' {
        Write-TestPort $script:Ws 32950
        Mock -ModuleName EdtWorktree Initialize-EdtWtWorkspace { $true }
        $prefs = Get-TestPrefsPath $script:Ws
        $before = [IO.File]::ReadAllBytes($prefs)
        $out = Invoke-EdtWorktreeOpen -Refresh -WhatIf 6>&1 | Out-String
        $out | Should -Match 'MCP порт \(будет записан\): 32950'
        [IO.File]::ReadAllBytes($prefs) | Should -Be $before
    }

    It 'явный порт другой области - предупреждение с её именем, порт всё равно пишется' {
        Write-TestPort (Join-Path $script:WsRoot 'other\feature-b') 32950
        Invoke-EdtWorktreeOpen -McpPort 32950 -WarningVariable warn -WarningAction SilentlyContinue 6>$null
        "$warn" | Should -BeLike '*32950*other\feature-b*'
        Get-TestPort $script:Ws | Should -Be 32950

        # Собственный порт области дублем не считается.
        Remove-Item -LiteralPath (Join-Path $script:WsRoot 'other') -Recurse -Force
        Invoke-EdtWorktreeOpen -McpPort 32950 -WarningVariable warn2 -WarningAction SilentlyContinue 6>$null
        @($warn2).Count | Should -Be 0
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

            Invoke-EdtWorktreeOpen -McpPort 32950 6>$null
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
        $script:OpenCtx = [pscustomobject]@{
            ProjectId      = 'proj'
            WorktreeId     = 'feature-a'
            WorktreePath   = Join-Path $script:TestCfg.Root 'wt'
            ProjectWsRoot  = $projRoot
            WorkspaceDir   = Join-Path $projRoot 'feature-a'
            ReferenceWsDir = Join-Path $projRoot '_reference'
            Extensions     = [string[]]@()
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
        Mock -ModuleName EdtWorktree Repair-EdtWtWorkspaceLocations { }
        Mock -ModuleName EdtWorktree Copy-EdtWtPreferences { }
        Mock -ModuleName EdtWorktree Start-EdtWtGui { }

        $out = Invoke-EdtWorktreeOpen -McpPort $McpPort -WhatIf 6>&1 | Out-String
        $out | Should -Match "MCP порт \(будет записан\): $Expected"
        # Шаги над несуществующей областью не выполнялись.
        $out | Should -Not -Match 'Расширения:'
        @(Get-ChildItem -LiteralPath $script:WsRoot -Recurse -Force).FullName |
            Should -Be @($script:OpenCtx.ProjectWsRoot, $script:OpenCtx.ReferenceWsDir)
        Should -Invoke Start-EdtWtGui -ModuleName EdtWorktree -Exactly 0
    }
}
