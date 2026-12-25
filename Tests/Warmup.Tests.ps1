BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
    $script:Root = $script:TestCfg.Root
    $script:PrevCapture = $env:EDTWT_TEST_CAPTURE
    $env:EDTWT_TEST_CAPTURE = Join-Path $script:Root 'captured.json'
    Import-Module (Get-EdtWtTestModulePath) -Force -DisableNameChecking

    # Корни с пробелом и кириллицей; клон стоит на эталонной ветке develop.
    $script:Repos = Join-Path $script:Root 'Репозитории проекта'
    $script:Wts = Join-Path $script:Root 'wt'
    $script:Wss = Join-Path $script:Root 'ws'
    $r = New-EdtWtTestRepo -Root $script:Repos -Name 'p' -Branch 'develop' -WithRemote -Projects @{
        'src/cf' = 'Configuration'; 'src/cfe_a' = 'Extension'; 'src/cfe_b' = 'Extension'
    }
    $script:Repo = $r.RepoPath
    $script:Remote = $r.RemotePath
    $script:RepoSlash = $script:Repo.Replace('\', '/')
    $script:RefDir = Join-Path $script:Wss 'p\_reference'
    $script:BuildDir = "$script:RefDir.building"

    # Коммит в remote от имени другого разработчика: клон эталона от него отстаёт.
    $script:PushRemoteCommit = {
        param([string]$FileName)
        $other = Join-Path $script:Root ('other_' + [guid]::NewGuid().ToString('N'))
        git clone -q $script:Remote $other 2>&1 | Out-Null
        Set-Content -LiteralPath (Join-Path $other $FileName) -Value 'x'
        git -C $other add -A
        git -C $other -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -q -m $FileName
        git -C $other push -q origin develop 2>&1 | Out-Null
    }

    InModuleScope EdtWorktree -Parameters @{ repos = $script:Repos; wts = $script:Wts; wss = $script:Wss } {
        param($repos, $wts, $wss)
        $c = Get-EdtWtConfig
        $c.paths.repos_root = $repos
        $c.paths.worktrees_root = $wts
        $c.paths.workspaces_root = $wss
        $c.edt.cli_path = 'C:\Program Files\1C\1CE\components\1cedtcli.bat'
        $c.edt.extra_vmargs = '-DdisableProjectChecks=true -DdisableFTS=true -Dkeep.me=1'
        $def = [EdtProjectDef]::new()
        $def.name = 'p'
        $def.ref_branch = 'develop'
        $def.cf_project = 'src/cf'
        $def.extensions = [string[]]@('src/cfe_a', 'src/cfe_gone')
        $c.projects['p'] = $def
        Save-EdtWtConfig -Config $c | Out-Null
    }

    $script:Read = { (Get-Content -LiteralPath $env:EDTWT_TEST_CAPTURE -Raw -Encoding UTF8) | ConvertFrom-Json }
}

AfterAll {
    $env:EDTWT_TEST_CAPTURE = $script:PrevCapture
    Exit-EdtWtTestConfig -State $script:TestCfg
}

