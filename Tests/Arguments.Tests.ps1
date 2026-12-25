BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
    Import-Module (Get-EdtWtTestModulePath) -Force
}

AfterAll {
    Exit-EdtWtTestConfig -State $script:TestCfg
}

Describe 'Resolve-EdtWtCommandDef' {
    It 'разрешает однословные команды и сохраняет оставшиеся токены' {
        InModuleScope EdtWorktree {
            $r = Resolve-EdtWtCommandDef -Tokens @('open', 'test-proj', 'TASK-123', '-Refresh')
            $r | Should -Not -BeNullOrEmpty
            $r.Command.Name | Should -Be 'open'
            $r.Remaining | Should -Be @('test-proj', 'TASK-123', '-Refresh')
        }
    }

    It 'разрешает вложенные подкоманды и алиасы (config show -> config get)' {
        InModuleScope EdtWorktree {
            $r1 = Resolve-EdtWtCommandDef -Tokens @('project', 'add', 'demo', '-Extensions', 'all')
            $r1.Command.Name | Should -Be 'project add'
            $r1.Remaining | Should -Be @('demo', '-Extensions', 'all')

            $r2 = Resolve-EdtWtCommandDef -Tokens @('mcp', 'sync', '-Path', 'D:\x')
            $r2.Command.Name | Should -Be 'mcp sync'
            $r2.Remaining | Should -Be @('-Path', 'D:\x')

            $r3 = Resolve-EdtWtCommandDef -Tokens @('config', 'show', '--json')
            $r3.Command.Name | Should -Be 'config get'
            $r3.Remaining | Should -Be @('--json')
        }
    }

    It 'возвращает $null для пустого ввода и неизвестной команды' {
        InModuleScope EdtWorktree {
            Resolve-EdtWtCommandDef -Tokens @() | Should -BeNullOrEmpty
            Resolve-EdtWtCommandDef -Tokens @('unknown-cmd', 'arg') | Should -BeNullOrEmpty
        }
    }
}

