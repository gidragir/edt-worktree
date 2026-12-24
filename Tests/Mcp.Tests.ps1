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
            Find-EdtWtFreeMcpPort -WorkspacesRoot $r -PortRange '18100-18105' -ProbeScript { param($p) $true }
        } $root
        $port | Should -Be 18102

        $portExcl = & $script:Mod {
            param($r, $ex)
            Find-EdtWtFreeMcpPort -WorkspacesRoot $r -PortRange '18100-18105' -ExcludeWorkspace $ex -ProbeScript { param($p) $true }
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
        { & $script:Mod { param($r) Find-EdtWtFreeMcpPort -WorkspacesRoot $r -PortRange '18300-18300' -ProbeScript { param($p) $true } } $root } | Should -Throw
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
                    $p = Find-EdtWtFreeMcpPort -WorkspacesRoot $r -PortRange $rng -ExcludeWorkspace $w -ProbeScript { param($x) $true }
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
