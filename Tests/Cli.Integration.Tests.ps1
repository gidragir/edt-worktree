BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
    $script:Root = $script:TestCfg.Root
    $script:PrevMark = $env:EDTWT_TEST_MARK
    $env:EDTWT_TEST_MARK = Join-Path $script:Root 'mark.txt'
    Import-Module (Get-EdtWtTestModulePath) -Force -DisableNameChecking

    $script:Repos = Join-Path $script:Root 'repos'
    $script:Wts = Join-Path $script:Root 'wt'
    $script:Wss = Join-Path $script:Root 'ws'
    $r = New-EdtWtTestRepo -Root $script:Repos -Name 'demo' -Branch 'main' -WithRemote -Projects @{
        'src/cf' = 'Configuration'; 'src/cfe_a' = 'Extension'; 'src/cfe_b' = 'Extension'
    }
    $script:Repo = $r.RepoPath
    # Второй клон не зарегистрирован.
    $script:Loose = (New-EdtWtTestRepo -Root $script:Repos -Name 'loose' -Branch 'main' -Projects @{ 'src/cf' = 'Configuration' }).RepoPath

    $script:Seed = {
        InModuleScope EdtWorktree -Parameters @{ repos = $script:Repos; wts = $script:Wts; wss = $script:Wss } {
            param($repos, $wts, $wss)
            $c = Get-EdtWtConfig
            $c.paths.repos_root = $repos
            $c.paths.worktrees_root = $wts
            $c.paths.workspaces_root = $wss
            $c.projects.Clear()
            $def = [EdtProjectDef]::new()
            $def.name = 'demo'
            $def.ref_branch = 'main'
            $def.cf_project = 'src/cf'
            $def.extensions = [string[]]@('src/cfe_a')
            $c.projects['demo'] = $def
            Save-EdtWtConfig -Config $c | Out-Null
        }
    }
    & $script:Seed
}

AfterAll {
    $env:EDTWT_TEST_MARK = $script:PrevMark
    Exit-EdtWtTestConfig -State $script:TestCfg
}


