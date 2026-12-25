function Show-EdtWtUsage {
    <#
      Краткая справка команды edt.
    #>
    [CmdletBinding()]
    param()

    Write-Host @'
edt <подкоманда> [аргументы] [ключи]

Первые шаги:
  edt setup                             Задать каталоги, найти EDT, зарегистрировать клоны.
         Без диалога: -ReposRoot <путь> -WorktreesRoot <путь> -WorkspacesRoot <путь>
         Ключи: -NoProjects (не предлагать регистрацию), -WhatIf, -Yes
  edt doctor                            Проверить окружение и проекты; у каждой проблемы
         указана команда исправления. Код возврата 1 при ошибках.

Проекты:
  project list [проект]                 Таблица проектов: ветка, расширения, эталон.
  project add [имя]                     Зарегистрировать клон из repos_root (без имени - все
         новые). Без диалога: -Extensions all|none|<имена>, -RefBranch <ветка>, -CfProject <путь>
  project ext <проект> [+имя] [-имя]    Рабочие расширения: без правок - список с отметками,
         с правками (+cfe_new -cfe_old) - без диалога.
  project set <проект> -RefBranch <ветка> | -CfProject <путь> | -McpName <имя>
         -McpName - имя MCP-сервера проекта для mcp sync (по умолчанию edt-<проект>).
  project remove <проект>               Убрать из конфига (файлы не удаляются).

Работа:
  open   [проект ветка]                 Открыть рабочую область и запустить IDE.
         Без аргументов берётся текущий каталог worktree. Ветка без слеша получает
         префикс git.branch_prefix (feature/), недостающий worktree создаётся.
         Ключи: -Refresh, -NoGui, -WhatIf, -Yes
         -McpPort <порт|auto> - порт EDT-MCP области: хранится в её настройках и переживает
         -Refresh; auto берёт свободный из mcp.port_range. Без ключа порт не трогается.
         -Wait - вернуться, когда MCP отвечает и все проекты ready (-Timeout <сек>,
         по умолчанию 600). Открытую область -Wait только ждёт; -Refresh -Wait закрывает
         её IDE и пересобирает область.

  new    [проект] <ветка>               Создать git worktree ветки и вывести его путь; рабочую
         область и IDE не трогает. Файлы копируются из клона вместе с датами (edt open
         не выравнивает их заново), затем дописываются отличия ветки; если клон не
         подходит (assume-unchanged, skip-worktree, подмодули, fsmonitor) - обычная
         выгрузка. Без проекта - проект текущего каталога. Ветка без слеша получает
         префикс git.branch_prefix. Ключи: -Base <ссылка> (от чего создать новую ветку,
         по умолчанию <remote>/<ref_branch>), -WhatIf

  warmup [проект]                       Подтянуть ref_branch клона, собрать эталон (build,
         validate) рядом с прежним и заменить его только полностью собранным.
         Занятый эталон не трогается. Ключи: -SkipGit (без fetch), -WhatIf, -Yes

  add    <расширения>                   Подключить расширения к рабочей области текущего
         worktree. Имена: cfe_x или относительный путь. Ключи: -NoGui, -WhatIf, -Yes

  remove [проект] [ветка]               Удалить рабочую область и git worktree.
         Ключи: -WhatIf, -Yes

  status [проект]                       Что открыто и какими процессами занято.

  mcp    [list] [проект]                Адреса MCP-серверов областей: порт, URL, состояние
         (ready, loading, no-mcp, conflict, unknown, closed), worktree. Ключ: -Json

  mcp    sync                           Записать адреса областей, чей worktree лежит в
         каталоге, в его .mcp.json; прочие серверы и поля сохраняются. Отслеживаемый git
         файл не меняется. Ключи: -Path <каталог>, -As <имя> (когда область одна),
         -WhatIf, -Yes

  update [проекты]                      Подтянуть ref_branch клона и пересобрать эталоны.
         Для запуска по расписанию: занятые и конфликтные проекты пропускаются,
         эталон, уже собранный с текущего коммита, не пересобирается.
         Ключи: -SkipGit, -WhatIf, -Yes

  vr     <аргументы vrunner>            Запустить vrunner в текущем worktree.
         Вызывать из каталога worktree. Аргументы уходят в vrunner как есть,
         код возврата vrunner сохраняется.
         Настройки базы: autumn-properties.json в корне worktree (не меняется).
         Рабочая область EDT этого worktree передаётся через VRUNNER_EDT_WORKSPACE,
         VRUNNER_EDT_PATH, VRUNNER_EDT_VMARGS, VRUNNER_EDT_TIMEOUT; уже заданные
         вами VRUNNER_EDT_* не перезаписываются.
         cf load и cfe load идут с --increment (инкрементальная загрузка).
         Ключ: -Full - полная загрузка (первая загрузка в пустую базу, сомнения
         в рассинхроне); в vrunner не передаётся.
         Нужна область: если её нет, выполните edt open -NoGui.

Настройка и обслуживание:
  config [show | path | set <ключ> <значение>]
         Показать настройки, путь к config.json, изменить один ключ
         (например edt config set edt.max_heap 16g; null сбрасывает значение).
         mcp.port_range - порты для -McpPort auto (по умолчанию 32911-32999).
         edt.prefs_source - экспорт настроек EDT (.epf) или рабочая область-донор:
         настройки применяются к эталону и к каждой рабочей области ветки.
  self-update                           Обновить модуль способом, подходящим виду установки
         (PowerShell Gallery, zip выпуска, git pull для dev-клона).
  uninstall [-Purge]                    Убрать модуль и shim edt из PATH; конфиг, клоны и
         рабочие области не трогаются. -Purge удаляет и конфиг (для dev-клона без
         незафиксированных изменений - и сам клон). Ключи: -WhatIf, -Yes

Ключи пишутся как -NoGui или --no-gui. Изменяющие команды понимают -WhatIf
(--dry-run) и -Yes (без вопросов).

Примеры:
  edt project add my-project
  edt project ext my-project +cfe_ad -cfe_old
  edt open my-project TASK-123
  edt open -NoGui                       открыть текущий worktree без IDE
  edt open -McpPort auto -Wait          свой порт MCP и ожидание готовности
  edt mcp sync -As 1c-mcp-edt           адрес MCP области - в .mcp.json каталога
  edt new my-project TASK-123           только worktree, без области и IDE
  edt warmup my-project
  edt add cfe_esf
  edt remove TASK-123 -WhatIf
  edt vr cf load src/cf                 инкрементально
  edt vr cf load src/cf -Full           полностью
  edt status | Where-Object Locked -eq 'LOCK'

Подробно: Get-Help Invoke-EdtCommand -Full
'@
}
