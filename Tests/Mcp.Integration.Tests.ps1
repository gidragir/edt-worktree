BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
    Import-Module (Get-EdtWtTestModulePath) -Force
    $script:Mod = Get-Module EdtWorktree
}

AfterAll {
    Exit-EdtWtTestConfig -State $script:TestCfg
}

Describe 'Get-EdtWtPortOwner' -Tag 'Slow' {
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

Describe 'Test-EdtWtMcpEndpoint' -Tag 'Slow' {
    BeforeAll {
        function Get-FreeLoopbackPort {
            $l = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
            $l.Start()
            try { $l.LocalEndpoint.Port } finally { $l.Stop() }
        }

        # Поддельный сервер MCP в отдельном runspace; останавливается отменой токена и Abort() listener.
        function Enter-FakeMcp {
            param([hashtable]$Options = @{})
            $port = Get-FreeLoopbackPort
            $listener = [Net.HttpListener]::new()
            $listener.Prefixes.Add("http://127.0.0.1:$port/")
            $listener.Start()
            $cts = [Threading.CancellationTokenSource]::new()
            $log = [Collections.ArrayList]::Synchronized([Collections.ArrayList]::new())
            $ps = [powershell]::Create()
            $null = $ps.AddScript({
                    param($listener, $log, $opt, $token)
                    while ($listener.IsListening -and -not $token.IsCancellationRequested) {
                        try {
                            $task = $listener.GetContextAsync()
                            $task.Wait($token)
                            $c = $task.GetAwaiter().GetResult()
                        } catch {
                            break
                        }
                        try {
                            $reader = [IO.StreamReader]::new($c.Request.InputStream)
                            try { $body = $reader.ReadToEnd() } finally { $reader.Dispose() }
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
                        } catch {
                            break
                        }
                    }
                }).AddArgument($listener).AddArgument($log).AddArgument($Options).AddArgument($cts.Token)
            [pscustomobject]@{ Port = $port; Log = $log; Listener = $listener; Cts = $cts; PowerShell = $ps; Async = $ps.BeginInvoke() }
        }

        function Exit-FakeMcp($Server) {
            try { $Server.Cts.Cancel() } catch { $null = $_ }
            try { $Server.Listener.Abort() } catch { $null = $_ }
            if ($Server.Async.AsyncWaitHandle.WaitOne(5000)) {
                try { $Server.PowerShell.Dispose() } catch { $null = $_ }
            } else {
                try { $null = $Server.PowerShell.BeginStop($null, $null) } catch { $null = $_ }
            }
            try { $Server.Cts.Dispose() } catch { $null = $_ }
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

Describe 'Wait-EdtWtMcpReady' -Tag 'Slow' {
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


Describe 'edt mcp и open -Wait через bin\edt.ps1 (дочерний процесс)' -Tag 'Slow' {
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
            $stdout = (& pwsh -NoProfile -NonInteractive -File $File @CliArgs 2>$errFile | Out-String).Trim()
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
