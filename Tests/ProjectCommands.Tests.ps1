BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
    $script:Root = $script:TestCfg.Root
    $script:cfg = $script:TestCfg.Path
    $script:ReposRoot = Join-Path $script:Root 'repos'
    New-Item -ItemType Directory -Path $script:ReposRoot -Force | Out-Null
    Import-Module (Get-EdtWtTestModulePath) -Force -DisableNameChecking

    $r = New-EdtWtTestRepo -Root $script:ReposRoot -Name 'p' -Projects @{ 'src/cf' = 'Configuration'; 'src/cfe_a' = 'Extension'; 'src/cfe_b' = 'Extension' }
    $script:repo = $r.RepoPath
    New-EdtWtTestRepo -Root $script:ReposRoot -Name 'two' -Branch 'dev' -Projects @{ 'src/cf1' = 'Configuration'; 'src/cf2' = 'Configuration'; 'src/cfe_x' = 'Extension' } | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $script:ReposRoot 'not-a-repo') -Force | Out-Null

    function script:Read-TestConfig { Get-Content -LiteralPath $script:cfg -Raw | ConvertFrom-Json }
    function script:Get-TestProjectNames { @((Read-TestConfig).projects.PSObject.Properties | ForEach-Object { $_.Name }) }
}

AfterAll {
    Exit-EdtWtTestConfig -State $script:TestCfg
}