Describe 'Invoke-EdtWorktreeWarmup' -Tag 'Slow' {
    BeforeEach {
        if (Test-Path -LiteralPath $env:EDTWT_TEST_CAPTURE) { Remove-Item -LiteralPath $env:EDTWT_TEST_CAPTURE -Force }
        if (Test-Path -LiteralPath (Join-Path $script:Wss 'p')) { Remove-Item -LiteralPath (Join-Path $script:Wss 'p') -Recurse -Force }
        Mock -ModuleName EdtWorktree -CommandName Invoke-EdtWtCli -MockWith {
            $refDir = Join-Path (Split-Path -Parent $WorkspaceDir) '_reference'
            [PSCustomObject]@{
                Commands = @($Commands); JvmArgs = $Context.JvmArgs; WorkspaceDir = $WorkspaceDir
                RefMarkerDuringBuild = (Test-Path -LiteralPath (Join-Path $refDir 'marker.txt'))
            } | ConvertTo-Json -Compress | Set-Content -LiteralPath $env:EDTWT_TEST_CAPTURE -Encoding UTF8
            New-Item -ItemType Directory -Force -Path $WorkspaceDir | Out-Null
            foreach ($n in @('cf', 'cfe_a', 'custom_cf')) {
                $v = Join-Path $WorkspaceDir ".metadata\.plugins\com._1c.g5.v8.dt.validation\project\$n"
                New-Item -ItemType Directory -Force -Path (Join-Path $v 'index'), (Join-Path $v 'cache') | Out-Null
                Set-Content -LiteralPath (Join-Path $v 'index\segments_1') -Value 'x'
                Set-Content -LiteralPath (Join-Path $v 'cache\object_checkid_cache') -Value 'x'
            }
        }
        Mock -ModuleName EdtWorktree -CommandName Get-EdtWtWorkspaceProcesses -MockWith { @() }
        Mock -ModuleName EdtWorktree -CommandName Stop-Process -MockWith { }
        Mock -ModuleName EdtWorktree -CommandName Stop-EdtWtProcesses -MockWith { 0 }
        Mock -ModuleName EdtWorktree -CommandName Start-EdtWtGui -MockWith { }
    }

    It 'батч: cf + рабочие расширения + build + validate, без -DdisableProjectChecks и -DdisableFTS' {
        $out = InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false 6>&1 | Out-String }
        $cap = & $script:Read
        $cap.Commands | Should -Contain ('import --project "{0}/src/cf"' -f $script:RepoSlash)
        $cap.Commands | Should -Contain ('import --project "{0}/src/cfe_a"' -f $script:RepoSlash)
        @($cap.Commands -match 'cfe_b').Count | Should -Be 0
        @($cap.Commands -match 'cfe_gone').Count | Should -Be 0
        $cap.Commands[-2] | Should -BeExactly 'build --yes true'
        $cap.Commands[-1] | Should -Match '^validate --file ".+\.building/warmup_validation\.tsv" --project-name-list \["cf" "cfe_a"\]$'
        $cap.JvmArgs | Should -Not -Match 'isableProjectChecks'
        $cap.JvmArgs | Should -Not -Match 'disableFTS'
        $cap.JvmArgs | Should -Match '-Dkeep\.me=1'
        $cap.WorkspaceDir | Should -Be $script:BuildDir
        $out | Should -Match '\[skip\].*cfe_gone'
        $out | Should -Match 'Не в рабочих: cfe_b\. Включить: edt project ext p'
    }

    It 'сначала подтягивает эталонную ветку клона, потом собирает' {
        & $script:PushRemoteCommit 'fresh.txt'
        $out = InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false 6>&1 | Out-String }
        Test-Path -LiteralPath (Join-Path $script:Repo 'fresh.txt') | Should -BeTrue
        $out | Should -Match 'подтянуто коммитов: 1'
        $stamp = Get-Content -LiteralPath (Join-Path $script:RefDir '.edtwt-reference.json') -Raw | ConvertFrom-Json
        $stamp.commit | Should -Be (git -C $script:Repo rev-parse HEAD)
        $stamp.branch | Should -Be 'develop'
        @($stamp.projects) | Should -Be @('cf', 'cfe_a')
    }

    It 'пишет рядом с отметкой даты файлов EDT-проектов клона' {
        $cf = Join-Path $script:Repo 'src\cf\.project'
        $stamp = [datetime]::new(2026, 1, 2, 3, 4, 5, [System.DateTimeKind]::Utc)
        [System.IO.File]::SetLastWriteTimeUtc($cf, $stamp)
        InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false 6>&1 | Out-Null }
        $lines = @(Get-Content -LiteralPath (Join-Path $script:RefDir '.edtwt-source-times.tsv') -Encoding UTF8)
        $lines | Should -Contain "$($stamp.Ticks)`tsrc/cf/.project"
        @($lines -match 'README').Count | Should -Be 0
    }

    It 'грязный клон: отказ до сборки, эталон не тронут' {
        New-Item -ItemType Directory -Force -Path $script:RefDir | Out-Null
        Set-Content -LiteralPath (Join-Path $script:RefDir 'marker.txt') -Value 'old'
        $dirty = Join-Path $script:Repo 'dirty.txt'
        Set-Content -LiteralPath $dirty -Value 'x'
        try {
            $msg = try { InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false 6>$null }; '' } catch { $_.Exception.Message }
        } finally {
            Remove-Item -LiteralPath $dirty -Force
        }
        $msg | Should -BeLike 'Клон не обновлён, эталон не пересобирается:*незакоммиченные*'
        Should -Invoke Invoke-EdtWtCli -ModuleName EdtWorktree -Times 0 -Exactly
        Test-Path -LiteralPath (Join-Path $script:RefDir 'marker.txt') | Should -BeTrue
    }

    It '-SkipGit собирает из текущего состояния клона без fetch' {
        & $script:PushRemoteCommit 'skipped.txt'
        InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -SkipGit -Confirm:$false 6>&1 | Out-Null }
        Test-Path -LiteralPath (Join-Path $script:Repo 'skipped.txt') | Should -BeFalse
        Should -Invoke Invoke-EdtWtCli -ModuleName EdtWorktree -Times 1 -Exactly
        git -C $script:Repo pull -q --ff-only 2>&1 | Out-Null
    }

    It 'прежний эталон доступен на время сборки' {
        New-Item -ItemType Directory -Force -Path $script:RefDir | Out-Null
        Set-Content -LiteralPath (Join-Path $script:RefDir 'marker.txt') -Value 'old'
        InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false 6>&1 | Out-Null }
        (& $script:Read).RefMarkerDuringBuild | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:RefDir 'marker.txt') | Should -BeFalse
        Test-Path -LiteralPath $script:BuildDir | Should -BeFalse
    }

    It 'проект без результатов проверки: сборка неполная, прежний эталон остаётся' {
        New-Item -ItemType Directory -Force -Path $script:RefDir | Out-Null
        Set-Content -LiteralPath (Join-Path $script:RefDir 'marker.txt') -Value 'old'
        Mock -ModuleName EdtWorktree -CommandName Invoke-EdtWtCli -MockWith {
            New-Item -ItemType Directory -Force -Path $WorkspaceDir | Out-Null
            $v = Join-Path $WorkspaceDir '.metadata\.plugins\com._1c.g5.v8.dt.validation\project\cf'
            New-Item -ItemType Directory -Force -Path (Join-Path $v 'index'), (Join-Path $v 'cache') | Out-Null
            Set-Content -LiteralPath (Join-Path $v 'index\segments_1') -Value 'x'
            Set-Content -LiteralPath (Join-Path $v 'cache\object_checkid_cache') -Value 'x'
        }
        { InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false 6>&1 | Out-Null } } | Should -Throw '*не полностью*cfe_a*'
        Test-Path -LiteralPath (Join-Path $script:RefDir 'marker.txt') | Should -BeTrue
        Test-Path -LiteralPath $script:BuildDir | Should -BeFalse
    }

    It 'служебный проект EGit перепривязывается из каталога сборки на эталон' {
        Mock -ModuleName EdtWorktree -CommandName Invoke-EdtWtCli -MockWith {
            foreach ($n in @('cf', 'cfe_a')) {
                $v = Join-Path $WorkspaceDir ".metadata\.plugins\com._1c.g5.v8.dt.validation\project\$n"
                New-Item -ItemType Directory -Force -Path (Join-Path $v 'index'), (Join-Path $v 'cache') | Out-Null
                Set-Content -LiteralPath (Join-Path $v 'index\segments_1') -Value 'x'
                Set-Content -LiteralPath (Join-Path $v 'cache\object_checkid_cache') -Value 'x'
            }
            $cmp = Join-Path $WorkspaceDir '.metadata\.plugins\org.eclipse.core.resources\.projects\.org.eclipse.egit.core.cmp'
            New-Item -ItemType Directory -Force -Path $cmp | Out-Null
            $uri = "URI//file:/$((Join-Path $WorkspaceDir '.metadata\.plugins\org.eclipse.egit.core\.cmp') -replace '\\', '/')"
            $body = [System.Text.Encoding]::UTF8.GetBytes($uri)
            $bytes = [byte[]]((1..16) + @([byte](($body.Length -shr 8) -band 0xFF), [byte]($body.Length -band 0xFF)) + $body + @(40, 41))
            [System.IO.File]::WriteAllBytes((Join-Path $cmp '.location'), $bytes)
        }
        InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false 6>&1 | Out-Null }
        $loc = Join-Path $script:RefDir '.metadata\.plugins\org.eclipse.core.resources\.projects\.org.eclipse.egit.core.cmp\.location'
        $parsed = InModuleScope EdtWorktree -Parameters @{ f = $loc } { param($f) Get-EdtWtLocationUri -LocationFile $f }
        $parsed.Value | Should -Not -Match '\.building'
        $parsed.Value | Should -Match '/_reference/\.metadata/'
    }

    It 'проект с именем не по каталогу импортируется, но в validate не попадает' {
        $dotProject = Join-Path $script:Repo 'src\cf\.project'
        $orig = [System.IO.File]::ReadAllText($dotProject)
        [System.IO.File]::WriteAllText($dotProject, $orig.Replace('<name>cf</name>', '<name>custom_cf</name>'), [System.Text.UTF8Encoding]::new($false))
        try {
            # Правка .project делает клон грязным: git здесь не проверяется.
            $out = InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -SkipGit -Confirm:$false 6>&1 | Out-String }
        } finally {
            [System.IO.File]::WriteAllText($dotProject, $orig, [System.Text.UTF8Encoding]::new($false))
        }
        $cap = & $script:Read
        $cap.Commands | Should -Contain ('import --project "{0}/src/cf"' -f $script:RepoSlash)
        $cap.Commands | Should -Contain 'build --yes true'
        $cap.Commands[-1] | Should -Match '^validate --file ".+" --project-name-list \["cfe_a"\]$'
        $out | Should -Match '\[skip\] validate:.*custom_cf \(каталог cf\)'
    }

    It 'клон не на эталонной ветке: отказ с командой switch' {
        git -C $script:Repo switch -q -c other
        try {
            $msg = try { InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false }; '' } catch { $_.Exception.Message }
        } finally {
            git -C $script:Repo switch -q develop
        }
        $msg | Should -BeExactly "Клон $script:Repo стоит на 'other', эталон собирается с 'develop'. Переключите: git -C $script:Repo switch develop"
        Should -Invoke Invoke-EdtWtCli -ModuleName EdtWorktree -Times 0
    }

    It 'занятый эталон: отказ, процессы не закрываются' {
        New-Item -ItemType Directory -Force -Path $script:RefDir | Out-Null
        Set-Content -LiteralPath (Join-Path $script:RefDir 'marker.txt') -Value 'old'
        Mock -ModuleName EdtWorktree -CommandName Get-EdtWtWorkspaceProcesses -MockWith {
            @([PSCustomObject]@{ Name = '1cedt.exe'; ProcessId = 42 }, [PSCustomObject]@{ Name = 'java.exe'; ProcessId = 7 })
        }
        $msg = try { InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false }; '' } catch { $_.Exception.Message }
        $msg | Should -BeExactly "Эталон проекта 'p' уже собирается или занят: Эталон занят: 1cedt.exe:42, java.exe:7. Закройте EDT и повторите."
        Should -Invoke Stop-Process -ModuleName EdtWorktree -Times 0 -Exactly
        Should -Invoke Stop-EdtWtProcesses -ModuleName EdtWorktree -Times 0 -Exactly
        Should -Invoke Invoke-EdtWtCli -ModuleName EdtWorktree -Times 0 -Exactly
        Test-Path -LiteralPath (Join-Path $script:RefDir 'marker.txt') | Should -BeTrue
    }

    It 'ошибка сборки возвращает прежний эталон' {
        New-Item -ItemType Directory -Force -Path $script:RefDir | Out-Null
        Set-Content -LiteralPath (Join-Path $script:RefDir 'marker.txt') -Value 'old'
        Mock -ModuleName EdtWorktree -CommandName Invoke-EdtWtCli -MockWith { throw 'boom' }
        { InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false 6>&1 | Out-Null } } | Should -Throw '*boom*'
        Test-Path -LiteralPath (Join-Path $script:RefDir 'marker.txt') | Should -BeTrue
        Test-Path -LiteralPath "$script:RefDir.previous" | Should -BeFalse
    }

    It 'ошибка сборки сохраняет журналы EDT и аварийный дамп JVM рядом с эталоном' {
        Mock -ModuleName EdtWorktree -CommandName Invoke-EdtWtCli -MockWith {
            New-Item -ItemType Directory -Force -Path (Join-Path $WorkspaceDir '.metadata') | Out-Null
            Set-Content -LiteralPath (Join-Path $WorkspaceDir '.metadata\.log') -Value 'EDT-ERROR-TRACE'
            Set-Content -LiteralPath (Join-Path $WorkspaceDir '.metadata\1cedtcli.log') -Value 'CLI-CONSOLE'
            Set-Content -LiteralPath (Join-Path $WorkspaceDir 'hs_err_pid42.log') -Value 'JVM-CRASH'
            throw 'boom'
        }
        $out = & { try { InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false 6>&1 } } catch { $_.Exception.Message } } | Out-String
        $dir = Join-Path $script:Wss 'p\_reference.failed'
        Get-Content -LiteralPath (Join-Path $dir '.log') -Raw | Should -Match 'EDT-ERROR-TRACE'
        Get-Content -LiteralPath (Join-Path $dir '1cedtcli.log') -Raw | Should -Match 'CLI-CONSOLE'
        Get-Content -LiteralPath (Join-Path $dir 'hs_err_pid42.log') -Raw | Should -Match 'JVM-CRASH'
        $out | Should -Match ([regex]::Escape($dir))
    }

    It 'ошибка сборки без журналов: так и сказано' {
        Mock -ModuleName EdtWorktree -CommandName Invoke-EdtWtCli -MockWith { New-Item -ItemType Directory -Force -Path $WorkspaceDir | Out-Null; throw 'boom' }
        $out = & { try { InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false 6>&1 } } catch { $_.Exception.Message } } | Out-String
        $out | Should -Match 'журналов не оставил'
    }

    It 'ошибка первой сборки не оставляет недособранный эталон' {
        Mock -ModuleName EdtWorktree -CommandName Invoke-EdtWtCli -MockWith { New-Item -ItemType Directory -Force -Path $WorkspaceDir | Out-Null; throw 'boom' }
        { InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false 6>&1 | Out-Null } } | Should -Throw '*boom*'
        Test-Path -LiteralPath $script:RefDir | Should -BeFalse
        Test-Path -LiteralPath $script:BuildDir | Should -BeFalse
    }

    It 'успешная сборка заменяет прежний эталон и убирает резерв' {
        New-Item -ItemType Directory -Force -Path $script:RefDir | Out-Null
        Set-Content -LiteralPath (Join-Path $script:RefDir 'marker.txt') -Value 'old'
        InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false 6>&1 | Out-Null }
        Test-Path -LiteralPath (Join-Path $script:RefDir 'marker.txt') | Should -BeFalse
        Test-Path -LiteralPath $script:RefDir | Should -BeTrue
        Test-Path -LiteralPath "$script:RefDir.previous" | Should -BeFalse
    }

    It '-WhatIf ничего не запускает и не трогает эталон' {
        New-Item -ItemType Directory -Force -Path $script:RefDir | Out-Null
        Set-Content -LiteralPath (Join-Path $script:RefDir 'marker.txt') -Value 'old'
        InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -WhatIf 6>&1 | Out-Null }
        Should -Invoke Invoke-EdtWtCli -ModuleName EdtWorktree -Times 0 -Exactly
        Test-Path -LiteralPath (Join-Path $script:RefDir 'marker.txt') | Should -BeTrue
    }

    It 'ключей -Force, -Validate, -MaxHeap, -Extensions у warmup больше нет' {
        $p = InModuleScope EdtWorktree { (Get-Command Invoke-EdtWorktreeWarmup).Parameters.Keys }
        foreach ($k in 'Force', 'Validate', 'MaxHeap', 'Extensions') { $p | Should -Not -Contain $k }
    }
}

