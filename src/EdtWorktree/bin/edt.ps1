#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Тонкая точка входа edt для любых оболочек.

.DESCRIPTION
    Загружает модуль EdtWorktree и передаёт управление Invoke-EdtCommand.
    Не дублирует списки подкоманд. Коды возврата определяются типом исключения:
    0 - успех, 1 - ошибка выполнения (или ошибки в отчёте doctor), 2 - ошибка вызова ([EdtUsageException]).
#>
# Намеренно без [CmdletBinding()] и param(): все аргументы (-Json, --json, -h,
# неизвестные ключи) приходят в $args без вмешательства биндера PowerShell.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Безопасное включение UTF-8 без вывода лишних байт в stdout (важно для --json).
try {
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    [Console]::OutputEncoding = $utf8NoBom
    $OutputEncoding = $utf8NoBom
} catch {
    # В ограниченном/перенаправленном терминале смена кодировки может быть недоступна.
    $null = $_
}

$EXIT_OK = 0
$EXIT_FAILURE = 1
$EXIT_USAGE = 2

try {
    $adjacent = Join-Path $PSScriptRoot '..\EdtWorktree.psd1'
    if (Test-Path -LiteralPath $adjacent) {
        Import-Module $adjacent -Force -DisableNameChecking
    } else {
        $foundModule = Get-Module -ListAvailable -Name EdtWorktree | Select-Object -First 1
        if (-not $foundModule) {
            [Console]::Error.WriteLine('Модуль EdtWorktree не найден рядом с bin/ и в PSModulePath.')
            exit $EXIT_FAILURE
        }
        Import-Module $foundModule -Force -DisableNameChecking
    }
} catch {
    [Console]::Error.WriteLine("Не удалось загрузить модуль EdtWorktree: $($_.Exception.Message)")
    exit $EXIT_FAILURE
}

try {
    $rawTokens = [string[]]@($args | ForEach-Object { [string]$_ })
    if ($rawTokens.Count -eq 0) {
        $rawTokens = [string[]]@('help')
    }
    $effectiveCommand = $rawTokens[0]
    [string[]]$effectiveArgs = if ($rawTokens.Count -gt 1) {
        [string[]]@($rawTokens[1..($rawTokens.Count - 1)])
    } else {
        [string[]]@()
    }

    $wrapper = & (Get-Module EdtWorktree) {
        param($c, $a)
        Resolve-EdtWtWrapperArgs -Command $c -Arguments $a
    } $effectiveCommand $effectiveArgs

    $params = @{ Command = $wrapper.InvokeCommand }
    $invokeArgs = [string[]]@($wrapper.InvokeArguments | Where-Object { $null -ne $_ -and $_ -ne '' })
    if ($invokeArgs.Count -gt 0) { $params['Arguments'] = $invokeArgs }

    $isDoctor = $wrapper.Command -ieq 'doctor'
    $isVr = [bool]$wrapper.IsPassthrough
    $isJsonFlag = [bool]$wrapper.IsJson

    if ($isDoctor) {
        $output = @(Invoke-EdtCommand @params)
        foreach ($line in $output) {
            Write-Output $line
        }

        $hasFail = $false
        if ($isJsonFlag) {
            $jsonText = ($output -join [Environment]::NewLine).Trim()
            if ($jsonText) {
                $parsed = ConvertFrom-Json -InputObject $jsonText -ErrorAction SilentlyContinue
                if ($null -ne $parsed) {
                    $hasFail = @($parsed | Where-Object {
                            $st = $_.PSObject.Properties['Status']
                            $null -ne $st -and ([string]$st.Value).ToLowerInvariant() -in @('fail', 'error', '2')
                        }).Count -gt 0
                }
            }
        } else {
            $hasFail = @($output | Where-Object { $_ -is [string] -and $_.StartsWith('[FAIL]') }).Count -gt 0
        }
        if ($hasFail) {
            exit $EXIT_FAILURE
        }
        exit $EXIT_OK
    }

    Invoke-EdtCommand @params
    if ($isVr -and $LASTEXITCODE) {
        exit $LASTEXITCODE
    }
    exit $EXIT_OK
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    $mod = Get-Module EdtWorktree
    $isUsage = $false
    if ($null -ne $mod) {
        $isUsage = [bool](& $mod {
                param($ex)
                $ex -is [EdtUsageException]
            } $_.Exception)
    }
    if ($isUsage) {
        exit $EXIT_USAGE
    }
    exit $EXIT_FAILURE
}