Describe 'Split-EdtWtCommandArgs' {
    It 'отделяет проект и ветку от ключей' {
        InModuleScope EdtWorktree {
            $cmd = (Resolve-EdtWtCommandDef -Tokens @('open')).Command
            $r = Split-EdtWtCommandArgs -CommandDef $cmd -Tokens @('test-proj', 'TASK-123', '-Refresh')
            $r.Positional | Should -Be @('test-proj', 'TASK-123')
            $r.Parameters['Refresh'] | Should -BeTrue
        }
    }

    It 'не теряет значение ключа: -RefBranch develop остаётся при ключе' {
        InModuleScope EdtWorktree {
            $cmd = (Resolve-EdtWtCommandDef -Tokens @('project', 'add')).Command
            $r = Split-EdtWtCommandArgs -CommandDef $cmd -Tokens @('proj', '-RefBranch', 'develop')
            $r.Positional | Should -Be @('proj')
            $r.Parameters['RefBranch'] | Should -Be 'develop'
        }
    }

    It 'разбирает позиционный список расширений для add и -Extensions для project add' {
        InModuleScope EdtWorktree {
            $addCmd = (Resolve-EdtWtCommandDef -Tokens @('add')).Command
            $r1 = Split-EdtWtCommandArgs -CommandDef $addCmd -Tokens @('cfe_a,cfe_b', '--no-gui')
            $r1.Positional | Should -Be @('cfe_a', 'cfe_b')
            $r1.Parameters['NoGui'] | Should -BeTrue

            $projAddCmd = (Resolve-EdtWtCommandDef -Tokens @('project', 'add')).Command
            $r2 = Split-EdtWtCommandArgs -CommandDef $projAddCmd -Tokens @('demo', '-Extensions', 'cfe,cfe_mp')
            $r2.Positional | Should -Be @('demo')
            $r2.Parameters['Extensions'] | Should -Be @('cfe', 'cfe_mp')
        }
    }

    It '-CfProject и корни setup принимают значения' {
        InModuleScope EdtWorktree {
            $setCmd = (Resolve-EdtWtCommandDef -Tokens @('project', 'set')).Command
            $r1 = Split-EdtWtCommandArgs -CommandDef $setCmd -Tokens @('demo', '-CfProject', 'src/cf', '-RefBranch', 'develop')
            $r1.Positional | Should -Be @('demo')
            $r1.Parameters['CfProject'] | Should -Be 'src/cf'
            $r1.Parameters['RefBranch'] | Should -Be 'develop'

            $setupCmd = (Resolve-EdtWtCommandDef -Tokens @('setup')).Command
            $r2 = Split-EdtWtCommandArgs -CommandDef $setupCmd -Tokens @('-ReposRoot', 'D:\git', '-WorktreesRoot', 'D:\wt', '-WorkspacesRoot', 'D:\ws', '-NoProjects')
            $r2.Parameters['ReposRoot'] | Should -Be 'D:\git'
            $r2.Parameters['WorktreesRoot'] | Should -Be 'D:\wt'
            $r2.Parameters['WorkspacesRoot'] | Should -Be 'D:\ws'
            $r2.Parameters['NoProjects'] | Should -BeTrue
        }
    }

    It 'понимает nushell-написание ключей и форму --ключ=значение' {
        InModuleScope EdtWorktree {
            $setupCmd = (Resolve-EdtWtCommandDef -Tokens @('setup')).Command
            $r1 = Split-EdtWtCommandArgs -CommandDef $setupCmd -Tokens @(
                '--no-projects', '--what-if', '--yes',
                '--repos-root', 'a', '--worktrees-root=b', '--workspaces-root', 'c'
            )
            $r1.Parameters['NoProjects'] | Should -BeTrue
            $r1.Parameters['WhatIf'] | Should -BeTrue
            $r1.Parameters['Yes'] | Should -BeTrue
            $r1.Parameters['ReposRoot'] | Should -Be 'a'
            $r1.Parameters['WorktreesRoot'] | Should -Be 'b'
            $r1.Parameters['WorkspacesRoot'] | Should -Be 'c'

            $openCmd = (Resolve-EdtWtCommandDef -Tokens @('open')).Command
            $r2 = Split-EdtWtCommandArgs -CommandDef $openCmd -Tokens @('--no-gui', '--refresh', '--dry-run')
            $r2.Parameters['NoGui'] | Should -BeTrue
            $r2.Parameters['Refresh'] | Should -BeTrue
            $r2.Parameters['WhatIf'] | Should -BeTrue
        }
    }

    It 'ключи MCP в обоих стилях' {
        InModuleScope EdtWorktree {
            $openCmd = (Resolve-EdtWtCommandDef -Tokens @('open')).Command
            foreach ($items in @(
                    , @('-McpPort', 'auto', '-Wait', '-Timeout', '5')
                    , @('--mcp-port', 'auto', '--wait', '--timeout', '5')
                )) {
                $r = Split-EdtWtCommandArgs -CommandDef $openCmd -Tokens $items
                $r.Parameters['Wait'] | Should -BeTrue
                $r.Parameters['McpPort'] | Should -Be 'auto'
                $r.Parameters['Timeout'] | Should -Be '5'
                @($r.Positional).Count | Should -Be 0
            }

            $syncCmd = (Resolve-EdtWtCommandDef -Tokens @('mcp', 'sync')).Command
            foreach ($items in @(
                    , @('-Path', 'D:\x y', '-As', 'n')
                    , @('--path', 'D:\x y', '--as', 'n')
                )) {
                $r = Split-EdtWtCommandArgs -CommandDef $syncCmd -Tokens $items
                $r.Parameters['Path'] | Should -Be 'D:\x y'
                $r.Parameters['As'] | Should -Be 'n'
            }

            $statusCmd = (Resolve-EdtWtCommandDef -Tokens @('status')).Command
            (Split-EdtWtCommandArgs -CommandDef $statusCmd -Tokens @('--json')).Json | Should -BeTrue
            (Split-EdtWtCommandArgs -CommandDef $statusCmd -Tokens @('-Json')).Json | Should -BeTrue
        }
    }

    It 'project ext сохраняет правки +имя/-имя как позиционные, оставляя ключи флагами' {
        InModuleScope EdtWorktree {
            $extCmd = (Resolve-EdtWtCommandDef -Tokens @('project', 'ext')).Command
            $r = Split-EdtWtCommandArgs -CommandDef $extCmd -Tokens @('demo', '-Yes', '+cfe_b', '-cfe_a', '--dry-run')
            $r.Positional | Should -Be @('demo', '+cfe_b', '-cfe_a')
            $r.Parameters['Yes'] | Should -BeTrue
            $r.Parameters['WhatIf'] | Should -BeTrue
        }
    }

    It 'vr пропускает все аргументы без разбора (Passthrough)' {
        InModuleScope EdtWorktree {
            $vrCmd = (Resolve-EdtWtCommandDef -Tokens @('vr')).Command
            $r = Split-EdtWtCommandArgs -CommandDef $vrCmd -Tokens @('-Full', 'cf', 'load', '--custom', 'val')
            $r.Positional | Should -Be @('-Full', 'cf', 'load', '--custom', 'val')
            $r.Parameters.Count | Should -Be 0
        }
    }

    It 'ключи прежних версий отвергаются как неизвестные' {
        InModuleScope EdtWorktree {
            $openCmd = (Resolve-EdtWtCommandDef -Tokens @('open')).Command
            foreach ($old in '-Force', '-Validate', '-MaxHeap', '-GuiMaxHeap') {
                { Split-EdtWtCommandArgs -CommandDef $openCmd -Tokens @($old, '12g') } | Should -Throw -ExpectedMessage '*Неизвестный ключ*'
            }
        }
    }

    It 'сообщает о неизвестном ключе и требует значение для Value-ключа' {
        InModuleScope EdtWorktree {
            $projCmd = (Resolve-EdtWtCommandDef -Tokens @('project', 'add')).Command
            { Split-EdtWtCommandArgs -CommandDef $projCmd -Tokens @('-Unknown') } | Should -Throw -ExpectedMessage '*Неизвестный ключ*'
            { Split-EdtWtCommandArgs -CommandDef $projCmd -Tokens @('-RefBranch') } | Should -Throw -ExpectedMessage '*требует значения*'
            { Split-EdtWtCommandArgs -CommandDef $projCmd -Tokens @('-RefBranch', '-Yes') } | Should -Throw -ExpectedMessage '*требует значения*'
        }
    }

    It 'выдерживает пустой ввод' {
        InModuleScope EdtWorktree {
            $openCmd = (Resolve-EdtWtCommandDef -Tokens @('open')).Command
            $r = Split-EdtWtCommandArgs -CommandDef $openCmd -Tokens @()
            @($r.Positional).Count | Should -Be 0
            $r.Parameters.Count | Should -Be 0
        }
    }
}

