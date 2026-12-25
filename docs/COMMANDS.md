# Команды edt

Шаблоны вызовов для рабочих областей 1C:EDT. Плейсхолдеры: `$project` — имя
проекта (папка клона в `repos_root`), `$branch` — ветка задачи (`TASK-123`
превращается в `feature/TASK-123`, полное имя вроде `bugfix/x` берётся как есть),
`$extension` — имя папки расширения (`cfe_ad`) или путь относительно клона,
`$path` — каталог, в котором лежит `.mcp.json`.

Коды возврата CLI: `0` — успех, `1` — ошибка выполнения (для `edt doctor` —
найдена проблема `Fail`), `2` — ошибка вызова (`[EdtUsageException]`:
неизвестная команда, неверный ключ или аргументы); для `edt vr` возвращается
код выхода `vrunner`.

При `CI=true` (или перенаправленном вводе) включается неинтерактивный режим:
команды, требующие подтверждения, без `-Yes` (`-y`) завершаются ошибкой (код
`1`) с подсказкой повторить вызов с `-Yes`.

## Установить
Ставит модуль из zip выпуска GitHub и shim edt в PATH, запускает мастер настройки
```snippet-template
irm https://github.com/gidragir/edt-worktree/releases/latest/download/install.ps1 | iex
```

## Установить из PowerShell Gallery
Основной способ; shim и PATH настраивает затем `edt setup`
```snippet-template
Install-PSResource EdtWorktree
```

## Первичная настройка
Каталоги клонов, worktree и рабочих областей, поиск EDT, регистрация клонов
```snippet-template
edt setup
```

## Настройка без диалога
Для скриптов и агентов: каталоги задаются ключами, проекты не предлагаются
```snippet-template
edt setup -ReposRoot D:\projects -WorktreesRoot D:\projects\worktree -WorkspacesRoot D:\workspaces -NoProjects
```

## Проверить окружение
Ищет проблемы окружения и проектов и печатает команды исправления
```snippet-template
edt doctor
```

## Проверить окружение в JSON
Возвращает JSON-массив проверок (Ok/Warn/Fail); при наличии Fail код возврата 1
```snippet-template
edt doctor --json
```

## Список проектов
Эталонная ветка, ветка клона, рабочие расширения, наличие эталона
```snippet-template
edt project list
```

## Список проектов в JSON
Для скриптов: JSON-массив зарегистрированных проектов
```snippet-template
edt project list --json
```

## Зарегистрировать проект
Находит конфигурацию и расширения в клоне, расширения выбираются номерами
```snippet-template
edt project add $project
```

## Зарегистрировать все клоны
Проходит по всем незарегистрированным клонам в repos_root
```snippet-template
edt project add
```

## Зарегистрировать без диалога
Для неинтерактивного запуска: расширения all, none или список имён
```snippet-template
edt project add $project -Extensions all -RefBranch develop
```

## Рабочие расширения
Список найденных расширений с отметками, ввод номеров заменяет набор
```snippet-template
edt project ext $project
```

## Добавить или убрать расширение
Без диалога: плюс включает расширение в эталон, минус выключает
```snippet-template
edt project ext $project +$extension
```

## Сменить эталонную ветку
Эталон будет собираться с другой ветки клона
```snippet-template
edt project set $project -RefBranch develop
```

## Убрать проект
Удаляет проект из конфига, клон и области остаются на диске
```snippet-template
edt project remove $project
```

## Прогреть эталон
Подтягивает эталонную ветку клона, собирает и проверяет эталон рядом с прежним
```snippet-template
edt warmup $project
```

## Прогреть без git
Собирает эталон из текущего состояния клона, без fetch
```snippet-template
edt warmup $project -SkipGit
```

## Настройки IDE из экспорта
Экспорт .epf применяется к эталону и рабочим областям веток
```snippet-template
edt config set edt.prefs_source $epf
```

