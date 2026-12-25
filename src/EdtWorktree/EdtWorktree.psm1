# ==============================================================================
# EdtWorktree v5.0 - управление рабочими областями 1C:EDT для git worktree
# ==============================================================================
# Единый загрузчик модуля: константы и строгий порядок слоёв:
# Classes -> Services -> Commands -> Cli -> Public
# ==============================================================================

Set-StrictMode -Version Latest

$script:EdtWtModuleRoot = $PSScriptRoot

# Константы структуры эталона и блокировок (единственный владелец).
$script:EdtWtReferenceDirName = '_reference'
$script:EdtWtReferenceBuildingSuffix = '.building'
$script:EdtWtReferencePreviousSuffix = '.previous'
$script:EdtWtReferenceFailedSuffix = '.failed'
$script:EdtWtWarmupLockName = '.edtwt-warmup.lock'

# Отметки в корне рабочей области эталона (в ветки не копируются).
$script:EdtWtReferenceStampName = '.edtwt-reference.json'
$script:EdtWtSourceTimesName = '.edtwt-source-times.tsv'
$script:EdtWtValidationReportName = 'warmup_validation.tsv'

# Портативные настройки IDE, переносимые между рабочими областями.
# Порты MCP, инфобазы и публикации сюда намеренно не входят.
$script:EdtWtPortablePrefs = @(
    'org.eclipse.ui.workbench.prefs'
    'org.eclipse.ui.prefs'
    'org.eclipse.ui.ide.prefs'
    'org.eclipse.ui.editors.prefs'
    'org.eclipse.ui.navigator.prefs'
    'org.eclipse.ui.genericeditor.prefs'
    'org.eclipse.e4.ui.css.swt.theme.prefs'
    'org.eclipse.e4.ui.workbench.renderers.swt.prefs'
    'org.eclipse.egit.ui.prefs'
    'com._1c.g5.v8.dt.theming.ui.prefs'
    'com._1c.g5.v8.dt.bsl.ui.prefs'
    'com._1c.g5.v8.dt.compare.ui.prefs'
    'com._1c.g5.v8.dt.navigator.ui.navigator.prefs'
    'com._1c.g5.v8.dt.right.ql.ui.prefs'
    'com._1c.g5.v8.dt.ui.language.prefs'
    'com._1c.g5.v8.dt.ui.validation.prefs'
    'com.e1c.edt.ai.ui.prefs'
)

# <build:files>
$script:EdtWtLoadFiles = @(
    'Classes\Types.ps1'
    'Classes\Exceptions.ps1'
    'Services\Common.ps1'
    'Services\Interaction.ps1'
    'Services\Git.ps1'
    'Services\Config.ps1'
    'Services\Eclipse.ps1'
    'Services\Edt.ps1'
    'Services\Project.ps1'
    'Services\Workspace.ps1'
    'Services\Mcp.ps1'
    'Services\Install.ps1'
    'Commands\Worktree.ps1'
    'Commands\Warmup.ps1'
    'Commands\Project.ps1'
    'Commands\Config.ps1'
    'Commands\Mcp.ps1'
    'Commands\Vrunner.ps1'
    'Commands\Self.ps1'
    'Cli\CommandTable.ps1'
    'Cli\Parser.ps1'
    'Cli\Output.ps1'
    'Cli\Help.ps1'
    'Cli\Completers.ps1'
    'Public\Invoke-EdtCommand.ps1'
)
foreach ($rel in $script:EdtWtLoadFiles) {
    $filePath = Join-Path $PSScriptRoot $rel
    try {
        . $filePath
    } catch {
        throw "Не удалось загрузить ${rel}: $($_.Exception.Message)"
    }
}
# </build:files>

Set-Alias -Name edt -Value Invoke-EdtCommand

Register-EdtWtCompleters
