# EdtWorktree и команда `edt`

Рабочие области 1C:EDT для git worktree: у каждой задачи своя ветка, свой
каталог worktree и своя рабочая область EDT. Область клонируется из заранее
прогретого эталона, поэтому EDT не строит индексы заново при каждой задаче.

Шаблоны вызовов: [COMMANDS.md](docs/COMMANDS.md). Архитектура: [architecture.md](docs/architecture.md).
Справка в консоли: `edt help`, `Get-Help Invoke-EdtCommand -Full`.

## Требования

- Windows 10/11, права администратора не нужны.
- PowerShell 7.4+ (`winget install Microsoft.PowerShell`).
- git в PATH (`winget install Git.Git`).
- 1C:EDT (`1cedtcli.exe` и `1cedt.exe`).
- JDK 17+ с JavaFX для запуска IDE: полная сборка (Azul Zulu FX, Axiom JDK Full,
  Liberica Full). Обычный OpenJDK/Temurin не подходит: EDT пишет «Поддержка
  JavaFX не установлена».
- Для `edt vr`: OneScript и vrunner.

## Установка

Основной способ - PowerShell Gallery (PowerShell 7.4+):

```powershell
Install-PSResource EdtWorktree
edt setup
```

Альтернатива - одна команда: скачивает zip выпуска GitHub, ставит модуль в
`Documents\PowerShell\Modules\EdtWorktree\<версия>` и shim `edt`:

```powershell
irm https://github.com/gidragir/edt-worktree/releases/latest/download/install.ps1 | iex
```

Установщик:

1. ставит модуль в `Documents\PowerShell\Modules\EdtWorktree\<версия>` (другие
   версии остаются рядом);
2. ставит постоянный shim `edt` (`edt.cmd` и `edt.ps1`) в
   `%LOCALAPPDATA%\Programs\EdtWorktree\bin` и добавляет этот каталог в PATH
   пользователя; shim берёт наибольшую установленную версию модуля, поэтому PATH
   не меняется при обновлении;
3. показывает проверки окружения: pwsh, git, 1C:EDT, JDK 17 с JavaFX;
4. в интерактивном сеансе без конфига запускает `edt setup`.

Повторный запуск обновляет установку и не дублирует запись в PATH. git для
установки не нужен (он нужен для работы `edt`).

С параметрами (без автозапуска `edt setup`, ветка, локальный zip):

```powershell
& ([scriptblock]::Create((irm https://github.com/gidragir/edt-worktree/releases/latest/download/install.ps1))) -NoSetup
```

Ключи: `-ZipPath` (локальный zip), `-Branch` (архив ветки GitHub, для проверки
правки до выпуска), `-Dev` (ссылка на клон разработчика, см. ниже), `-NoSetup`,
`-NoPath` (не менять PATH). Под `irm | iex` то же задаётся переменными
окружения `EDT_INSTALL_ZIP`, `EDT_INSTALL_BRANCH`, `EDT_INSTALL_DEV=1`,
`EDT_INSTALL_NOSETUP=1`.

Из ветки (для проверки до выпуска):

```powershell
& ([scriptblock]::Create((irm https://github.com/gidragir/edt-worktree/releases/latest/download/install.ps1))) -Branch feature/my-fix
```

