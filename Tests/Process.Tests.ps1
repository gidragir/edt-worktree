BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
    $script:ModulePath = Get-EdtWtTestModulePath
    Import-Module $script:ModulePath -Force
    $script:m = Get-Module EdtWorktree
}

AfterAll {
    Exit-EdtWtTestConfig -State $script:TestCfg
}

Describe 'Get-EdtWtDataArgument' {
    It 'разбирает -data в кавычках и без' -ForEach @(
        @{ C = '"C:\EDT\1cedt.exe" -data "D:\ws\p\feature-T-1" -vmargs -Xmx8g'; E = 'D:\ws\p\feature-T-1' },
        @{ C = '1cedtcli.exe -data D:\ws\p\x -timeout 7200'; E = 'D:\ws\p\x' },
        @{ C = '"C:\Program Files\EDT\1cedt.exe" -data "D:\ws\с пробелом\x"'; E = 'D:\ws\с пробелом\x' }
    ) {
        & $m { param($c) Get-EdtWtDataArgument -CommandLine $c } $C | Should -Be $E
    }

    It 'возвращает $null, если -data нет' {
        & $m { Get-EdtWtDataArgument -CommandLine 'java.exe -jar x.jar' } | Should -BeNullOrEmpty
    }
}

Describe 'Get-EdtWtWorkspaceProcesses' {
    It 'feature-T-1 не захватывает процесс feature-T-10' {
        Mock -ModuleName EdtWorktree Get-CimInstance {
            [pscustomobject]@{ Name = '1cedt.exe'; ProcessId = 1; CommandLine = '1cedt.exe -data "D:\ws\p\feature-T-10"' }
        }
        @(& $m { Get-EdtWtWorkspaceProcesses -WorkspaceDir 'D:\ws\p\feature-T-1' }).Count | Should -Be 0
        @(& $m { Get-EdtWtWorkspaceProcesses -WorkspaceDir 'd:\WS\p\feature-T-10\' }).Count | Should -Be 1
    }
}

Describe 'Invoke-EdtWtCli' {
    It 'большой stderr не вешает Invoke-EdtWtCli' {
        $root = New-EdtWtTestRoot
        try {
            $cli = Join-Path $root 'fakecli.cmd'
            $body = @(
                '@echo off'
                'for /L %%i in (1,1,5000) do echo error line %%i xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx 1>&2'
                'for /L %%i in (1,1,10) do echo out line %%i'
                'exit /b 0'
            )
            Set-Content -LiteralPath $cli -Value $body -Encoding ASCII
            $ws = Join-Path $root 'ws'

            $mod = $script:ModulePath
            $cfgRoot = $script:TestCfg.Root
            $job = Start-ThreadJob -ScriptBlock {
                $env:EDT_CONFIG_PATH = Join-Path $using:cfgRoot 'config.json'
                $env:EDT_LEGACY_CONFIG_PATH = Join-Path $using:cfgRoot 'legacy-projects.json'
                Import-Module $using:mod -Force
                $ctx = [pscustomobject]@{ EdtCliPath = $using:cli; JvmArgs = '-Xmx2g'; TimeoutSec = 60 }
                & (Get-Module EdtWorktree) {
                    param($c, $w) Invoke-EdtWtCli -Context $c -WorkspaceDir $w -Commands @('version') -MaxHeap '2g'
                } $ctx $using:ws
                'finished'
            }
            try {
                $done = $job | Wait-Job -Timeout 60
                $done | Should -Not -BeNullOrEmpty
                ($job | Receive-Job) | Should -Contain 'finished'
            } finally {
                # Зависший поток не останавливаем (Stop-Job блокируется на нативном чтении).
                if ($job.State -eq 'Completed') { $job | Remove-Job -Force -ErrorAction SilentlyContinue }
            }
        } finally {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'сбой без вывода: в ошибке код, время работы и пометка о пустом выводе' {
        $root = New-EdtWtTestRoot
        try {
            $cli = Join-Path $root 'fakecli.cmd'
            Set-Content -LiteralPath $cli -Value @('@echo off', 'exit /b 14') -Encoding ASCII
            $ctx = [pscustomobject]@{ EdtCliPath = $cli; JvmArgs = '-Xmx2g'; TimeoutSec = 60 }
            $out = & {
                try {
                    & (Get-Module EdtWorktree) {
                        param($c, $w) Invoke-EdtWtCli -Context $c -WorkspaceDir $w -Commands @('version') -MaxHeap '2g'
                    } $ctx (Join-Path $root 'ws') 6>&1
                } catch { $_.Exception.Message }
            } | Out-String
            $out | Should -Match 'ExitCode 14'
            $out | Should -Match 'через \d+ с'
            $out | Should -Match 'вывод пуст'
        } finally {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'JDK из Resolve-EdtWtGuiJvm первая в PATH и в JAVA_HOME процесса 1cedtcli' {
        # 1cedtcli не принимает -vm, а лончер без него берёт первый javaw из PATH
        # (шим mise, Oracle java8path) или Java 8 из реестра.
        $root = New-EdtWtTestRoot
        try {
            $cli = Join-Path $root 'fakecli.cmd'
            Set-Content -LiteralPath $cli -Value @('@echo off', 'echo PATH=%PATH%', 'echo JH=%JAVA_HOME%') -Encoding ASCII
            $jdk = Join-Path $root 'jdk 17'
            Mock -ModuleName EdtWorktree Resolve-EdtWtGuiJvm { [pscustomobject]@{ Path = "$jdk\bin\server\jvm.dll"; Reason = 'scan' } }.GetNewClosure()
            $ctx = [pscustomobject]@{ EdtCliPath = $cli; JvmArgs = '-Xmx2g'; TimeoutSec = 60 }
            $out = & (Get-Module EdtWorktree) {
                param($c, $w) Invoke-EdtWtCli -Context $c -WorkspaceDir $w -Commands @('version') -MaxHeap '2g'
            } $ctx (Join-Path $root 'ws') 6>&1 | Out-String
            $out | Should -Match ([regex]::Escape("PATH=$jdk\bin;"))
            $out | Should -Match ([regex]::Escape("JH=$jdk"))
            $env:PATH | Should -Not -Match ([regex]::Escape("$jdk\bin"))
        } finally {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'безвредные строки парсера при import сворачиваются в одну пометку' {
        # import печатает "[Fatal Error] :1:1: Premature end of file." на каждый .settings\*.prefs проекта.
        $root = New-EdtWtTestRoot
        try {
            $cli = Join-Path $root 'fakecli.cmd'
            Set-Content -LiteralPath $cli -Value @(
                '@echo off'
                'echo [Fatal Error] :1:1: Premature end of file.'
                'echo [Fatal Error] :1:1: Premature end of file.'
                'echo [Fatal Error] :1:1: Premature end of file.'
                'echo real output'
            ) -Encoding ASCII
            $ctx = [pscustomobject]@{ EdtCliPath = $cli; JvmArgs = '-Xmx2g'; TimeoutSec = 60 }
            $out = & (Get-Module EdtWorktree) {
                param($c, $w) Invoke-EdtWtCli -Context $c -WorkspaceDir $w -Commands @('version') -MaxHeap '2g'
            } $ctx (Join-Path $root 'ws') 6>&1 | Out-String
            $out | Should -Not -Match 'Premature end of file'
            $out | Should -Match 'real output'
            $out | Should -Match 'prefs.*: 3'
        } finally {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Confirm-EdtWtCloseProcess (B7, B9)' {
    It 'возвращает $true без опроса и остановки, если процессов нет' {
        $script:StopCalled = $false
        $res = @(& $m {
            Confirm-EdtWtCloseProcess `
                -WorkspaceDir 'D:\ws\p\x' `
                -GetProcesses { @() } `
                -StopProcesses { $script:StopCalled = $true; 99 } `
                -Reason 'для теста'
        })
        $res.Count | Should -Be 1
        $res[0] | Should -BeOfType [bool]
        $res[0] | Should -BeTrue
        $script:StopCalled | Should -BeFalse
    }

    It 'в неинтерактивном режиме без -Yes бросает исключение и не останавливает процесс' {
        $script:StopCalled = $false
        {
            & $m {
                Confirm-EdtWtCloseProcess `
                    -WorkspaceDir 'D:\ws\p\x' `
                    -GetProcesses { @([pscustomobject]@{ ProcessId = 1234 }) } `
                    -StopProcesses { $script:StopCalled = $true; 1 } `
                    -Reason 'для теста'
            }
        } | Should -Throw '*-Yes*'
        $script:StopCalled | Should -BeFalse
    }

    It 'при -Yes останавливает процесс, ждёт завершения и не пропускает счётчик в поток' {
        $state = @{ Checks = 0; StopCalls = 0 }
        $getProc = {
            $state.Checks++
            if ($state.Checks -lt 3) { return @([pscustomobject]@{ ProcessId = 1234 }) }
            return @()
        }.GetNewClosure()
        $stopProc = {
            $state.StopCalls++
            return 42
        }.GetNewClosure()
        $res = @(& $m {
            param($g, $s)
            Confirm-EdtWtCloseProcess `
                -WorkspaceDir 'D:\ws\p\x' `
                -GetProcesses $g `
                -StopProcesses $s `
                -Reason 'для теста' `
                -Yes `
                -TimeoutSec 2 `
                -PollIntervalMs 50
        } $getProc $stopProc)
        $res.Count | Should -Be 1
        $res[0] | Should -BeOfType [bool]
        $res[0] | Should -BeTrue
        $state.StopCalls | Should -Be 1
        $state.Checks | Should -BeGreaterOrEqual 3
    }

    It 'если процесс не завершился за таймаут — бросает EdtProcessException' {
        $err = $null
        try {
            & $m {
                Confirm-EdtWtCloseProcess `
                    -WorkspaceDir 'D:\ws\p\x' `
                    -GetProcesses { @([pscustomobject]@{ ProcessId = 7777 }) } `
                    -StopProcesses { 1 } `
                    -Reason 'для теста' `
                    -Yes `
                    -TimeoutSec 1 `
                    -PollIntervalMs 50
            }
        } catch {
            $err = $_
        }
        $err | Should -Not -BeNullOrEmpty
        $err.Exception.GetType().Name | Should -Be 'EdtProcessException'
        $err.Exception.Message | Should -Match '7777'
    }

    It 'при -DryRun возвращает $true без остановки и без подтверждения' {
        $script:StopCalled = $false
        $res = @(& $m {
            Confirm-EdtWtCloseProcess `
                -WorkspaceDir 'D:\ws\p\x' `
                -GetProcesses { @([pscustomobject]@{ ProcessId = 5555 }) } `
                -StopProcesses { $script:StopCalled = $true; 1 } `
                -Reason 'для теста' `
                -DryRun
        })
        $res.Count | Should -Be 1
        $res[0] | Should -BeTrue
        $script:StopCalled | Should -BeFalse
    }

    It 'в интерактивном режиме при отказе возвращает $false и не останавливает процесс' {
        InModuleScope EdtWorktree {
            $script:StopCalled = $false
            Mock Test-EdtWtInteractive { $true }
            Mock Read-EdtWtAnswer { 'n' }
            $res = @(Confirm-EdtWtCloseProcess `
                -WorkspaceDir 'D:\ws\p\x' `
                -GetProcesses { @([pscustomobject]@{ ProcessId = 8888 }) } `
                -StopProcesses { $script:StopCalled = $true; 1 } `
                -Reason 'для теста')
            $res.Count | Should -Be 1
            $res[0] | Should -BeFalse
            $script:StopCalled | Should -BeFalse
        }
    }
}

Describe 'Invoke-EdtWorktreeOpen -Refresh и Invoke-EdtWorktreeAdd: единое закрытие EDT (B7, B9)' {
    BeforeEach {
        $script:Ws = Join-Path ([System.IO.Path]::GetTempPath()) ('edtclose_' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:Ws -Force | Out-Null
    }
    AfterEach {
        if (Test-Path -LiteralPath $script:Ws) { Remove-Item -LiteralPath $script:Ws -Recurse -Force }
    }

    It 'Invoke-EdtWorktreeOpen -Refresh использует Confirm-EdtWtCloseProcess и не пропускает лишнее в поток' {
        InModuleScope EdtWorktree -Parameters @{ Ws = $script:Ws } {
            param($Ws)
            $script:OpenCtx = [EdtContext]@{
                ProjectName  = 'p'
                WorktreeName = 'w'
                WorktreePath = $Ws
                WorkspaceDir = $Ws
                ReferenceDir = $Ws
                Extensions   = @()
                Config       = [EdtConfig]::new()
            }
            Mock Get-EdtWtConfig { [EdtConfig]::new() }
            Mock Get-EdtWtContext { $script:OpenCtx }
            Mock Get-EdtWtMcpPort { $null }
            Mock Confirm-EdtWtCloseProcess { $true }
            Mock Initialize-EdtWtWorkspace { $false }

            $out = @(Invoke-EdtWorktreeOpen -Refresh -NoGui -Yes -Confirm:$false 6>$null)

            $out.Count | Should -Be 0
            Should -Invoke Confirm-EdtWtCloseProcess -Times 1 -Exactly
        }
    }

    It 'Invoke-EdtWorktreeAdd использует Confirm-EdtWtCloseProcess и не пропускает лишнее в поток' {
        InModuleScope EdtWorktree -Parameters @{ Ws = $script:Ws } {
            param($Ws)
            $script:AddCtx = [EdtContext]@{
                ProjectName  = 'p'
                WorktreeName = 'w'
                WorktreePath = $Ws
                WorkspaceDir = $Ws
                ReferenceDir = $Ws
                Extensions   = @()
                Config       = [EdtConfig]::new()
            }
            Mock Get-EdtWtContext { $script:AddCtx }
            Mock Find-EdtWtEdtProjects { @() }
            Mock Resolve-EdtWtExtensionRef { 'cfe_a' }
            Mock Get-EdtWtImportTargets { [pscustomobject]@{ Targets = @('C:\x\cfe_a') } }
            Mock Get-EdtWtWorkspaceProcesses { @([pscustomobject]@{ ProcessId = 1 }) }
            Mock Confirm-EdtWtCloseProcess { $true }
            Mock Repair-EdtWtWorkspaceLocations { }
            Mock Invoke-EdtWtCli { }
            Mock Start-EdtWtGui { }

            $out = @(Invoke-EdtWorktreeAdd cfe_a -Yes -Confirm:$false 6>$null)

            $out.Count | Should -Be 0
            Should -Invoke Confirm-EdtWtCloseProcess -Times 1 -Exactly
            Should -Invoke Start-EdtWtGui -Times 1 -Exactly
        }
    }
}