Describe 'Get-EdtWtUnusedExtensions' {
    It 'возвращает найденные, но не рабочие расширения' {
        $r = InModuleScope EdtWorktree -Parameters @{ repo = $script:Repo } {
            param($repo)
            $ctx = Get-EdtWtContext -Path $repo
            Get-EdtWtUnusedExtensions -Context $ctx
        }
        @($r) | Should -Be @('src/cfe_b')
    }
}

Describe 'Get-EdtWtPrefsSource' {
    It 'без edt.prefs_source возвращает $null' {
        InModuleScope EdtWorktree { Get-EdtWtPrefsSource -Context ([EdtContext]@{ ProjectName = 'p' }) } | Should -BeNullOrEmpty
    }

    It 'берёт каталог настроек из edt.prefs_source' {
        $donor = Join-Path $script:Root 'donor'
        $settings = Join-Path $donor '.metadata\.plugins\org.eclipse.core.runtime\.settings'
        New-Item -ItemType Directory -Force -Path $settings | Out-Null
        InModuleScope EdtWorktree -Parameters @{ d = $donor } {
            param($d)
            $c = Get-EdtWtConfig
            $c.edt.extra['prefs_source'] = $d
            Save-EdtWtConfig -Config $c | Out-Null
        }
        try {
            InModuleScope EdtWorktree { Get-EdtWtPrefsSource -Context ([EdtContext]@{ ProjectName = 'p' }) } | Should -Be $settings
        } finally {
            InModuleScope EdtWorktree {
                $c = Get-EdtWtConfig
                [void]$c.edt.extra.Remove('prefs_source')
                Save-EdtWtConfig -Config $c | Out-Null
            }
        }
    }

    It 'принимает файл экспорта .epf' {
        $epf = Join-Path $script:Root 'my.epf'
        Set-Content -LiteralPath $epf -Value 'file_export_version=3.0'
        InModuleScope EdtWorktree -Parameters @{ d = $epf } {
            param($d)
            $c = Get-EdtWtConfig
            $c.edt.extra['prefs_source'] = $d
            Save-EdtWtConfig -Config $c | Out-Null
        }
        try {
            InModuleScope EdtWorktree { Get-EdtWtPrefsSource -Context ([EdtContext]@{ ProjectName = 'p' }) } | Should -Be $epf
        } finally {
            InModuleScope EdtWorktree {
                $c = Get-EdtWtConfig
                [void]$c.edt.extra.Remove('prefs_source')
                Save-EdtWtConfig -Config $c | Out-Null
            }
        }
    }
}