Describe 'Resolve-EdtWtWrapperArgs' {
    It 'определяет имя команды, режим JSON, справку и passthrough' {
        InModuleScope EdtWorktree {
            $r1 = Resolve-EdtWtWrapperArgs -Command 'mcp' -Arguments @('list', 'demo', '--json')
            $r1.Command | Should -Be 'mcp list'
            $r1.IsJson | Should -BeTrue
            $r1.IsHelp | Should -BeFalse
            $r1.IsPassthrough | Should -BeFalse

            $r2 = Resolve-EdtWtWrapperArgs -Command 'open' -Arguments @('demo', 'T-1', '--json')
            $r2.Command | Should -Be 'open'
            $r2.IsJson | Should -BeFalse

            $r3 = Resolve-EdtWtWrapperArgs -Command 'vr' -Arguments @('run', '--json', '--help')
            $r3.Command | Should -Be 'vr'
            $r3.IsPassthrough | Should -BeTrue
            $r3.IsJson | Should -BeFalse
            $r3.IsHelp | Should -BeFalse

            $r4 = Resolve-EdtWtWrapperArgs -Command 'status' -Arguments @('-h')
            $r4.IsHelp | Should -BeTrue

            $r5 = Resolve-EdtWtWrapperArgs -Command 'h' -Arguments @()
            $r5.Command | Should -Be 'help'

            $r6 = Resolve-EdtWtWrapperArgs -Command '--help' -Arguments @()
            $r6.IsHelp | Should -BeTrue
        }
    }

    It 'переносит ведущий --json / -Json после команды для JSON-команд' {
        InModuleScope EdtWorktree {
            $cases = @(
                @{ Cmd = '--json'; Args = @('status'); ExpectedCmd = 'status'; InvokeCmd = 'status'; InvokeArgs = @('--json') }
                @{ Cmd = '-Json'; Args = @('status', 'demo'); ExpectedCmd = 'status'; InvokeCmd = 'status'; InvokeArgs = @('demo', '-Json') }
                @{ Cmd = '--json'; Args = @('doctor'); ExpectedCmd = 'doctor'; InvokeCmd = 'doctor'; InvokeArgs = @('--json') }
                @{ Cmd = '--json'; Args = @('project', 'list'); ExpectedCmd = 'project list'; InvokeCmd = 'project'; InvokeArgs = @('list', '--json') }
                @{ Cmd = '--json'; Args = @('config'); ExpectedCmd = 'config'; InvokeCmd = 'config'; InvokeArgs = @('--json') }
                @{ Cmd = '--json'; Args = @('mcp'); ExpectedCmd = 'mcp'; InvokeCmd = 'mcp'; InvokeArgs = @('--json') }
            )
            foreach ($c in $cases) {
                $r = Resolve-EdtWtWrapperArgs -Command $c.Cmd -Arguments $c.Args
                $r.Command | Should -Be $c.ExpectedCmd -Because "$($c.Cmd) $($c.Args -join ' ')"
                $r.IsJson | Should -BeTrue -Because "$($c.Cmd) $($c.Args -join ' ')"
                $r.InvokeCommand | Should -Be $c.InvokeCmd
                $r.InvokeArguments | Should -Be $c.InvokeArgs
            }
        }
    }

    It 'не переносит ведущий --json для команд без поддержки JSON и без команды' {
        InModuleScope EdtWorktree {
            $r1 = Resolve-EdtWtWrapperArgs -Command '--json' -Arguments @('open', 'demo', 'T-1')
            $r1.IsJson | Should -BeFalse
            $r1.InvokeCommand | Should -Be '--json'

            $r2 = Resolve-EdtWtWrapperArgs -Command '--json' -Arguments @('vr', 'run')
            $r2.IsJson | Should -BeFalse
            $r2.InvokeCommand | Should -Be '--json'

            $r3 = Resolve-EdtWtWrapperArgs -Command '--json' -Arguments @()
            $r3.IsJson | Should -BeFalse
            $r3.InvokeCommand | Should -Be '--json'

            $r4 = Resolve-EdtWtWrapperArgs -Command '--json=true' -Arguments @('status')
            $r4.IsJson | Should -BeFalse
            $r4.InvokeCommand | Should -Be '--json=true'
        }
    }

    It 'status принимает --json до и после позиционного имени проекта' {
        InModuleScope EdtWorktree {
            $statusCmd = (Resolve-EdtWtCommandDef -Tokens @('status')).Command
            $r1 = Split-EdtWtCommandArgs -CommandDef $statusCmd -Tokens @('--json', 'demo')
            $r1.Json | Should -BeTrue
            $r1.Positional | Should -Be @('demo')

            $r2 = Split-EdtWtCommandArgs -CommandDef $statusCmd -Tokens @('demo', '--json')
            $r2.Json | Should -BeTrue
            $r2.Positional | Should -Be @('demo')
        }
    }
}

