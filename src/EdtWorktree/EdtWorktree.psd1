@{
    RootModule           = 'EdtWorktree.psm1'
    ModuleVersion        = '5.0.0'
    GUID                 = '8f3b6f41-9d8a-4f2e-9a7c-2c6d1b5a4e10'
    Author               = 'Balter'
    Description          = 'Управление рабочими областями 1C:EDT для git worktree: прогрев эталона, клонирование, синхронизация, запуск IDE.'
    PowerShellVersion    = '7.4'
    CompatiblePSEditions = @('Core')
    Copyright            = '(c) 2026 gidragir'

    FunctionsToExport    = @(
        'Invoke-EdtCommand'
    )

    CmdletsToExport      = @()
    VariablesToExport    = @()

    AliasesToExport      = @(
        'edt'
    )

    PrivateData          = @{
        PSData = @{
            Tags         = @('1C', 'EDT', 'git-worktree', 'Windows', 'PSEdition_Core')
            ProjectUri   = 'https://github.com/gidragir/edt-worktree'
            LicenseUri   = 'https://github.com/gidragir/edt-worktree/blob/main/LICENSE'
            ReleaseNotes = 'https://github.com/gidragir/edt-worktree/blob/main/CHANGELOG.md'
        }
    }
}