Describe 'Настройки IDE из экспорта .epf' {
    BeforeEach {
        $script:Ws = Join-Path $script:Root ('epfws_' + [guid]::NewGuid().ToString('N'))
        $script:Settings = Join-Path $script:Ws '.metadata\.plugins\org.eclipse.core.runtime\.settings'
        New-Item -ItemType Directory -Force -Path $script:Settings | Out-Null
        $script:Epf = Join-Path $script:Root ('prefs_' + [guid]::NewGuid().ToString('N') + '.epf')
        # Кириллица в .epf - экранами \uXXXX (ISO-8859-1), как пишет Eclipse.
        $script:Escaped = (@(0x0413, 0x0440, 0x0443) | ForEach-Object { '\' + 'u' + $_.ToString('X4') }) -join ''
        $lines = @(
            '#Thu Oct 29 12:00:00 QYZT 2026'
            '\!/='
            'file_export_version=3.0'
            '@org.eclipse.ui.editors=3.17.0'
            '/instance/org.eclipse.ui.editors/currentLineColor=65,69,89'
            '/instance/org.eclipse.ui.editors/lineNumberColor=115,121,148'
            "/instance/com._1c.g5.v8.dt.navigator.ui.navigator/searchHistory/patterns=$script:Escaped"
            '/instance/org.eclipse.debug.ui/org.eclipse.debug.ui.PREF_LAUNCH_PERSPECTIVES=<?xml version\="1.0"?>\r\n\'
            '    <launchPerspectives/>\r\n'
            '/configuration/org.eclipse.ui.ide/MAX_RECENT_WORKSPACES=10'
        )
        [System.IO.File]::WriteAllText($script:Epf, (($lines -join "`r`n") + "`r`n"), [System.Text.Encoding]::Latin1)
    }

    It 'пишет ключи /instance/ в .prefs узлов, сохраняя прочие ключи файла' {
        [System.IO.File]::WriteAllText((Join-Path $script:Settings 'org.eclipse.ui.editors.prefs'),
            "currentLineColor=1,1,1`r`neclipse.preferences.version=1`r`nkeep=me`r`n", [System.Text.Encoding]::Latin1)
        $r = InModuleScope EdtWorktree -Parameters @{ e = $script:Epf; w = $script:Ws } { param($e, $w) Import-EdtWtEpf -EpfPath $e -WorkspaceDir $w }
        $r.Applied | Should -Be 4
        $r.Skipped | Should -Be 1
        $editors = [System.IO.File]::ReadAllText((Join-Path $script:Settings 'org.eclipse.ui.editors.prefs'), [System.Text.Encoding]::Latin1)
        $editors | Should -BeExactly "currentLineColor=65,69,89`r`neclipse.preferences.version=1`r`nkeep=me`r`nlineNumberColor=115,121,148`r`n"
        $nav = Get-Content -LiteralPath (Join-Path $script:Settings 'com._1c.g5.v8.dt.navigator.ui.navigator.prefs') -Raw
        $nav | Should -Match ([regex]::Escape("searchHistory/patterns=$script:Escaped"))
        $nav | Should -Match 'eclipse\.preferences\.version=1'
        $debug = Get-Content -LiteralPath (Join-Path $script:Settings 'org.eclipse.debug.ui.prefs') -Raw
        $debug | Should -Match ([regex]::Escape('PREF_LAUNCH_PERSPECTIVES=<?xml version\="1.0"?>\r\n<launchPerspectives/>\r\n'))
        Test-Path -LiteralPath (Join-Path $script:Settings 'org.eclipse.ui.ide.prefs') | Should -BeFalse
    }

    It 'применяется один раз на версию файла и повторно после его изменения' {
        Mock -ModuleName EdtWorktree -CommandName Get-EdtWtWorkspaceProcesses -MockWith { @() }
        InModuleScope EdtWorktree -Parameters @{ e = $script:Epf } {
            param($e)
            $c = Get-EdtWtConfig
            $c.edt.extra['prefs_source'] = $e
            Save-EdtWtConfig -Config $c | Out-Null
        }
        try {
            $first = InModuleScope EdtWorktree -Parameters @{ w = $script:Ws } { param($w) Copy-EdtWtPreferences -Context ([EdtContext]@{ ProjectName = 'p' }) -WorkspaceDir $w 6>$null }
            @($first) | Should -Contain 'org.eclipse.ui.editors'
            $prefs = Join-Path $script:Settings 'org.eclipse.ui.editors.prefs'
            [System.IO.File]::WriteAllText($prefs, "currentLineColor=9,9,9`r`n", [System.Text.Encoding]::Latin1)

            $second = InModuleScope EdtWorktree -Parameters @{ w = $script:Ws } { param($w) Copy-EdtWtPreferences -Context ([EdtContext]@{ ProjectName = 'p' }) -WorkspaceDir $w 6>$null }
            @($second).Count | Should -Be 0
            Get-Content -LiteralPath $prefs -Raw | Should -Match '9,9,9'

            Add-Content -LiteralPath $script:Epf -Value '/instance/org.eclipse.ui.editors/printMarginColor=81,87,109'
            InModuleScope EdtWorktree -Parameters @{ w = $script:Ws } { param($w) Copy-EdtWtPreferences -Context ([EdtContext]@{ ProjectName = 'p' }) -WorkspaceDir $w 6>$null | Out-Null }
            Get-Content -LiteralPath $prefs -Raw | Should -Match 'currentLineColor=65,69,89'
            Get-Content -LiteralPath $prefs -Raw | Should -Match 'printMarginColor=81,87,109'
        } finally {
            InModuleScope EdtWorktree {
                $c = Get-EdtWtConfig
                [void]$c.edt.extra.Remove('prefs_source')
                Save-EdtWtConfig -Config $c | Out-Null
            }
        }
    }

    It 'не применяется к рабочей области, открытой в EDT' {
        Mock -ModuleName EdtWorktree -CommandName Get-EdtWtWorkspaceProcesses -MockWith { @([PSCustomObject]@{ Name = '1cedt.exe'; ProcessId = 3 }) }
        $out = InModuleScope EdtWorktree -Parameters @{ e = $script:Epf; w = $script:Ws } {
            param($e, $w)
            Copy-EdtWtPreferences -Context ([EdtContext]@{ ProjectName = 'p' }) -WorkspaceDir $w -SourceDir $e 6>&1 | Out-String
        }
        $out | Should -Match 'открыта в EDT'
        Test-Path -LiteralPath (Join-Path $script:Settings 'org.eclipse.ui.editors.prefs') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:Ws '.metadata\.edtwt-prefs') | Should -BeFalse
    }

    It 'Import-EdtWtEpf пропускает WORKSPACE_NAME из .epf' {
        Add-Content -LiteralPath $script:Epf -Value '/instance/org.eclipse.ui.ide/WORKSPACE_NAME=foreign-proj-ticket'
        $r = InModuleScope EdtWorktree -Parameters @{ e = $script:Epf; w = $script:Ws } { param($e, $w) Import-EdtWtEpf -EpfPath $e -WorkspaceDir $w }
        $r.Applied | Should -Be 4
        $r.Skipped | Should -Be 2
        $ideFile = Join-Path $script:Settings 'org.eclipse.ui.ide.prefs'
        if (Test-Path -LiteralPath $ideFile) {
            Get-Content -LiteralPath $ideFile -Raw | Should -Not -Match 'foreign-proj-ticket'
        }
    }
}

Describe 'Имя рабочей области в заголовке EDT' {
    It 'Get-EdtWtWorkspaceTitle формирует имя по шаблону проект-тикет без указания feature' {
        InModuleScope EdtWorktree {
            Get-EdtWtWorkspaceTitle -Context ([EdtContext]@{ ProjectName = 'proj'; Branch = 'feature/TASK-1' }) | Should -Be 'proj-TASK-1'
            Get-EdtWtWorkspaceTitle -Context ([EdtContext]@{ ProjectName = 'proj'; Branch = 'feature-TASK-2' }) | Should -Be 'proj-TASK-2'
            Get-EdtWtWorkspaceTitle -Context ([EdtContext]@{ ProjectName = 'proj'; Branch = 'feature_TASK-3' }) | Should -Be 'proj-TASK-3'
            Get-EdtWtWorkspaceTitle -Context ([EdtContext]@{ ProjectName = 'proj'; Branch = 'Feature/TASK-4' }) | Should -Be 'proj-TASK-4'
            Get-EdtWtWorkspaceTitle -Context ([EdtContext]@{ ProjectName = 'proj'; Branch = 'TASK-5' }) | Should -Be 'proj-TASK-5'
            Get-EdtWtWorkspaceTitle -Context ([EdtContext]@{ ProjectName = 'proj'; Branch = 'bugfix/TASK-6' }) | Should -Be 'proj-bugfix-TASK-6'
            Get-EdtWtWorkspaceTitle -Context ([EdtContext]@{ ProjectName = 'proj'; Branch = 'HEAD'; WorktreeName = 'feature-T-7' }) | Should -Be 'proj-T-7'
            Get-EdtWtWorkspaceTitle -Context ([EdtContext]@{ ProjectName = 'proj'; Project = ([EdtProjectDef]@{ ref_branch = 'pre-prod' }) }) -WorkspaceDir 'D:\ws\proj\_reference' | Should -Be 'proj-pre-prod'
            Get-EdtWtWorkspaceTitle -Context ([EdtContext]@{ ProjectName = 'proj'; Project = ([EdtProjectDef]@{ ref_branch = 'develop' }) }) -WorkspaceDir 'D:\ws\proj\_reference.building' | Should -Be 'proj-develop'
        }
    }

    It 'Set-EdtWtWorkspaceName записывает WORKSPACE_NAME и сохраняет прочие настройки' {
        $ws = Join-Path $script:Root ('wsname_' + [guid]::NewGuid().ToString('N'))
        $settings = Join-Path $ws '.metadata\.plugins\org.eclipse.core.runtime\.settings'
        New-Item -ItemType Directory -Force -Path $settings | Out-Null
        $idePrefs = Join-Path $settings 'org.eclipse.ui.ide.prefs'
        [System.IO.File]::WriteAllText($idePrefs, "keep=true`r`nWORKSPACE_NAME=old`r`n", [System.Text.Encoding]::Latin1)

        InModuleScope EdtWorktree -Parameters @{ w = $ws } {
            param($w)
            $ctx = [EdtContext]@{ ProjectName = 'myproj'; Branch = 'feature/TASK-10' }
            $title = Get-EdtWtWorkspaceTitle -Context $ctx -WorkspaceDir $w
            Set-EdtWtWorkspaceName -WorkspaceDir $w -Title $title
        }

        $content = [System.IO.File]::ReadAllText($idePrefs, [System.Text.Encoding]::Latin1)
        $content | Should -Match 'WORKSPACE_NAME=myproj-TASK-10'
        $content | Should -Match 'keep=true'
        $content | Should -Match 'eclipse\.preferences\.version=1'
    }

    It 'Copy-EdtWtPreferences устанавливает WORKSPACE_NAME по шаблону даже при наличии WORKSPACE_NAME в .epf' {
        $ws = Join-Path $script:Root ('wsepf_' + [guid]::NewGuid().ToString('N'))
        $epf = Join-Path $script:Root ('epfname_' + [guid]::NewGuid().ToString('N') + '.epf')
        $lines = @(
            'file_export_version=3.0'
            '/instance/org.eclipse.ui.ide/WORKSPACE_NAME=sample-foreign-task'
            '/instance/org.eclipse.ui.editors/currentLineColor=1,2,3'
        )
        [System.IO.File]::WriteAllText($epf, (($lines -join "`r`n") + "`r`n"), [System.Text.Encoding]::Latin1)

        InModuleScope EdtWorktree -Parameters @{ w = $ws; e = $epf } {
            param($w, $e)
            $ctx = [EdtContext]@{ ProjectName = 'myproj'; Branch = 'feature/TASK-99' }
            Copy-EdtWtPreferences -Context $ctx -WorkspaceDir $w -SourceDir $e 6>$null | Out-Null
        }

        $idePrefs = Join-Path $ws '.metadata\.plugins\org.eclipse.core.runtime\.settings\org.eclipse.ui.ide.prefs'
        Test-Path -LiteralPath $idePrefs | Should -BeTrue
        $content = [System.IO.File]::ReadAllText($idePrefs, [System.Text.Encoding]::Latin1)
        $content | Should -Match 'WORKSPACE_NAME=myproj-TASK-99'
        $content | Should -Not -Match 'sample-foreign-task'
    }

    It 'Copy-EdtWtPreferences переопределяет чужой WORKSPACE_NAME при копировании из каталога-донора' {
        $donor = Join-Path $script:Root ('donor_' + [guid]::NewGuid().ToString('N'))
        $donorSettings = Join-Path $donor '.metadata\.plugins\org.eclipse.core.runtime\.settings'
        New-Item -ItemType Directory -Force -Path $donorSettings | Out-Null
        $donorIde = Join-Path $donorSettings 'org.eclipse.ui.ide.prefs'
        [System.IO.File]::WriteAllText($donorIde, "WORKSPACE_NAME=sample-foreign-task`r`neclipse.preferences.version=1`r`n", [System.Text.Encoding]::Latin1)

        $ws = Join-Path $script:Root ('wsdonor_' + [guid]::NewGuid().ToString('N'))
        InModuleScope EdtWorktree -Parameters @{ w = $ws; d = $donor } {
            param($w, $d)
            $ctx = [EdtContext]@{ ProjectName = 'myproj'; Branch = 'feature/TASK-88' }
            Copy-EdtWtPreferences -Context $ctx -WorkspaceDir $w -SourceDir $d 6>$null | Out-Null
        }

        $idePrefs = Join-Path $ws '.metadata\.plugins\org.eclipse.core.runtime\.settings\org.eclipse.ui.ide.prefs'
        $content = [System.IO.File]::ReadAllText($idePrefs, [System.Text.Encoding]::Latin1)
        $content | Should -Match 'WORKSPACE_NAME=myproj-TASK-88'
        $content | Should -Not -Match 'sample-foreign-task'
    }
}

Describe 'Test-EdtWtReferenceFreshness' -Tag 'Slow' {
    It 'считает отставание эталона от remote-ветки клона и предупреждает' {
        $ctx = InModuleScope EdtWorktree -Parameters @{ repo = $script:Repo } { param($repo) Get-EdtWtContext -Path $repo -ProjectName 'p' }
        New-Item -ItemType Directory -Force -Path $ctx.ReferenceDir | Out-Null
        $head = git -C $script:Repo rev-parse HEAD
        [ordered]@{ branch = 'develop'; commit = $head; built_at = (Get-Date).ToString('o') } | ConvertTo-Json |
            Set-Content -LiteralPath (Join-Path $ctx.ReferenceDir '.edtwt-reference.json') -Encoding UTF8
        InModuleScope EdtWorktree -Parameters @{ c = $ctx } { param($c) Test-EdtWtReferenceFreshness -Context $c -Quiet } | Should -Be 0

        & $script:PushRemoteCommit 'later.txt'
        git -C $script:Repo fetch -q origin 2>&1 | Out-Null
        $out = InModuleScope EdtWorktree -Parameters @{ c = $ctx } { param($c) Test-EdtWtReferenceFreshness -Context $c 6>&1 }
        @($out | Where-Object { $_ -is [int] }) | Should -Be @(1)
        ($out | Out-String) | Should -Match 'отстал от origin/develop на 1'
        git -C $script:Repo merge -q --ff-only origin/develop 2>&1 | Out-Null
    }

    It 'эталон без отметки сборки: предупреждение и $null' {
        $ctx = InModuleScope EdtWorktree -Parameters @{ repo = $script:Repo } { param($repo) Get-EdtWtContext -Path $repo -ProjectName 'p' }
        Remove-Item -LiteralPath (Join-Path $ctx.ReferenceDir '.edtwt-reference.json') -Force -ErrorAction SilentlyContinue
        $out = InModuleScope EdtWorktree -Parameters @{ c = $ctx } { param($c) Test-EdtWtReferenceFreshness -Context $c 6>&1 }
        ($out | Out-String) | Should -Match 'нет отметки сборки'
        @($out | Where-Object { $_ -is [int] }).Count | Should -Be 0
    }
}

Describe 'Прогрев: ошибки git, непрерывный замок и атомарное клонирование (B4, B8, B14)' {
    BeforeEach {
        if (Test-Path -LiteralPath (Join-Path $script:Wss 'p')) {
            Remove-Item -LiteralPath (Join-Path $script:Wss 'p') -Recurse -Force
        }
        Mock -ModuleName EdtWorktree -CommandName Get-EdtWtWorkspaceProcesses -MockWith { @() }
        Mock -ModuleName EdtWorktree -CommandName Stop-EdtWtProcesses -MockWith { 0 }
        Mock -ModuleName EdtWorktree -CommandName Invoke-EdtWtCli -MockWith {
            New-Item -ItemType Directory -Force -Path $WorkspaceDir | Out-Null
            foreach ($n in @('cf', 'cfe_a')) {
                $v = Join-Path $WorkspaceDir ".metadata\.plugins\com._1c.g5.v8.dt.validation\project\$n"
                New-Item -ItemType Directory -Force -Path (Join-Path $v 'index'), (Join-Path $v 'cache') | Out-Null
                Set-Content -LiteralPath (Join-Path $v 'index\segments_1') -Value 'x'
                Set-Content -LiteralPath (Join-Path $v 'cache\object_checkid_cache') -Value 'x'
            }
        }
    }

    It 'B4: отсутствие remote/ref_branch бросает EdtGitException и не пересобирает эталон' {
        New-Item -ItemType Directory -Force -Path $script:RefDir | Out-Null
        Set-Content -LiteralPath (Join-Path $script:RefDir 'marker.txt') -Value 'old'
        Mock -ModuleName EdtWorktree -CommandName Invoke-EdtWtGit -MockWith {
            if ($args -contains 'show-ref' -and ($args -join ' ') -match 'refs/remotes/origin/develop') {
                $global:LASTEXITCODE = 1
                return @()
            }
            & git -c core.quotepath=false @args
        }
        $caught = InModuleScope EdtWorktree {
            try {
                Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false 6>&1 | Out-Null
                return 'NO_THROW'
            } catch {
                return $_.Exception.GetType().Name
            }
        }
        $caught | Should -Be 'EdtGitException'
        Should -Invoke Invoke-EdtWtCli -ModuleName EdtWorktree -Times 0 -Exactly
        Test-Path -LiteralPath (Join-Path $script:RefDir 'marker.txt') | Should -BeTrue
    }

    It 'B8: вторая конкурентная сборка сразу получает EdtLockException без обновления клона и сборки' {
        $lockPath = Join-Path (Split-Path -Parent $script:RefDir) '.edtwt-warmup.lock'
        $held = InModuleScope EdtWorktree -Parameters @{ lp = $lockPath } {
            param($lp) Enter-EdtWtFileLock -Path $lp -Description 'other'
        }
        Mock -ModuleName EdtWorktree -CommandName Update-EdtWtBranch -MockWith {
            [PSCustomObject]@{ Success = $true; Message = 'ok' }
        }
        try {
            $caught = InModuleScope EdtWorktree {
                try {
                    Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false 6>&1 | Out-Null
                    return 'NO_THROW'
                } catch {
                    return $_.Exception.GetType().Name
                }
            }
            $caught | Should -Be 'EdtLockException'
            Should -Invoke Update-EdtWtBranch -ModuleName EdtWorktree -Times 0 -Exactly
            Should -Invoke Invoke-EdtWtCli -ModuleName EdtWorktree -Times 0 -Exactly
        } finally {
            InModuleScope EdtWorktree -Parameters @{ h = $held; lp = $lockPath } {
                param($h, $lp) Exit-EdtWtFileLock -Handle $h -Path $lp
            }
        }
    }

    It 'B8: замок берётся один раз и держится непрерывно через Update-EdtWtBranch и Invoke-EdtWtSafeWarmup' {
        $lockPath = Join-Path (Split-Path -Parent $script:RefDir) '.edtwt-warmup.lock'
        $script:LockHeldInGit = $false
        $script:LockHeldInCli = $false
        $script:EnterCount = 0
        $script:ExitCount = 0

        Mock -ModuleName EdtWorktree -CommandName Enter-EdtWtFileLock -MockWith {
            $script:EnterCount++
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path) | Out-Null
            return [System.IO.File]::Open($Path, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        }
        Mock -ModuleName EdtWorktree -CommandName Exit-EdtWtFileLock -MockWith {
            $script:ExitCount++
            if ($null -ne $Handle) { $Handle.Dispose() }
            if ($Path -and [System.IO.File]::Exists($Path)) { [System.IO.File]::Delete($Path) }
        }
        Mock -ModuleName EdtWorktree -CommandName Update-EdtWtBranch -MockWith {
            $script:LockHeldInGit = try {
                $s = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
                $s.Dispose(); $false
            } catch [System.IO.IOException] { $true }
            [PSCustomObject]@{ Success = $true; Message = 'ok' }
        }
        Mock -ModuleName EdtWorktree -CommandName Invoke-EdtWtCli -MockWith {
            $script:LockHeldInCli = try {
                $s = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
                $s.Dispose(); $false
            } catch [System.IO.IOException] { $true }
            New-Item -ItemType Directory -Force -Path $WorkspaceDir | Out-Null
            foreach ($n in @('cf', 'cfe_a')) {
                $v = Join-Path $WorkspaceDir ".metadata\.plugins\com._1c.g5.v8.dt.validation\project\$n"
                New-Item -ItemType Directory -Force -Path (Join-Path $v 'index'), (Join-Path $v 'cache') | Out-Null
                Set-Content -LiteralPath (Join-Path $v 'index\segments_1') -Value 'x'
                Set-Content -LiteralPath (Join-Path $v 'cache\object_checkid_cache') -Value 'x'
            }
        }

        InModuleScope EdtWorktree { Invoke-EdtWorktreeWarmup -ProjectName 'p' -Confirm:$false 6>&1 | Out-Null }
        $script:LockHeldInGit | Should -BeTrue
        $script:LockHeldInCli | Should -BeTrue
        $script:EnterCount | Should -Be 1
        $script:ExitCount | Should -Be 1
    }

    It 'B8: Invoke-EdtWtSafeWarmup -SkipLock работает при уже захваченном замке' {
        $ctx = InModuleScope EdtWorktree -Parameters @{ repo = $script:Repo } { param($repo) Get-EdtWtContext -Path $repo -ProjectName 'p' }
        $lockPath = Join-Path (Split-Path -Parent $ctx.ReferenceDir) '.edtwt-warmup.lock'
        $held = InModuleScope EdtWorktree -Parameters @{ lp = $lockPath } {
            param($lp) Enter-EdtWtFileLock -Path $lp -Description 'caller'
        }
        try {
            InModuleScope EdtWorktree -Parameters @{ c = $ctx } {
                param($c)
                Invoke-EdtWtSafeWarmup -Context $c -SkipLock -Build {
                    param($dir)
                    New-Item -ItemType Directory -Force -Path $dir | Out-Null
                    Set-Content -LiteralPath (Join-Path $dir 'ok.txt') -Value 'yes'
                }
            }
            Test-Path -LiteralPath (Join-Path $ctx.ReferenceDir 'ok.txt') | Should -BeTrue
            Test-Path -LiteralPath $lockPath | Should -BeTrue
        } finally {
            InModuleScope EdtWorktree -Parameters @{ h = $held; lp = $lockPath } {
                param($h, $lp) Exit-EdtWtFileLock -Handle $h -Path $lp
            }
        }
    }

    It 'B14: Initialize-EdtWtWorkspace клонирует в .cloning, убирает старый остаток и переименовывает в целевой каталог' {
        $ctx = InModuleScope EdtWorktree -Parameters @{ repo = $script:Repo } { param($repo) Get-EdtWtContext -Path $repo -ProjectName 'p' }
        $wsTarget = Join-Path $script:Wss 'p\ws_atomic_ok'
        $wsCloning = "$wsTarget.cloning"
        $ctx.WorkspaceDir = $wsTarget
        New-Item -ItemType Directory -Force -Path $ctx.ReferenceDir, $wsCloning | Out-Null
        Set-Content -LiteralPath (Join-Path $ctx.ReferenceDir 'ref.txt') -Value 'fresh'
        Set-Content -LiteralPath (Join-Path $wsCloning 'stale.txt') -Value 'old'

        $script:SeenDest = ''
        $script:StaleExistedDuringCopy = $true
        Mock -ModuleName EdtWorktree -CommandName Invoke-EdtWtRobocopy -MockWith {
            $script:SeenDest = $Destination
            $script:StaleExistedDuringCopy = Test-Path -LiteralPath (Join-Path $Destination 'stale.txt')
            New-Item -ItemType Directory -Force -Path $Destination | Out-Null
            Set-Content -LiteralPath (Join-Path $Destination 'ref.txt') -Value 'fresh'
            return 1
        }

        $res = InModuleScope EdtWorktree -Parameters @{ c = $ctx } {
            param($c) Initialize-EdtWtWorkspace -Context $c -Confirm:$false 6>$null
        }
        $res | Should -BeTrue
        $script:SeenDest | Should -Be $wsCloning
        $script:StaleExistedDuringCopy | Should -BeFalse
        Test-Path -LiteralPath $wsCloning | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $wsTarget 'ref.txt') | Should -BeTrue
    }

    It 'B14: при ошибке robocopy временный .cloning удаляется, а целевой каталог не создаётся' {
        $ctx = InModuleScope EdtWorktree -Parameters @{ repo = $script:Repo } { param($repo) Get-EdtWtContext -Path $repo -ProjectName 'p' }
        $wsTarget = Join-Path $script:Wss 'p\ws_atomic_fail'
        $wsCloning = "$wsTarget.cloning"
        $ctx.WorkspaceDir = $wsTarget
        New-Item -ItemType Directory -Force -Path $ctx.ReferenceDir | Out-Null

        Mock -ModuleName EdtWorktree -CommandName Invoke-EdtWtRobocopy -MockWith {
            New-Item -ItemType Directory -Force -Path $Destination | Out-Null
            Set-Content -LiteralPath (Join-Path $Destination 'partial.txt') -Value 'half'
            return 16
        }

        {
            InModuleScope EdtWorktree -Parameters @{ c = $ctx } {
                param($c) Initialize-EdtWtWorkspace -Context $c -Confirm:$false 6>$null
            }
        } | Should -Throw '*robocopy*ExitCode 16*'

        Test-Path -LiteralPath $wsCloning | Should -BeFalse
        Test-Path -LiteralPath $wsTarget | Should -BeFalse
    }
}
