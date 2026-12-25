BeforeAll {
    . (Join-Path $PSScriptRoot 'TestHelpers.ps1')
    $script:TestCfg = Enter-EdtWtTestConfig
}

AfterAll {
    Exit-EdtWtTestConfig -State $script:TestCfg
}

BeforeAll {
    Import-Module (Get-EdtWtTestModulePath) -Force
}

Describe 'Invoke-EdtWtGit и кодировка вывода Git' {
    BeforeAll {
        $script:TempDir = Join-Path ([System.IO.Path]::GetTempPath()) ('git_test_' + [guid]::NewGuid().ToString('N') + '\Проект с пробелами\demo-test')
        New-Item -ItemType Directory -Path $script:TempDir -Force | Out-Null
        Push-Location -LiteralPath $script:TempDir
        try {
            git init -q
            git config user.email "test@test.com"
            git config user.name "Test"
            git checkout -q -b "feature/тестовая-ветка" 2>$null
            git commit --allow-empty -m "init" -q
        } finally {
            Pop-Location
        }
    }

    AfterAll {
        if (Test-Path -LiteralPath $script:TempDir) {
            # Удаляем корневую временную папку
            $root = Split-Path (Split-Path $script:TempDir)
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    It 'Invoke-EdtWtGit возвращает путь с кириллицей без искажения кодировки' {
        Push-Location -LiteralPath $script:TempDir
        try {
            $topLevel = & (Get-Module EdtWorktree) {
                Invoke-EdtWtGit rev-parse --show-toplevel 2>$null
            }
            $topLevel | Should -Not -BeNullOrEmpty
            # Проверяем, что в строке нет кракозябр от CP866 (байты D0 98 как ╨Ш)
            $topLevel | Should -Not -Match '╨'
            $topLevel | Should -Match 'Проект с пробелами'
        } finally {
            Pop-Location
        }
    }

    It 'Invoke-EdtWtGit возвращает имя ветки с кириллицей без искажения' {
        Push-Location -LiteralPath $script:TempDir
        try {
            $branch = & (Get-Module EdtWorktree) {
                Invoke-EdtWtGit rev-parse --abbrev-ref HEAD 2>$null
            }
            $branch | Should -Be 'feature/тестовая-ветка'
        } finally {
            Pop-Location
        }
    }

    It 'Invoke-EdtWtGit корректно сохраняет LASTEXITCODE при ошибке' {
        & (Get-Module EdtWorktree) {
            Invoke-EdtWtGit show-ref --verify --quiet "refs/heads/nonexistent_test_branch"
        }
        $LASTEXITCODE | Should -Be 1
    }
}

Describe 'Invoke-EdtWtRobocopy и ограничение повторов (B15)' {
    It 'передаёт в robocopy ограниченные /R:2 и /W:1 по умолчанию' {
        $captured = [System.Collections.Generic.List[string]]::new()
        Mock -ModuleName EdtWorktree -CommandName robocopy -MockWith {
            foreach ($a in $args) { $captured.Add([string]$a) }
            $global:LASTEXITCODE = 1
        }
        $rc = InModuleScope EdtWorktree {
            Invoke-EdtWtRobocopy -Source 'C:\src' -Destination 'C:\dst'
        }
        $rc | Should -Be 1
        $captured | Should -Contain '/R:2'
        $captured | Should -Contain '/W:1'
    }

    It 'уважает явно заданные -RetryCount и -RetryWaitSec' {
        $captured = [System.Collections.Generic.List[string]]::new()
        Mock -ModuleName EdtWorktree -CommandName robocopy -MockWith {
            foreach ($a in $args) { $captured.Add([string]$a) }
            $global:LASTEXITCODE = 0
        }
        $rc = InModuleScope EdtWorktree {
            Invoke-EdtWtRobocopy -Source 'C:\src' -Destination 'C:\dst' -RetryCount 3 -RetryWaitSec 2
        }
        $rc | Should -Be 0
        $captured | Should -Contain '/R:3'
        $captured | Should -Contain '/W:2'
    }
}