Describe 'Команды edt project' {
    BeforeEach {
        Remove-Item -LiteralPath $script:cfg -Force -ErrorAction SilentlyContinue
        InModuleScope EdtWorktree -Parameters @{ root = $script:Root; repos = $script:ReposRoot } {
            param($root, $repos)
            $c = Get-EdtWtConfig
            $c.paths.repos_root = $repos
            $c.paths.worktrees_root = Join-Path $root 'wt'
            $c.paths.workspaces_root = Join-Path $root 'ws'
            Save-EdtWtConfig -Config $c | Out-Null
        }
        # Ни один тест не должен зависнуть на вводе: по умолчанию сеанс неинтерактивный, а вопрос - ошибка.
        Mock -ModuleName EdtWorktree Test-EdtWtInteractive { $false }
        Mock -ModuleName EdtWorktree Write-Host { }
        Mock -ModuleName EdtWorktree Read-EdtWtAnswer { throw "Неожиданный вопрос: $Prompt" }
    }

    Context 'Add-EdtProject' {
        It 'неинтерактивно регистрирует проект с выбранными расширениями' {
            InModuleScope EdtWorktree { Add-EdtProject -Name 'p' -Extensions 'cfe_a' -Confirm:$false }
            $p = (Read-TestConfig).projects.p
            $p.cf_project | Should -Be 'src/cf'
            $p.extensions | Should -Be @('src/cfe_a')
            $p.ref_branch | Should -Be 'main'
        }
        It 'неинтерактивно без -Extensions не зависает, а падает с подсказкой' {
            { InModuleScope EdtWorktree { Add-EdtProject -Name 'p' -Confirm:$false } } | Should -Throw '*-Extensions*'
            Should -Invoke -ModuleName EdtWorktree Read-EdtWtAnswer -Times 0
            (Get-TestProjectNames) | Should -Not -Contain 'p'
        }
        It 'интерактивно принимает номера' {
            Mock -ModuleName EdtWorktree Test-EdtWtInteractive { $true }
            Mock -ModuleName EdtWorktree Read-EdtWtAnswer { param($Prompt, $Default) if ($Prompt -match 'ветка') { $Default } else { '1 2' } }
            InModuleScope EdtWorktree { Add-EdtProject -Name 'p' -Confirm:$false }
            (Read-TestConfig).projects.p.extensions | Should -Be @('src/cfe_a', 'src/cfe_b')
        }
        It 'интерактивно берёт эталонную ветку из ответа' {
            Mock -ModuleName EdtWorktree Test-EdtWtInteractive { $true }
            Mock -ModuleName EdtWorktree Read-EdtWtAnswer { param($Prompt) if ($Prompt -match 'ветка') { 'pre-prod' } else { 'нет' } }
            InModuleScope EdtWorktree { Add-EdtProject -Name 'p' -Confirm:$false }
            $p = (Read-TestConfig).projects.p
            $p.ref_branch | Should -Be 'pre-prod'
            @($p.extensions).Count | Should -Be 0
        }
        It '-Extensions all и none работают без диалога' {
            InModuleScope EdtWorktree { Add-EdtProject -Name 'p' -Extensions 'all' -Confirm:$false }
            (Read-TestConfig).projects.p.extensions | Should -Be @('src/cfe_a', 'src/cfe_b')
            InModuleScope EdtWorktree {
                Remove-EdtProject -Name 'p' -Confirm:$false
                Add-EdtProject -Name 'p' -Extensions 'none' -Confirm:$false
            }
            @((Read-TestConfig).projects.p.extensions).Count | Should -Be 0
        }
        It '-RefBranch перекрывает текущую ветку и не задаёт вопросов' {
            InModuleScope EdtWorktree { Add-EdtProject -Name 'p' -Extensions 'none' -RefBranch 'pre-prod' -Confirm:$false }
            (Read-TestConfig).projects.p.ref_branch | Should -Be 'pre-prod'
        }
        It 'неизвестное расширение в -Extensions - ошибка со списком найденных' {
            { InModuleScope EdtWorktree { Add-EdtProject -Name 'p' -Extensions 'nope' -Confirm:$false } } | Should -Throw '*cfe_a*'
        }
        It 'несколько конфигураций неинтерактивно требуют -CfProject' {
            { InModuleScope EdtWorktree { Add-EdtProject -Name 'two' -Extensions 'none' -Confirm:$false } } | Should -Throw '*-CfProject*'
            InModuleScope EdtWorktree { Add-EdtProject -Name 'two' -Extensions 'cfe_x' -CfProject 'src/cf2' -Confirm:$false }
            $p = (Read-TestConfig).projects.two
            $p.cf_project | Should -Be 'src/cf2'
            $p.ref_branch | Should -Be 'dev'
        }
        It 'несколько конфигураций интерактивно выбираются номером' {
            Mock -ModuleName EdtWorktree Test-EdtWtInteractive { $true }
            Mock -ModuleName EdtWorktree Read-EdtWtAnswer {
                param($Prompt, $Default)
                if ($Prompt -match 'ветка') { $Default } elseif ($Prompt -match 'Конфигурация') { '2' } else { 'нет' }
            }
            InModuleScope EdtWorktree { Add-EdtProject -Name 'two' -Confirm:$false }
            (Read-TestConfig).projects.two.cf_project | Should -Be 'src/cf2'
        }
        It 'уже зарегистрированный проект пропускается с предупреждением' {
            InModuleScope EdtWorktree {
                Add-EdtProject -Name 'p' -Extensions 'cfe_a' -Confirm:$false
            }
            $warnOut = & { InModuleScope EdtWorktree { Add-EdtProject -Name 'p' -Extensions 'cfe_b' -Confirm:$false } } 3>&1 | Out-String
            $warnOut | Should -BeLike '*уже зарегистрирован*'
            (Read-TestConfig).projects.p.extensions | Should -Be @('src/cfe_a')
        }
        It 'без имени регистрирует все незарегистрированные клоны, не трогая каталоги без .git' {
            InModuleScope EdtWorktree {
                Add-EdtProject -Name 'two' -Extensions 'none' -CfProject 'src/cf2' -Confirm:$false
                Add-EdtProject -Extensions 'none' -Confirm:$false
            }
            $names = (Get-TestProjectNames)
            $names | Should -Contain 'p'
            $names | Should -Not -Contain 'not-a-repo'
            @($names).Count | Should -Be 2
        }
        It 'несуществующий клон - ошибка' {
            { InModuleScope EdtWorktree { Add-EdtProject -Name 'nope' -Extensions 'none' -Confirm:$false } } | Should -Throw '*nope*'
        }
        It 'имя с разделителем пути отклоняется' {
            { InModuleScope EdtWorktree { Add-EdtProject -Name '..\p' -Extensions 'none' -Confirm:$false } } | Should -Throw
        }
        It '-WhatIf ничего не пишет' {
            InModuleScope EdtWorktree { Add-EdtProject -Name 'p' -Extensions 'all' -WhatIf }
            (Get-TestProjectNames) | Should -Not -Contain 'p'
        }
    }

    Context 'Set-EdtProjectExtension' {
        BeforeEach { InModuleScope EdtWorktree { Add-EdtProject -Name 'p' -Extensions 'cfe_a' -Confirm:$false } }

        It '+/- меняет набор без диалога' {
            InModuleScope EdtWorktree { Set-EdtProjectExtension -Name 'p' -Change '+cfe_b', '-cfe_a' }
            (Read-TestConfig).projects.p.extensions | Should -Be @('src/cfe_b')
        }
        It 'принимает относительный путь' {
            InModuleScope EdtWorktree { Set-EdtProjectExtension -Name 'p' -Change '+src/cfe_b' }
            (Read-TestConfig).projects.p.extensions | Should -Be @('src/cfe_a', 'src/cfe_b')
        }
        It 'неизвестное расширение - ошибка со списком' {
            { InModuleScope EdtWorktree { Set-EdtProjectExtension -Name 'p' -Change '+nope' } } | Should -Throw '*cfe_a*'
        }
        It 'имя без + или - - ошибка' {
            { InModuleScope EdtWorktree { Set-EdtProjectExtension -Name 'p' -Change 'cfe_b' } } | Should -Throw '*+*'
        }
        It 'неинтерактивно без -Change падает, а не спрашивает' {
            { InModuleScope EdtWorktree { Set-EdtProjectExtension -Name 'p' } } | Should -Throw '*-Change*'
            Should -Invoke -ModuleName EdtWorktree Read-EdtWtAnswer -Times 0
        }
        It 'интерактивно номера заменяют набор' {
            Mock -ModuleName EdtWorktree Test-EdtWtInteractive { $true }
            Mock -ModuleName EdtWorktree Read-EdtWtAnswer { '2' }
            InModuleScope EdtWorktree { Set-EdtProjectExtension -Name 'p' }
            (Read-TestConfig).projects.p.extensions | Should -Be @('src/cfe_b')
        }
        It 'интерактивно пустой ответ оставляет набор' {
            Mock -ModuleName EdtWorktree Test-EdtWtInteractive { $true }
            Mock -ModuleName EdtWorktree Read-EdtWtAnswer { $null }
            InModuleScope EdtWorktree { Set-EdtProjectExtension -Name 'p' }
            (Read-TestConfig).projects.p.extensions | Should -Be @('src/cfe_a')
        }
        It '-WhatIf не меняет конфиг' {
            InModuleScope EdtWorktree { Set-EdtProjectExtension -Name 'p' -Change '+cfe_b' -WhatIf }
            (Read-TestConfig).projects.p.extensions | Should -Be @('src/cfe_a')
        }
        It 'неизвестный проект - ошибка' {
            { InModuleScope EdtWorktree { Set-EdtProjectExtension -Name 'zzz' -Change '+cfe_b' } } | Should -Throw '*zzz*'
        }
    }

    Context 'Определения проектов без необязательных ключей' {
        BeforeEach {
            # Рукописный или перенесённый конфиг: у проекта нет extensions / cf_project, а лишний ключ должен уцелеть.
            $json = '{"version":3,"paths":{"repos_root":' + (ConvertTo-Json $script:ReposRoot) + '},"projects":{"two":{"custom":"keep"},"p":{"ref_branch":"main"}}}'
            [IO.File]::WriteAllText($script:cfg, $json, [Text.UTF8Encoding]::new($false))
        }
        It 'Set-EdtProject дописывает ref_branch и cf_project и сохраняет чужие ключи' {
            InModuleScope EdtWorktree { Set-EdtProject -Name 'two' -RefBranch 'pre-prod' -CfProject 'src/cf2' }
            $p = (Read-TestConfig).projects.two
            $p.ref_branch | Should -Be 'pre-prod'
            $p.cf_project | Should -Be 'src/cf2'
            $p.custom | Should -Be 'keep'
        }
        It 'Set-EdtProjectExtension дописывает extensions' {
            InModuleScope EdtWorktree { Set-EdtProjectExtension -Name 'p' -Change '+cfe_a' }
            $p = (Read-TestConfig).projects.p
            $p.extensions | Should -Be @('src/cfe_a')
            $p.ref_branch | Should -Be 'main'
        }
        It 'Get-EdtProject не падает на пустом определении' {
            $def = InModuleScope EdtWorktree { Get-EdtProject -Name 'two' }
            $def.name | Should -Be 'two'
            $def.ref_branch | Should -Be 'pre-prod'
            $def.cf_project | Should -Be 'src/cf'
            @($def.extensions).Count | Should -Be 0
            $def.extra['custom'] | Should -Be 'keep'
        }
    }

    Context 'Set-EdtProject' {
        BeforeEach { InModuleScope EdtWorktree { Add-EdtProject -Name 'two' -Extensions 'none' -CfProject 'src/cf1' -Confirm:$false } }

        It 'меняет ветку и конфигурацию' {
            InModuleScope EdtWorktree { Set-EdtProject -Name 'two' -RefBranch 'pre-prod' -CfProject 'src/cf2' }
            $p = (Read-TestConfig).projects.two
            $p.ref_branch | Should -Be 'pre-prod'
            $p.cf_project | Should -Be 'src/cf2'
        }
        It 'без параметров - ошибка' {
            { InModuleScope EdtWorktree { Set-EdtProject -Name 'two' } } | Should -Throw '*-RefBranch*'
        }
        It 'неизвестная конфигурация - ошибка со списком' {
            { InModuleScope EdtWorktree { Set-EdtProject -Name 'two' -CfProject 'nope' } } | Should -Throw '*cf1*'
        }
        It '-WhatIf не меняет конфиг' {
            InModuleScope EdtWorktree { Set-EdtProject -Name 'two' -RefBranch 'x' -WhatIf }
            (Read-TestConfig).projects.two.ref_branch | Should -Be 'dev'
        }
        It 'устанавливает mcp_name через -McpName' {
            InModuleScope EdtWorktree { Set-EdtProject -Name 'two' -McpName 'edt-amadeo' }
            (Read-TestConfig).projects.two.mcp_name | Should -Be 'edt-amadeo'
        }
        It '-McpName с -WhatIf не меняет конфиг' {
            $before = Get-Content -LiteralPath $script:cfg -Raw
            InModuleScope EdtWorktree { Set-EdtProject -Name 'two' -McpName 'edt-amadeo' -WhatIf }
            Get-Content -LiteralPath $script:cfg -Raw | Should -Be $before
        }
    }

    Context 'Remove-EdtProject' {
        It 'не трогает клон' {
            InModuleScope EdtWorktree {
                Add-EdtProject -Name 'p' -Extensions 'none' -Confirm:$false
                Remove-EdtProject -Name 'p' -Confirm:$false
            }
            Test-Path $script:repo | Should -BeTrue
            (Get-TestProjectNames) | Should -Not -Contain 'p'
        }
        It 'неизвестный проект - ошибка' {
            { InModuleScope EdtWorktree { Remove-EdtProject -Name 'zzz' -Confirm:$false } } | Should -Throw '*zzz*'
        }
        It '-WhatIf оставляет проект' {
            InModuleScope EdtWorktree {
                Add-EdtProject -Name 'p' -Extensions 'none' -Confirm:$false
                Remove-EdtProject -Name 'p' -WhatIf
            }
            (Get-TestProjectNames) | Should -Contain 'p'
        }
    }

    Context 'Get-EdtProject' {
        It 'возвращает сведения о проекте в виде [EdtProjectDef]' {
            $p = @(InModuleScope EdtWorktree {
                Add-EdtProject -Name 'p' -Extensions 'cfe_a' -Confirm:$false
                @(Get-EdtProject)
            })
            @($p).Count | Should -Be 1
            $p[0].GetType().Name | Should -Be 'EdtProjectDef'
            $p[0].name | Should -Be 'p'
            $p[0].ref_branch | Should -Be 'main'
            $p[0].cf_project | Should -Be 'src/cf'
            $p[0].extensions | Should -Be @('src/cfe_a')
        }
        It 'без клона не падает' {
            $p = InModuleScope EdtWorktree -Parameters @{ elsewhere = (Join-Path $script:Root 'elsewhere') } {
                param($elsewhere)
                Add-EdtProject -Name 'p' -Extensions 'none' -Confirm:$false
                $c = Get-EdtWtConfig
                $c.paths.repos_root = $elsewhere
                Save-EdtWtConfig -Config $c | Out-Null
                Get-EdtProject -Name 'p'
            }
            $p.name | Should -Be 'p'
            @($p.extensions).Count | Should -Be 0
        }
        It 'неизвестное имя - ошибка' {
            { InModuleScope EdtWorktree { Get-EdtProject -Name 'zzz' } } | Should -Throw '*zzz*'
        }
    }
}
