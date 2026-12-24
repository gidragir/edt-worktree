function Test-EdtWtMcpEndpoint {
    <#
      Опрос сервера EDT-MCP на 127.0.0.1:Port: initialize, затем list_projects.
      State: ready - все открытые EDT-проекты готовы; loading - ещё нет;
      unknown - сервер не ответил как ожидалось (причина в Error). Не бросает
      исключений. TimeoutSec действует на каждый запрос.
    #>
    [CmdletBinding()]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)][int]$Port,
        [int]$TimeoutSec = 5
    )

    # Свойство объекта из JSON; $null, если объекта или свойства нет.
    $get = {
        param($Object, [string]$Name)
        if ($Object -is [pscustomobject] -and $Object.PSObject.Properties[$Name]) { $Object.PSObject.Properties[$Name].Value }
    }

    $url = "http://127.0.0.1:$Port/mcp"
    $client = $null
    $session = @{ Id = $null }   # заполняется ответом сервера внутри $invoke

    # POST одного JSON-RPC сообщения в текущей сессии.
    $send = {
        param([hashtable]$Message)

        $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Post, $url)
        $null = $request.Headers.TryAddWithoutValidation('Accept', 'application/json, text/event-stream')
        if ($session.Id) { $null = $request.Headers.TryAddWithoutValidation('Mcp-Session-Id', $session.Id) }
        $json = $Message | ConvertTo-Json -Depth 5 -Compress
        $request.Content = [System.Net.Http.StringContent]::new($json, [Text.Encoding]::UTF8, 'application/json')

        $client.SendAsync($request).GetAwaiter().GetResult()
    }

    # Запрос; возвращает result ответа (простой JSON или SSE).
    $invoke = {
        param([int]$Id, [string]$Method, [hashtable]$Params)

        $response = & $send @{ jsonrpc = '2.0'; id = $Id; method = $Method; params = $Params }
        if (-not $response.IsSuccessStatusCode) { throw "HTTP $([int]$response.StatusCode) на $Method" }
        $header = $null
        if ($response.Headers.TryGetValues('Mcp-Session-Id', [ref]$header)) {
            $session.Id = @($header)[0]
        }

        $body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $messages = if ($response.Content.Headers.ContentType.MediaType -eq 'text/event-stream') {
            # События разделены пустой строкой; до ответа могут идти уведомления.
            foreach ($sseEvent in ($body -split '\r?\n\r?\n')) {
                $data = @($sseEvent -split '\r?\n' | Where-Object { $_.StartsWith('data:') } | ForEach-Object { $_.Substring(5).TrimStart() })
                if ($data) { ($data -join "`n") | ConvertFrom-Json }
            }
        } else {
            $body | ConvertFrom-Json
        }

        $message = $messages | Where-Object { (& $get $_ 'id') -eq $Id } | Select-Object -First 1
        if (-not $message) { throw "Нет ответа на $Method" }
        $rpcError = & $get $message 'error'
        if ($rpcError) { throw "Ошибка на ${Method}: $(& $get $rpcError 'message')" }
        return (& $get $message 'result')
    }

    try {
        $client = [System.Net.Http.HttpClient]::new()
        $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSec)

        $null = & $invoke 1 'initialize' @{
            protocolVersion = '2024-11-05'
            capabilities    = @{}
            clientInfo      = @{ name = 'EdtWorktree'; version = '1.0' }
        }
        # По протоколу MCP клиент подтверждает инициализацию; ответ не нужен.
        try {
            $null = & $send @{ jsonrpc = '2.0'; method = 'notifications/initialized' }
        } catch {
            Write-Verbose "notifications/initialized не отправлено: $($_.Exception.Message)"
        }
        $result = & $invoke 2 'tools/call' @{ name = 'list_projects'; arguments = @{ format = 'json' } }

        $text = & $get (& $get $result 'content' | Select-Object -First 1) 'text'
        if ((& $get $result 'isError') -eq $true) { throw "list_projects: $text" }

        # Список - в structuredContent; иначе JSON в content[0].text или прямо в result.
        $payload = & $get $result 'structuredContent'
        if (-not ($payload -and $payload.PSObject.Properties['projects'])) {
            $payload = if ($text -and $text.TrimStart().StartsWith('{')) { $text | ConvertFrom-Json } else { $result }
        }
        if (-not ($payload -and $payload.PSObject.Properties['projects'])) { throw 'В ответе list_projects нет списка проектов' }

        $all = @($payload.projects | Where-Object { $_ })
        $counted = @($all | Where-Object { (& $get $_ 'open') -ne $false -and (& $get $_ 'edtProject') -ne $false })
        $notReady = @($counted | Where-Object { (& $get $_ 'state') -ne 'ready' })

        return [pscustomobject]@{
            State    = if ($counted.Count -gt 0 -and $notReady.Count -eq 0) { 'ready' } else { 'loading' }
            Projects = [pscustomobject[]]@($all | ForEach-Object {
                    [pscustomobject]@{ Name = [string](& $get $_ 'name'); State = [string](& $get $_ 'state') }
                })
            Error    = ''
        }
    } catch {
        return [pscustomobject]@{
            State    = 'unknown'
            Projects = [pscustomobject[]]@()
            Error    = $_.Exception.GetBaseException().Message
        }
    } finally {
        if ($client) {
            # Опрос повторяется: сессию закрываем, чтобы они не копились на сервере.
            if ($session.Id) {
                try {
                    $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Delete, $url)
                    $null = $request.Headers.TryAddWithoutValidation('Mcp-Session-Id', $session.Id)
                    $null = $client.SendAsync($request).GetAwaiter().GetResult()
                } catch {
                    Write-Verbose "Сессия MCP не закрыта: $($_.Exception.Message)"
                }
            }
            $client.Dispose()
        }
    }
}