Describe 'CLI bin/edt.ps1: коды возврата B6, --json и CI' -Tag 'Slow' {
    BeforeAll {
        $script:CliBin = Join-Path (Get-EdtWtTestModuleRoot) 'bin\edt.ps1'
        $script:CliTmp = Join-Path $script:Root 'cli_b6'
        New-Item -ItemType Directory -Force -Path $script:CliTmp | Out-Null
        $script:PrevConsoleEnc = [Console]::OutputEncoding
        [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)

        function Invoke-EdtCli {
            param(
                [Parameter(Mandatory)][string]$File,
                [string[]]$CliArgs = @(),
                [hashtable]$EnvOverrides = @{}
            )
            $errFile = Join-Path $script:CliTmp 'stderr.txt'
            $saved = @{}
            foreach ($k in $EnvOverrides.Keys) {
                $saved[$k] = [Environment]::GetEnvironmentVariable($k, 'Process')
                [Environment]::SetEnvironmentVariable($k, $EnvOverrides[$k], 'Process')
            }
            try {
                $stdout = (& pwsh -NoProfile -NonInteractive -File $File @CliArgs 2>$errFile | Out-String).Trim()
                $code = $LASTEXITCODE
                $stderr = (Test-Path -LiteralPath $errFile) ? ([IO.File]::ReadAllText($errFile).Trim()) : ''
                return [PSCustomObject]@{ Exit = $code; Out = $stdout; Err = $stderr }
            } finally {
                foreach ($k in $saved.Keys) {
                    [Environment]::SetEnvironmentVariable($k, $saved[$k], 'Process')
                }
            }
        }
    }

    AfterAll {
        [Console]::OutputEncoding = $script:PrevConsoleEnc
    }

    BeforeEach {
        & $script:Seed
    }

    It 'B6: коды возврата 0 (успех), 2 (EdtUsageException), 1 (runtime error и битый конфиг); ошибки в stderr' {
        $ok = Invoke-EdtCli -File $script:CliBin -CliArgs @('status', '--json')
        $ok.Exit | Should -Be 0
        $ok.Out | Should -BeExactly '[]'

        $badCmd = Invoke-EdtCli -File $script:CliBin -CliArgs @('unknown-cmd')
        $badCmd.Exit | Should -Be 2
        $badCmd.Out | Should -BeNullOrEmpty
        $badCmd.Err | Should -Not -BeNullOrEmpty

        $badFlag = Invoke-EdtCli -File $script:CliBin -CliArgs @('status', '-NoSuchFlag')
        $badFlag.Exit | Should -Be 2
        $badFlag.Out | Should -BeNullOrEmpty
        $badFlag.Err | Should -Not -BeNullOrEmpty

        # Битый конфиг - ошибка выполнения (1), не ошибка вызова (2).
        $corruptCfg = Join-Path $script:CliTmp 'corrupt_config.json'
        [IO.File]::WriteAllText($corruptCfg, '{ broken json', [Text.UTF8Encoding]::new($false))
        $corrupt = Invoke-EdtCli -File $script:CliBin -CliArgs @('status', '--json') -EnvOverrides @{ EDT_CONFIG_PATH = $corruptCfg }
        $corrupt.Exit | Should -Be 1
        $corrupt.Out | Should -BeNullOrEmpty
        $corrupt.Err | Should -Not -BeNullOrEmpty
    }

    It 'B6: отсутствие модуля даёт код 1, а не 2' {
        $isolated = Join-Path $script:CliTmp 'no_mod\bin'
        New-Item -ItemType Directory -Force -Path $isolated | Out-Null
        $binCopy = Join-Path $isolated 'edt.ps1'
        Copy-Item -LiteralPath $script:CliBin -Destination $binCopy -Force

        $errFile = Join-Path $script:CliTmp 'nomod_stderr.txt'
        $cmd = "`$env:PSModulePath = '$isolated'; & '$binCopy' status"
        $stdout = (& pwsh -NoProfile -Command $cmd 2>$errFile | Out-String).Trim()
        $code = $LASTEXITCODE
        $stderr = ([IO.File]::ReadAllText($errFile)).Trim()

        $code | Should -Be 1
        $stdout | Should -BeNullOrEmpty
        $stderr | Should -Not -BeNullOrEmpty
    }

    It 'B6: код 2 возвращается строго по типу [EdtUsageException] (включая подкласс), не по тексту' {
        $stubRoot = Join-Path $script:CliTmp 'stub_mod'
        $stubBin = Join-Path $stubRoot 'bin'
        New-Item -ItemType Directory -Force -Path $stubBin | Out-Null
        $binCopy = Join-Path $stubBin 'edt.ps1'
        Copy-Item -LiteralPath $script:CliBin -Destination $binCopy -Force

        $manifest = @"
@{
    RootModule = 'EdtWorktree.psm1'
    ModuleVersion = '5.0.0'
    GUID = '11111111-1111-1111-1111-111111111111'
    FunctionsToExport = @('Invoke-EdtCommand')
}
"@
        $psm = @"
class EdtUsageException : System.Exception {
    EdtUsageException([string]`$m) : base(`$m) {}
}
class MySubUsageException : EdtUsageException {
    MySubUsageException([string]`$m) : base(`$m) {}
}
class EdtGitException : System.Exception {
    EdtGitException([string]`$m) : base(`$m) {}
}
class EdtLockException : System.Exception {
    EdtLockException([string]`$m) : base(`$m) {}
}
class EdtProcessException : System.Exception {
    EdtProcessException([string]`$m) : base(`$m) {}
}
function Resolve-EdtWtWrapperArgs {
    param([string]`$Command, [string[]]`$Arguments)
    [PSCustomObject]@{
        Command = `$Command
        IsPassthrough = `$false
        IsJson = `$false
        IsHelp = `$false
        Tokens = @(`$Command) + @(`$Arguments)
        InvokeCommand = `$Command
        InvokeArguments = @(`$Arguments)
    }
}
function Invoke-EdtCommand {
    param([string]`$Command, [string[]]`$Arguments)
    switch (`$Command) {
        'usage'         { throw [EdtUsageException]::new('plain english usage error') }
        'usage-sub'     { throw [MySubUsageException]::new('subclass usage error') }
        'git'           { throw [EdtGitException]::new('Использование: Неизвестный ключ') }
        'lock'          { throw [EdtLockException]::new('Использование: Неизвестный ключ') }
        'proc'          { throw [EdtProcessException]::new('Использование: Неизвестный ключ') }
        'russian-other' { throw [System.InvalidOperationException]::new('Использование: Неизвестный ключ') }
        default         { Write-Output 'ok' }
    }
}
Export-ModuleMember -Function Invoke-EdtCommand
"@
        [IO.File]::WriteAllText((Join-Path $stubRoot 'EdtWorktree.psd1'), $manifest, [Text.UTF8Encoding]::new($true))
        [IO.File]::WriteAllText((Join-Path $stubRoot 'EdtWorktree.psm1'), $psm, [Text.UTF8Encoding]::new($true))

        $cases = @(
            @{ Cmd = 'ok'; Expected = 0 }
            @{ Cmd = 'usage'; Expected = 2 }
            @{ Cmd = 'usage-sub'; Expected = 2 }
            @{ Cmd = 'git'; Expected = 1 }
            @{ Cmd = 'lock'; Expected = 1 }
            @{ Cmd = 'proc'; Expected = 1 }
            @{ Cmd = 'russian-other'; Expected = 1 }
        )
        foreach ($c in $cases) {
            $r = Invoke-EdtCli -File $binCopy -CliArgs @($c.Cmd)
            $r.Exit | Should -Be $c.Expected -Because $c.Cmd
            if ($c.Expected -ne 0) {
                $r.Out | Should -BeNullOrEmpty -Because "$($c.Cmd) stdout must be empty on error"
                $r.Err | Should -Not -BeNullOrEmpty -Because "$($c.Cmd) stderr must have error"
            }
        }
    }

    It '--json работает для всех 5 read-команд и при любой позиции флага' {
        $cases = @(
            @{ Args = @('status', '--json'); Kind = 'array' }
            @{ Args = @('status', 'demo', '--json'); Kind = 'array' }
            @{ Args = @('status', '--json', 'demo'); Kind = 'array' }
            @{ Args = @('--json', 'status'); Kind = 'array' }
            @{ Args = @('-Json', 'status', 'demo'); Kind = 'array' }
            @{ Args = @('mcp', '--json'); Kind = 'array' }
            @{ Args = @('--json', 'mcp'); Kind = 'array' }
            @{ Args = @('project', 'list', '--json'); Kind = 'array' }
            @{ Args = @('--json', 'project', 'list'); Kind = 'array' }
            @{ Args = @('config', '--json'); Kind = 'object' }
            @{ Args = @('--json', 'config'); Kind = 'object' }
        )
        foreach ($c in $cases) {
            $r = Invoke-EdtCli -File $script:CliBin -CliArgs $c.Args
            $r.Exit | Should -Be 0 -Because ($c.Args -join ' ')
            { $null = ConvertFrom-Json -InputObject $r.Out -ErrorAction Stop } | Should -Not -Throw -Because "$($c.Args -join ' '): $($r.Out)"
            if ($c.Kind -eq 'array') {
                $r.Out.StartsWith('[') | Should -BeTrue -Because "$($c.Args -join ' '): $($r.Out)"
            } else {
                $r.Out.StartsWith('{') | Should -BeTrue -Because "$($c.Args -join ' '): $($r.Out)"
            }
        }
    }

    It 'doctor --json и --json doctor: валидный JSON на stdout и код 1 при Fail' {
        # Повреждённый конфиг гарантирует статус Fail и код 1 независимо от машины.
        $corruptCfg = Join-Path $script:CliTmp 'doctor_corrupt.json'
        [IO.File]::WriteAllText($corruptCfg, '{ broken json', [Text.UTF8Encoding]::new($false))
        foreach ($cmdArgs in @(@('doctor', '--json'), @('--json', 'doctor'))) {
            $r = Invoke-EdtCli -File $script:CliBin -CliArgs $cmdArgs -EnvOverrides @{ EDT_CONFIG_PATH = $corruptCfg }
            $r.Exit | Should -Be 1 -Because ($cmdArgs -join ' ')
            $parsed = @(ConvertFrom-Json -InputObject $r.Out)
            $parsed.Count | Should -BeGreaterThan 0
            @($parsed | Where-Object { $_.Status -eq 'Fail' }).Count | Should -BeGreaterThan 0
        }
    }

    It 'CI=true: подтверждаемое действие без -Yes завершается с кодом 1 и ошибкой в stderr' {
        $wtDir = Join-Path $script:Wts 'demo\feature-ci-test'
        if (-not (Test-Path -LiteralPath $wtDir)) {
            & git -C $script:Repo worktree add -q -b feature/ci-test $wtDir 2>$null
        }
        try {
            $r = Invoke-EdtCli -File $script:CliBin -CliArgs @('remove', 'demo', 'ci-test') -EnvOverrides @{ CI = 'true' }
            $r.Exit | Should -Be 1
            $r.Err | Should -Not -BeNullOrEmpty
        } finally {
            if (Test-Path -LiteralPath $wtDir) {
                & git -C $script:Repo worktree remove --force $wtDir 2>$null
            }
            & git -C $script:Repo branch -D feature/ci-test 2>$null
        }
    }

    It 'Write-EdtWtUi -Json направляет сообщение в stderr и не засоряет stdout' {
        $modPath = Get-EdtWtTestModulePath
        $errFile = Join-Path $script:CliTmp 'ui_stderr.txt'
        $cmd = "Import-Module '$modPath' -Force -DisableNameChecking; & (Get-Module EdtWorktree) { Write-EdtWtUi -Message 'ui-progress' -Json }"
        $stdout = (& pwsh -NoProfile -Command $cmd 2>$errFile | Out-String).Trim()
        $stderr = ([IO.File]::ReadAllText($errFile)).Trim()
        $stdout | Should -BeNullOrEmpty
        $stderr | Should -BeExactly 'ui-progress'
    }
}