Describe 'Write-EdtWtUi и Write-EdtWtOutput (JSON-контракт)' {
    It 'Write-EdtWtOutput возвращает ровно [] для пустых списочных команд в режиме -Json' {
        InModuleScope EdtWorktree {
            foreach ($cmd in @('status', 'mcp', 'mcp list', 'project', 'project list', 'doctor')) {
                (Write-EdtWtOutput -Data @() -Json -CommandName $cmd) | Should -BeExactly '[]' -Because $cmd
                (Write-EdtWtOutput -Data $null -Json -CommandName $cmd) | Should -BeExactly '[]' -Because "$cmd (null)"
            }
        }
    }

    It 'Write-EdtWtOutput сохраняет массив для одного элемента и сериализует enum как строки до глубины 6' {
        InModuleScope EdtWorktree {
            $item = [EdtDoctorItem]::new()
            $item.Name = 'check'
            $item.Status = [EdtDoctorStatus]::Fail
            $item.Detail = 'broken'
            $json = Write-EdtWtOutput -Data @($item) -Json -CommandName 'doctor'
            $parsed = ConvertFrom-Json -InputObject $json -NoEnumerate
            $parsed.Count | Should -Be 1
            $parsed[0].Status | Should -BeExactly 'Fail'

            $deep = @{ a = @{ b = @{ c = @{ d = @{ e = 'leaf' } } } } }
            $deepJson = Write-EdtWtOutput -Data $deep -Json -CommandName 'config'
            $deepParsed = ConvertFrom-Json -InputObject $deepJson
            $deepParsed.a.b.c.d.e | Should -BeExactly 'leaf'
        }
    }

    It 'Write-EdtWtUi не пишет в stdout в режиме -Json' {
        InModuleScope EdtWorktree {
            $out = @(Write-EdtWtUi -Message 'progress' -Json)
            $out.Count | Should -Be 0
        }
    }
}