## Открыть задачу
Создаёт worktree (при сбое git fetch продолжает офлайн с предупреждением и коммитом базы) и область из эталона, запускает IDE
```snippet-template
edt open $project $branch
```

## Создать только worktree
Быстро, копией файлов клона с датами (офлайн-устойчиво при недоступном remote); с `-NoGui` или `-NoOpen` область и IDE не трогает, печатает путь
```snippet-template
edt new $project $branch -NoGui
```

## Новая ветка от указанной
Без `-Base` ветка создаётся от `<remote>/<ref_branch>`
```snippet-template
edt new $project $branch -Base origin/develop
```

## Открыть текущую
Из каталога worktree, проект и ветка не нужны
```snippet-template
edt open
```

## Без IDE
Готовит область молча, без запуска графической оболочки
```snippet-template
edt open $project $branch -NoGui
```

## Пересобрать область
Удаляет область и клонирует заново из эталона
```snippet-template
edt open $project $branch -Refresh
```

## Проверить план
Печатает будущие действия, ничего не изменяя на диске
```snippet-template
edt open $project $branch -Refresh -WhatIf
```

## Свой порт MCP
Порт EDT-MCP записывается в область и переживает -Refresh; auto оставляет прежний, а если он занят другой областью или процессом, берёт свободный из mcp.port_range
```snippet-template
edt open $project $branch -McpPort auto
```

## Дождаться MCP
Возвращается, когда MCP отвечает и все проекты ready; открытую область только ждёт, с -Refresh закрывает IDE и пересобирает
```snippet-template
edt open $project $branch -McpPort auto -Wait -Timeout 900
```

## Подключить расширение
Доимпорт в область текущего worktree, IDE перезапускается автоматически
```snippet-template
edt add $extension
```

## Удалить область
Убирает рабочую область и git worktree завершённой задачи (отказывается при незафиксированных изменениях или недостижимых коммитах)
```snippet-template
edt remove $project $branch
```

## Удалить молча
Без подтверждения (обязательно в неинтерактивном режиме / при CI=true)
```snippet-template
edt remove $project $branch -Yes
```

## Удалить с несохранёнными правками
Принудительно удаляет worktree вместе с незафиксированными изменениями и недостижимыми коммитами
```snippet-template
edt remove $project $branch -DiscardChanges -Yes
```

## Показать области
Список областей, их путей и занявших процессов
```snippet-template
edt status
```

## Показать области в JSON
Глобальный --json / -Json поддерживается в начале или конце команды (status, mcp, project list, config, doctor); логи уходят в stderr, stdout содержит только JSON
```snippet-template
edt --json status $project
```

## Занятые области
Только те, что заблокированы работающей IDE (для PowerShell-конвейера используйте `-Json | ConvertFrom-Json`)
```snippet-template
edt status $project -Json | ConvertFrom-Json | Where-Object { $_.RunningPids.Count -gt 0 }
```

## Области проекта
Ограничивает сводку одним проектом
```snippet-template
edt status $project
```

## Адреса MCP
Порт, URL и состояние MCP-сервера каждой области с портом или запущенной IDE
```snippet-template
edt mcp
```

## Адреса MCP в JSON
Для агентов и скриптов: в stdout только JSON-массив, служебные сообщения уходят в stderr
```snippet-template
edt mcp list $project -Json
```

## Записать .mcp.json
Меняет url серверов областей, чей worktree лежит в каталоге; прочее, кроме комментариев, сохраняет. Файл под git не трогает; порт, занятый другим процессом или общий у двух областей, - ошибка
```snippet-template
edt mcp sync -Path $path
```

## Сервер под своим именем
Когда в каталоге одна область: например, чтобы заменить глобальный 1c-mcp-edt
```snippet-template
edt mcp sync -As 1c-mcp-edt
```

## Имя MCP-сервера проекта
Вместо edt-<проект> в .mcp.json
```snippet-template
edt project set $project -McpName edt-$project
```

## Порты для auto
Диапазон, из которого берёт -McpPort auto
```snippet-template
edt config set mcp.port_range 32911-32999
```