Ручная установка из ZIP: скачайте `EdtWorktree.zip` и `install.ps1` из
[Releases](https://github.com/gidragir/edt-worktree/releases), снимите пометку
«скачано из интернета», иначе PowerShell откажется загружать скрипты, и
запустите установщик:

```powershell
Unblock-File D:\tools\install.ps1, D:\tools\EdtWorktree.zip
pwsh -NoProfile -File D:\tools\install.ps1 -ZipPath D:\tools\EdtWorktree.zip
```

### edt для cmd, nushell и агентов

Команда `edt` работает вне pwsh через shim: `edt setup` ставит или обновляет
его (установщик делает то же) и добавляет каталог shim в PATH. После этого
`edt open my-project TASK-123 -NoGui` вызывается из cmd, bash, nushell,
планировщика и агентов. `edt doctor` проверяет shim и PATH.

## Первые шаги

```powershell
edt setup                       # каталоги клонов, worktree и рабочих областей; поиск EDT
edt project add my-project      # конфигурация и рабочие расширения - номерами из списка
edt warmup my-project           # подтянуть ref_branch, собрать эталон с индексами и проверками
edt open my-project TASK-123    # worktree feature/TASK-123, рабочая область, IDE
```

- `edt setup` спрашивает три каталога: `repos_root` (клоны проектов, каждый на
  своей эталонной ветке), `worktrees_root` (git worktree задач) и
  `workspaces_root` (рабочие области EDT и эталоны). Без диалога:
  `edt setup -ReposRoot D:\projects -WorktreesRoot D:\projects\worktree -WorkspacesRoot D:\workspaces`.
- Имя проекта - имя папки клона в `repos_root`. `edt project add` без имени
  предлагает зарегистрировать все новые клоны.
- Эталонная ветка проекта (`ref_branch`) берётся из текущей ветки клона при
  регистрации. Клон должен стоять на ней, когда собирается эталон; `warmup`
  сначала подтягивает её с `git.remote` (fetch и перемотка вперёд), а при
  незакоммиченных правках или расхождении с remote эталон не трогает.
- Повторно `edt open` можно вызывать без аргументов из каталога worktree.

В репозиториях проектов модуль ничего не создаёт: вся настройка хранится на
машине пользователя.

## Команды

| Команда | Что делает |
|---|---|
| `edt setup` | Мастер: три каталога, найденный EDT, регистрация клонов. Ключи `-ReposRoot`, `-WorktreesRoot`, `-WorkspacesRoot`, `-NoProjects` |
| `edt project list` | Проекты: эталонная ветка, путь к конфигурации, рабочие расширения, путь к клону. Поддерживает `-Json` |
| `edt project add [имя]` | Зарегистрировать клон. Без диалога: `-Extensions all\|none\|<имена>`, `-RefBranch`, `-CfProject` |
| `edt project ext <проект> [+имя] [-имя]` | Рабочие расширения: без правок - список с отметками, с правками - без диалога |
| `edt project set <проект> -RefBranch <ветка> \| -CfProject <путь> \| -McpName <имя>` | Редкие правки проекта |
| `edt project remove <проект>` | Убрать проект из конфига; файлы не трогаются |
| `edt warmup [проект]` | Подтянуть `ref_branch` клона и собрать эталон: конфигурация + рабочие расширения, `build`, `validate`. Прежний эталон заменяется только полностью собранным. Ключ `-SkipGit` |
| `edt open [проект ветка]` | Worktree (создаётся при необходимости), рабочая область из эталона, IDE. Ключи `-NoGui`, `-Refresh`, `-McpPort`, `-Wait`, `-Timeout` (см. «MCP-серверы EDT») |
| `edt new [проект] <ветка>` | Создать git worktree ветки (файлы копируются из клона с датами) и открыть область; с `-NoGui` или `-NoOpen` только создаёт worktree и выводит путь. Ключ `-Base <ссылка>` |
| `edt add <расширения>` | Подключить расширения к области текущего worktree; IDE перезапускается |
| `edt remove [проект] [ветка]` | Удалить рабочую область и git worktree (с подтверждением; при наличии правок или недостижимых коммитов нужен `-DiscardChanges`) |
| `edt status [проект]` | Области, блокировки и занявшие их процессы. Поддерживает `-Json` |
| `edt mcp [list] [проект] [-Json]` | Порт, URL и состояние MCP-сервера каждой области |
| `edt mcp sync [-Path <каталог>] [-As <имя>]` | Записать адреса MCP областей этого каталога в `.mcp.json` |
| `edt update [проекты]` | Подтянуть `ref_branch` в клонах и пересобрать отставшие эталоны; для расписания. Ключ `-SkipGit` (пересобрать все) |
| `edt vr <аргументы vrunner>` | vrunner с рабочей областью текущего worktree |
| `edt doctor` | Проверка окружения и проектов; у каждой проблемы - команда исправления. Поддерживает `-Json` |
| `edt config [get\|path\|set <ключ> <значение>]` | Показать настройки (`get` / алиас `show`, поддерживает `-Json`), путь к файлу, изменить ключ |
| `edt self-update` | Обновить модуль способом, подходящим виду установки (см. «Обновление и удаление») |
| `edt uninstall [-Purge]` | Удалить модуль и shim |

Ключи пишутся как `-NoGui` или `--no-gui` (или `--nogui`). Изменяющие команды
понимают `-WhatIf` (`--dry-run`) и `-Yes` (`-y`, без вопросов). Для `status`,
`mcp`, `project list`, `config` и `doctor` доступен глобальный ключ `--json` /
`-Json` (в том числе перед подкомандой: `edt --json status`): в `stdout` идёт
валидный JSON, а служебные сообщения перенаправляются в `stderr`.

При `CI=true` (или перенаправленном вводе) включается неинтерактивный режим:
команды не ждут ввода и без `-Yes` завершаются ошибкой с подсказкой повторить с
`-Yes`. Коды возврата `src\EdtWorktree\bin\edt.ps1`: `0` — успех, `1` — сбой
выполнения (у `doctor` — найдена ошибка `Fail`), `2` — ошибка вызова
(`[EdtUsageException]`: неизвестная команда, неверный ключ или аргументы); для
`vr` код vrunner отдаётся как есть.

### Ветки и каталоги

- `edt open my-project TASK-123` работает с веткой `feature/TASK-123`: имя без `/`
  получает префикс `git.branch_prefix`. Полное имя (`bugfix/x`) берётся как есть.
- Если worktree ветки уже есть - используется он. Иначе: локальная ветка, затем
  ветка на `git.remote` (с отслеживанием), иначе новая ветка от
  `<remote>/<ref_branch>`. При сбое `git fetch` (офлайн) создание `worktree`
  продолжается по локальным данным с предупреждением и указанием коммита базы.
- Worktree: `<worktrees_root>\<проект>\<ветка, / заменён на ->`.
- Рабочая область: `<workspaces_root>\<проект>\<ветка, / заменён на ->`.
- Эталон: `<workspaces_root>\<проект>\_reference`. Новый эталон собирается рядом, в
  `_reference.building`, и встаёт на место только после сборки и проверки всех
  проектов; журналы неудачной сборки остаются в `_reference.failed`.
- В эталоне лежит `.edtwt-reference.json`: ветка и коммит, с которых он собран.
  `edt open` предупреждает, если эталон отстал от `<remote>/<ref_branch>`, а
  `edt update` не пересобирает эталон, уже собранный с текущего коммита.
- Рядом лежит `.edtwt-source-times.tsv`: даты файлов, из которых собран эталон.
  При создании рабочей области (и при `-Refresh`) `edt open` ставит эти даты файлам
  worktree, совпадающим с эталоном: EDT судит об изменениях по дате и иначе заново
  сверял бы все файлы. Изменённые и новые файлы не трогаются. Эталон без этого
  файла вызывает предупреждение о необходимости пересборки (`edt warmup <проект>`).
  Файл с уже верной датой пропускается.

### `edt new` и быстрое создание worktree

`edt new [проект] <ветка>` создаёт обычный git worktree (ветка = worktree, общая
база git), выводит его путь и при отсутствии `-NoGui`/`-NoOpen` открывает
рабочую область (с `-NoGui` или `-NoOpen` создаёт только worktree). Без проекта
берётся проект текущего каталога (клон или worktree). `edt open <проект> <ветка>`
создаёт недостающий worktree так же. `-Base <ссылка>` задаёт, от чего создать
новую ветку (по умолчанию `<remote>/<ref_branch>`); для существующей ветки он не
применяется.

Вместо `git worktree add`, который заново распаковывает все файлы и даёт им новые
даты, модуль создаёт worktree с `--no-checkout`, копирует в него индекс и
отслеживаемые файлы клона вместе с датами (`robocopy`), обновляет индекс и
`git reset --hard` дописывает отличия ветки. Неотслеживаемые и игнорируемые файлы
клона не копируются, незакоммиченные правки клона в worktree не попадают, сам клон
только читается. Хук `post-checkout` выполняется один раз.

Если клон не подходит (в индексе есть assume-unchanged, skip-worktree или
конфликт, индекс разделён, включён `core.fsmonitor`, есть подмодули) или копия не
удалась, worktree наполняется обычной выгрузкой git; причина печатается одной
строкой. Не наполненный до конца worktree удаляется (ветка остаётся), повторный
вызов создаёт его заново.

### MCP-серверы EDT

Плагин EDT-MCP слушает один порт на экземпляр IDE, и без настройки это 8765 у
всех областей. Чтобы открыть несколько областей одновременно и знать, чей порт,
порт задаётся командой:

```powershell
edt open my-project TASK-123 -McpPort auto -Wait   # свой порт, ждать готовности
edt mcp                                            # порт, URL и состояние каждой области
edt mcp sync                                       # адреса - в .mcp.json текущего каталога
```

- `-McpPort <1024-65535>` записывает этот порт в настройки области, `auto`
  оставляет уже заданный (если он не записан и в другой области и его не слушает
  другой процесс) или берёт свободный из `mcp.port_range`. Порт переживает
  `-Refresh`, в том числе прерванный ошибкой после клонирования; если не удалось
  само клонирование, прежний порт назван в ошибке. Без ключа настройки
  MCP не трогаются. Порт записывается только при закрытой IDE: EDT перезаписывает
  настройки при выходе, поэтому смена порта открытой области - ошибка. Явный
  порт, записанный и в другой области, - предупреждение, а если его уже слушает
  другой процесс - ошибка.
- `-Wait` возвращает управление, когда MCP отвечает и все проекты `ready`;
  `-Timeout <сек>` - предел, по умолчанию 600. Чужой процесс на порту, закрытая
  IDE или истёкший срок - ошибка (код 1), IDE при этом не закрывается. Открытую
  область `-Wait` только ждёт; `-Refresh -Wait` при открытой IDE закрывает её и
  пересобирает область. С `-NoGui` несовместим.
- `edt mcp [list] [проект]` показывает области с заданным портом или запущенной
  IDE (`listening`, `no-mcp`, `closed` и др.). `-Json` печатает только JSON-массив,
  `[]` без областей, а служебные сообщения уводит в `stderr`.
- `edt mcp sync` берёт области, чей worktree равен каталогу `-Path` (по умолчанию
  текущему) или лежит в нём. Имя сервера - `edt-<проект>` или заданное
  `edt project set <проект> -McpName <имя>`; `-As <имя>` задаёт имя явно, когда
  область одна. Меняется только `url` этих серверов, прочие серверы и поля
  сохраняются. Файл переписывается целиком, комментарии в нём пропадают.
  Отслеживаемый git или повреждённый `.mcp.json` не меняется, как и любой, если
  git не запускается или не может прочитать репозиторий. Две области с одним
  именем сервера или одним портом, а также порт, который слушает другой процесс, -
  ошибка, ничего не записывается.
- Токен авторизации EDT-MCP модуль не читает и не выводит.

### `edt vr`

Вызывается из каталога worktree. Настройки базы vrunner берёт из
`autumn-properties.json` в корне worktree (файл не меняется). Обёртка на время
вызова выставляет `VRUNNER_EDT_WORKSPACE`, `VRUNNER_EDT_PATH`,
`VRUNNER_EDT_VMARGS`, `VRUNNER_EDT_TIMEOUT`; уже заданные вами `VRUNNER_EDT_*` не
перезаписываются. `cf load` и `cfe load` идут с `--increment`; ключ `-Full`
отключает это и в vrunner не передаётся. Нужна рабочая область: если её нет,
выполните `edt open -NoGui`.

## Конфиг

Один файл: `%APPDATA%\EdtWorktree\config.json` (путь: `edt config path`,
переопределяется переменной `EDT_CONFIG_PATH`). Править JSON руками не нужно:
пути задаёт `edt setup`, проекты - `edt project ...`, остальное -
`edt config set`.

```json
{
  "version": 3,
  "paths": {
    "repos_root": "D:\\projects\\default",
    "worktrees_root": "D:\\projects\\worktree",
    "workspaces_root": "D:\\workspaces\\worktree"
  },
  "edt": {
    "cli_path": null,
    "vm_path": null,
    "prefs_source": null,
    "max_heap": null,
    "gui_max_heap": null,
    "extra_vmargs": "",
    "timeout_sec": 7200
  },
  "git": { "remote": "origin", "branch_prefix": "feature/" },
  "mcp": { "port_range": "32911-32999" },
  "projects": {
    "my-project": {
      "ref_branch": "develop",
      "cf_project": "src/cf",
      "extensions": ["src/cfe", "src/cfe_ad"]
    }
  }
}
```

- `null` - определять автоматически при каждом запуске: `cli_path` - самый новый
  найденный 1C:EDT, `max_heap`/`gui_max_heap` - по свободной памяти, `vm_path` -
  см. «Решение проблем».
- `extensions` - рабочие расширения: только они попадают в эталон.
- `mcp.port_range` - порты, из которых берёт `edt open -McpPort auto`.
  `projects.<проект>.mcp_name` (необязательный) - имя сервера для `edt mcp sync`.
- `edt.prefs_source` - откуда брать настройки IDE:
  - файл экспорта настроек EDT (`.epf`, «Файл > Экспорт > Параметры»): все его
    ключи рабочей области применяются к эталону и к каждой рабочей области
    ветки, как при импорте вручную. Применяется один раз на версию файла:
    изменённый экспорт подхватывается при следующем `edt open`, а правки в самой
    IDE до тех пор не затираются. Открытая в EDT область пропускается;
  - или рабочая область-донор: из неё копируются только переносимые файлы
    (тема, шрифты, цвета, клавиши, редактор BSL), уже существующие не
    перезаписываются.
- Примеры: `edt config set edt.max_heap 16g`, `edt config set git.remote upstream`,
  `edt config set edt.cli_path null` (вернуть автопоиск).
- Ключи, которых модуль не знает, при сохранении не теряются.

## Обновление и удаление

`edt self-update` и `edt uninstall` определяют вид установки и действуют
по-своему:

| Вид | Как установлен | `edt self-update` | `edt uninstall` |
|---|---|---|---|
| Gallery | `Install-PSResource EdtWorktree` | `Update-PSResource` (или `Update-Module`), модуль перезагружается в сессии | `Uninstall-PSResource` всех версий, shim и запись PATH |
| Zip | установщик из выпуска GitHub | скачивает `install.ps1` последнего выпуска и запускает с `-NoSetup` | удаляет каталог модуля, shim и запись PATH |
| Dev | `scripts/install.ps1 -Dev` | `git pull --ff-only` в клоне разработчика | снимает ссылку модуля, shim и запись PATH |

- `edt uninstall -Purge` - ещё и конфиг (`%APPDATA%\EdtWorktree`), а для Dev -
  клон. Клон с незакоммиченными правками не удаляется (будет предупреждение).
- Клоны проектов, worktree и рабочие области не затрагиваются ни при обновлении,
  ни при удалении.
- Повторный запуск команды установки обновляет любую установку, кроме Dev.

## Решение проблем

Первым делом: `edt doctor`. Каждая найденная проблема выводится с командой
исправления.

- **«Поддержка JavaFX не установлена» / IDE не стартует.** JVM для IDE
  выбирается так: `edt.vm_path` из конфига; если в `1cedt.ini` уже есть `-vm` -
  он; `JAVA_HOME`, если это JDK 17+ с JavaFX; JDK с JavaFX в `Program Files`
  (Zulu, BellSoft, Axiom, Java); иначе запуск без `-vm` с предупреждением.
  `edt doctor` показывает выбранную JVM и причину. Явно:
  `edt config set edt.vm_path "C:\Program Files\Zulu\zulu-17\bin\server\jvm.dll"`.
- **«порт MCP N» в `edt doctor`.** Один порт записан в нескольких областях:
  одновременно он достанется только одной IDE. Выполните команду из колонки Fix.
- **«Эталон занят».** Эталон открыт в EDT. Закройте эту IDE и повторите
  `edt warmup`; модуль чужие процессы не закрывает.
- **«Клон стоит на '<x>', эталон собирается с '<ref>'».** Переключите клон
  командой из сообщения (`git -C <клон> switch <ref>`) или поменяйте эталонную
  ветку: `edt project set <проект> -RefBranch <ветка>`.
- **«Клон не обновлён, эталон не пересобирается».** В клоне незакоммиченные
  правки или его ветка разошлась с remote. Разберитесь в клоне либо соберите
  эталон из текущего состояния: `edt warmup <проект> -SkipGit`.
- **«Эталон собран не полностью».** После `build` у проекта нет результатов
  проверки; прежний эталон оставлен, журналы - в `_reference.failed`.
- **«Проект не зарегистрирован».** `edt project add <имя>`.
- **«Конфиг повреждён».** Исправьте JSON по сообщению или удалите файл и
  выполните `edt setup`.
- **EDT не найден.** `edt config set edt.cli_path <путь к 1cedtcli.exe>`.

## Для разработчиков модуля

- Режим разработчика: из клона `pwsh -NoProfile -File scripts/install.ps1 -Dev`.
  Ссылка модуля `Documents\PowerShell\Modules\EdtWorktree` будет указывать на
  `src\EdtWorktree` клона, shim ставится как обычно. Если модуль уже установлен
  из Gallery или zip, сначала `edt uninstall`.
- Инструменты разработки (pinned `Pester` и `PSScriptAnalyzer` в `.tools/Modules`):
  `mise run setup` (или `pwsh -NoProfile -File scripts/Install-EdtWtDevTools.ps1`).
  Для git-хуков (`pre-commit`: проверка BOM + PSScriptAnalyzer; `pre-push`: быстрые
  тесты) настроен `lefthook.yml`.
- Проверки перед коммитом:
  - `mise run check:fast` — быстрый прогон без тега `Slow` + PSScriptAnalyzer;
  - `mise run check` (или `pwsh -NoProfile -File scripts/Invoke-EdtWtChecks.ps1`) —
    полный параллельный прогон Pester 6 и PSScriptAnalyzer;
  - `mise run coverage` — покрытие кода по `src/EdtWorktree`;
  - `mise run bench` — замер холодного старта `pwsh`, импорта модуля и команд `edt`.
- Сборка: `mise run build` (или `pwsh -NoProfile -File scripts/build.ps1`)
  собирает однофайловый модуль `out/EdtWorktree/<версия>/`, `out/EdtWorktree.zip`
  и `out/install.ps1`. Проверки над собранным модулем:
  `pwsh -NoProfile -File scripts/Invoke-EdtWtChecks.ps1 -SkipAnalyzer -ModulePath out/EdtWorktree/<версия>/EdtWorktree.psd1`.
- Тесты не трогают реальный конфиг, PATH, shim и `Documents\PowerShell\Modules`:
  `EDT_CONFIG_PATH`, `EDT_MODULES_DIR`, `EDT_SHIM_DIR`, `EDT_PATH_SCOPE=Process`
  направляют их во временный каталог (см. `Tests/TestHelpers.ps1`). Установщик
  локально не запускайте: он пишет в настоящие Modules и PATH.
- Выпуск делает только CI. В `CHANGELOG.md` раздел `[Unreleased]` переименовывается
  в `## [<версия>] - <дата>`, `ModuleVersion` в манифесте поднимается, затем
  ставится тег `vX.Y.Z` (совпадающий с `ModuleVersion`) и пушится.
  `.github/workflows/release.yml` прогоняет проверки (`mise run check`), собирает
  выпуск с `build.ps1 -Release`, публикует модуль в PowerShell Gallery
  (`Publish-PSResource`) и только потом создаёт GitHub Release с
  `EdtWorktree.zip` и `install.ps1`. Нужен секрет репозитория
  `PSGALLERY_API_KEY` (ключ PowerShell Gallery с правом публикации
  `EdtWorktree`). Публикация в Gallery необратима: версию нельзя ни заменить, ни
  вернуть, только выпустить следующую.
- Правила для кода (PowerShell 7.4+, кодировка UTF-8 с BOM, git только через
  `Invoke-EdtWtGit`, кавычки в `Start-Process`, формат `.location`) - в [AGENTS.md](AGENTS.md).
- Новая подкоманда добавляется в `Get-EdtWtCommandTable`
  (`src/EdtWorktree/Cli/CommandTable.ps1`), обработчик в `src/EdtWorktree/Commands/`,
  диспетчер `src/EdtWorktree/Public/Invoke-EdtCommand.ps1`, README, COMMANDS.md и тесты.

### Карта файлов

- `mise.toml`, `lefthook.yml`, `PSScriptAnalyzerSettings.psd1`, `.editorconfig` -
  тулинг, хуки и правила статического анализа под PowerShell 7.4.
- `scripts/install.ps1` - установщик (самодостаточный, работает под `irm | iex`; в выпуск попадает как `install.ps1`).
- `scripts/build.ps1` - сборка выпуска; `scripts/Invoke-EdtWtChecks.ps1` - параллельный
  раннер тестов и анализатор; `scripts/Install-EdtWtDevTools.ps1` и `scripts/tools.psd1` -
  установка pinned-версий инструментов; `scripts/Invoke-EdtWtBench.ps1` - бенчмарк старта.
- `.github/workflows/` - `checks.yml` (проверки) и `release.yml` (выпуск по тегу).
- `src/EdtWorktree/EdtWorktree.psd1` - манифест (`PowerShellVersion = '7.4'`,
  единственный экспорт `Invoke-EdtCommand` и алиас `edt`); `EdtWorktree.psm1` -
  константы и загрузка слоёв `Classes` -> `Services` -> `Commands` -> `Cli` -> `Public`.
- `src/EdtWorktree/Classes/` - модели, перечисления и типизированные исключения
  (`Types.ps1`, `Exceptions.ps1`).
- `src/EdtWorktree/Services/` - доменные сервисы со строгим DAG слоёв
  (`Common.ps1`, `Interaction.ps1`, `Git.ps1`, `Config.ps1`, `Eclipse.ps1`,
  `Edt.ps1`, `Project.ps1`, `Workspace.ps1`, `Mcp.ps1`, `Install.ps1`).
- `src/EdtWorktree/Commands/` - оркестрация сценариев (`Worktree.ps1`,
  `Warmup.ps1`, `Project.ps1`, `Config.ps1`, `Mcp.ps1`, `Vrunner.ps1`, `Self.ps1`).
- `src/EdtWorktree/Cli/` - таблица команд, парсер флагов, вывод/JSON, справка и
  автодополнение (`CommandTable.ps1`, `Parser.ps1`, `Output.ps1`, `Help.ps1`, `Completers.ps1`).
- `src/EdtWorktree/Public/Invoke-EdtCommand.ps1` - единственная экспортируемая
  функция и диспетчер команд `edt`.
- `src/EdtWorktree/bin/edt.ps1`, `src/EdtWorktree/bin/edt.cmd` - вход для любых
  оболочек и планировщика с маппингом кодов возврата (`0`/`1`/`2`).
- `src/EdtWorktree/bin/shim/` - шаблон постоянного shim (`edt.cmd` и запускатель `edt.ps1`),
  который `edt setup` и установщик копируют в `%LOCALAPPDATA%\Programs\EdtWorktree\bin`.
- `Tests/` - Pester 6 (`TestHelpers.ps1` - общие помощники, `Layout.Tests.ps1` -
  AST-проверка DAG слоёв, единственных владельцев, BOM и мёртвого кода).
- `docs/` - `COMMANDS.md` (справочник команд), `architecture.md` (архитектура и
  метрики), `1cedtcli.md`, `evolve.md`, `superpowers/` (спецификации и планы).