## Обновить эталоны
Подтягивает эталонные ветки клонов и пересобирает эталоны всех проектов
```snippet-template
edt update
```

## Обновить выборочно
Только указанные проекты, остальные не трогаются
```snippet-template
edt update $project
```

## Пересобрать эталоны
Без git: пересборка из текущего состояния клонов
```snippet-template
edt update -SkipGit
```

## Проверить обновление
Показывает, какие проекты обновятся, какие пропустятся
```snippet-template
edt update -WhatIf
```

## vrunner в worktree
Настройки базы из autumn-properties.json, рабочая область EDT этого worktree
```snippet-template
edt vr validate edt
```

## Загрузка конфигурации
cf load и cfe load идут инкрементально, --increment добавляется сам
```snippet-template
edt vr cf load src/cf
```

## Полная загрузка
Отключает инкрементальную подстановку
```snippet-template
edt vr cf load src/cf -Full
```

## Показать настройки
Пути, найденный EDT и зарегистрированные проекты (config get, алиас config show; поддерживает --json)
```snippet-template
edt config get
```

## Настройки в JSON
Полный объект конфигурации из config.json в JSON
```snippet-template
edt config get --json
```

## Путь к конфигу
Где лежит config.json
```snippet-template
edt config path
```

## Изменить настройку
Точечная правка ключа с проверкой формата; null возвращает автоопределение
```snippet-template
edt config set edt.max_heap 16g
```

## Указать EDT вручную
Если автопоиск не нашёл 1cedtcli
```snippet-template
edt config set edt.cli_path "C:\Program Files\1C\1CE\components\1c-edt-2024.2.10+1-x86_64\1cedtcli.exe"
```

## Указать JVM для IDE
JDK 17 с JavaFX, если автовыбор не подошёл
```snippet-template
edt config set edt.vm_path "C:\Program Files\Zulu\zulu-17\bin\server\jvm.dll"
```

## Обновление модуля
По виду установки: Gallery - Update-PSResource, Zip - установщик последнего выпуска, Dev - git pull в клоне разработчика
```snippet-template
edt self-update
```

## Удалить модуль
Убирает модуль (Gallery - все версии; Zip - каталог модуля; Dev - ссылку) и shim из PATH; конфиг, клоны и области остаются
```snippet-template
edt uninstall
```

## Удалить полностью
Ещё и конфиг; для Dev ещё и клон, если в нём нет незакоммиченных правок
```snippet-template
edt uninstall -Purge
```

## Справка команд
Список подкоманд, ключей и примеров вызова
```snippet-template
edt help
```

## Справка операции
Полное описание параметров конкретной команды или экспорта Invoke-EdtCommand
```snippet-template
edt help open
```

## Запуск извне
Из cmd, bash, nushell или агента: shim edt.cmd из %LOCALAPPDATA%\Programs\EdtWorktree\bin в PATH (ставит edt setup)
```snippet-template
edt open $project $branch -NoGui
```

## Ночная подготовка
Команда для задания планировщика: обновляет все эталоны
```snippet-template
pwsh -NoProfile -File "$env:LOCALAPPDATA\Programs\EdtWorktree\bin\edt.ps1" update -Yes
```

## Создать задание
Регистрирует ежедневное обновление эталонов в три часа
```snippet-template
Register-ScheduledTask -TaskName "EDT update" -Action (New-ScheduledTaskAction -Execute pwsh.exe -Argument ('-NoProfile -File "' + "$env:LOCALAPPDATA\Programs\EdtWorktree\bin\edt.ps1" + '" update -Yes')) -Trigger (New-ScheduledTaskTrigger -Daily -At 03:00) -Settings (New-ScheduledTaskSettingsSet -WakeToRun -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 4))
```

## Проверки модуля
Прогоняет параллельный Pester 6 и PSScriptAnalyzer (или через `mise run check`)
```snippet-template
pwsh -NoProfile -File scripts/Invoke-EdtWtChecks.ps1
```
