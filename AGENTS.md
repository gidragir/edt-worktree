# AGENTS.md — Правила для AI-ассистентов в репозитории edt-worktree

Модуль PowerShell `EdtWorktree` (v5.0, PowerShell 7.4+) управляет рабочими областями (workspace) 1C:EDT для Git-worktree.

## 1. JVM и требования к окружению 1C:EDT

- **JavaFX обязателен**: 1C:EDT требует Java 17 с поддержкой JavaFX (модули `javafx.*`, библиотека `javafx-swt.jar`). Стандартные сборки OpenJDK (Temurin, headless-дистрибутивы) вызывают ошибку *"Поддержка JavaFX не установлена"*. Допустимы только полные сборки (Azul Zulu FX, Axiom JDK Full, Liberica Full).
- **Конфликт реестра Windows**: Eclipse Equinox Launcher опрашивает реестр Windows (`HKLM\SOFTWARE\JavaSoft\Java Runtime Environment`) раньше переменной `PATH`. Если на машине установлена Java 8, лончер падает с *"Incompatible JVM: Version 1.8.0"*.
- **Выбор JVM для GUI — только через `Resolve-EdtWtGuiJvm`** (`Services/Edt.ps1`), порядок: (1) `edt.vm_path` из конфига; (2) если в `1cedt.ini` рядом с `1cedt.exe` уже есть `-vm` (чтение через `Read-EdtWtIni`) — `-vm` не передаётся (`ini` установщика EDT главнее); (3) `JAVA_HOME`, только если это JDK 17+ с JavaFX (`Test-EdtWtJdkHasJavaFx`); (4) JDK с JavaFX в `Program Files` (Zulu, BellSoft, Axiom, Java); (5) ничего — запуск без `-vm` и предупреждение со ссылкой на `edt doctor`. Если `-vm` передаётся, то перед `-data`. Все запуски GUI (включая перезапуск после `edt add`) идут через `Start-EdtWtGui`; прямой `Start-Process` IDE запрещён (проверяется AST-тестом в `Tests/Layout.Tests.ps1`).
- **JVM для 1cedtcli**: `-vm` 1cedtcli не принимает (отдаёт его в java, *"Unrecognized option: -vm"*). `Invoke-EdtWtCli` берёт JDK из `Resolve-EdtWtGuiJvm` и ставит её `bin` первой в `PATH` и в `JAVA_HOME` дочернего процесса. Без этого лончер находит первый `javaw` из PATH (шим mise, Oracle `java8path`) или Java 8 из реестра и падает с ExitCode 14 за секунду.

## 2. Экранирование аргументов в PowerShell (Start-Process)

- **Строгое правило для путей с пробелами**: Командлет `Start-Process -FilePath ... -ArgumentList $args` не оборачивает элементы массива в кавычки автоматически при передаче в Win32 CreateProcess.
- Любые пути с пробелами (особенно `C:\Program Files\...`), передаваемые как значение ключа, ОБЯЗАНЫ экранироваться кавычками:
  ```powershell
  $guiArgs += @("-vm", "`"$jvmDll`"")
  $guiArgs += @("-data", "`"$($Context.WorkspaceDir)`"")
  ```
  Иначе лончер обрезает путь по первому пробелу (`C:\Program`), завершаясь ошибкой *"No Java virtual machine was found after searching: C:\Program"*.

## 3. PowerShell 7.4+, кодировки и статический анализ

- **Целевая версия**: `PowerShellVersion = '7.4'` (`CompatiblePSEditions = @('Core')`). Используйте современные идиомы PowerShell 7.4+: `??`, `??=`, `?:`, `ConvertFrom-Json -AsHashtable`, многоаргументный `Join-Path`, а при обращении к свойствам через null-conditional — синтаксис со скобками `${var}?.prop` (без скобок `$var?.prop` PowerShell включает `?` в имя переменной).
- **UTF-8 с BOM**: Все `.ps1` и `.psm1` файлы, содержащие кириллицу или не-ASCII символы, сохраняются строго в **UTF-8 с BOM** (правило PSScriptAnalyzer `PSUseBOMForUnicodeEncodedFile` и `Tests/Layout.Tests.ps1`). После любой правки таких файлов проверять, что BOM сохранился; при потере — перезаписать через `[IO.File]::WriteAllText($p, $t, [Text.UTF8Encoding]::new($true))` из файла-скрипта (не через `pwsh -Command "..."`, где теряются `$переменные`).
- **Единственные владельцы внешних команд (AST-контроль в `Tests/Layout.Tests.ps1`)**:
  - **Git строго через `Invoke-EdtWtGit`** (`Services/Git.ps1`): прямой вызов `git` в других местах модуля запрещён. `Invoke-EdtWtGit` изолированно устанавливает `[Console]::OutputEncoding = UTF-8`, передаёт `-c core.quotepath=false` и восстанавливает прежнюю кодировку в `finally` (иначе кириллические пути и ветки декодируются как cp866). Для проверенных вызовов использовать `Invoke-EdtWtGitChecked`.
  - **Robocopy строго через `Invoke-EdtWtRobocopy`** (`Services/Common.ps1`) с лимитом повторов (`/R:2 /W:1`).
  - **GUI `1cedt.exe` строго через `Start-EdtWtGui`** (`Services/Edt.ps1`).
- **Инструменты разработки (`mise` + pinned модули)**:
  - Первичная установка pinned-инструментов (`Pester 6.2.0` и `PSScriptAnalyzer 1.25.0` из `scripts/tools.psd1` в `.tools/Modules`): `mise run setup` (или `pwsh -NoProfile -File scripts/Install-EdtWtDevTools.ps1`).
  - Быстрые проверки (без `Slow`): `mise run check:fast`.
  - Полный прогон перед завершением любых правок: `mise run check` (или `pwsh -NoProfile -File scripts/Invoke-EdtWtChecks.ps1`).
  - Покрытие и бенчмарк: `mise run coverage`, `mise run bench`.
  - Сборка выпуска: `mise run build` (или `pwsh -NoProfile -File scripts/build.ps1` — склейка в один `psm1`, `out/EdtWorktree.zip`, `out/install.ps1`); перед выпуском — проверки над `out/`: `pwsh -NoProfile -File scripts/Invoke-EdtWtChecks.ps1 -ModulePath out/EdtWorktree/<версия>/EdtWorktree.psd1`.

## 4. Eclipse Workspace `.location` и привязка проектов

- **Формат файла `.location`**: Eclipse Core Resources хранит привязки внешних проектов в файлах `.metadata\.plugins\org.eclipse.core.resources\.projects\<project>\.location`. Формат состоит из заголовка (16 байт), UTF-8 строки с префиксом `URI//` и неизменяемого хвоста. Повреждение заголовка или хвоста ломает проект.
- **Обязательное экранирование пробелов (`%20`)**: При парсинге `.location` класс Eclipse `LocalMetaArea.readPrivateDescription` вызывает `java.net.URI.create(storedValue.substring(5))`. Неэкранированные пробелы в путях вызывают `IllegalArgumentException`, из-за чего Eclipse сбрасывает `locationURI` на каталог по умолчанию внутри workspace (`<workspace>/<project>`), и проекты открываются как пустые желтые папки без метаданных 1С.
- **Преобразование URI**:
  - При записи: всегда экранировать пробелы как `%20` через `ConvertTo-EdtWtEclipseLocationUri` (`URI//file:/D:/projects/worktree/Проект%20с%20пробелами/...`), сохраняя символы Unicode/кириллицы.
  - При чтении: всегда разэкранировать строку перед сравнением с путями на диске через `ConvertFrom-EdtWtEclipseLocationUri` (`[System.Uri]::UnescapeDataString`).
- **Даты файлов**: EDT сверяет файл с рабочей областью, если его дата отличается от запомненной Eclipse; содержимое сравнивается только потом, после чего идёт полная сборка. Поэтому `Initialize-EdtWtWorkspace` сразу после клонирования эталона вызывает `Sync-EdtWtSourceTimes` (даты из `.edtwt-source-times.tsv` эталона). Выравнивать можно только файлы, совпадающие с коммитом эталона (иначе EDT не заметит правку), и только для новой области: в обжитой смена дат вызовет полную сверку. Эталон обязан быть собран без `-DdisableFTS`: индекс полнотекстового поиска EDT дополняет только по изменённым файлам, и при выровненных датах пустой индекс эталона остался бы пустым; поэтому без файла дат выравнивания нет.
- **Быстрое создание worktree** (`New-EdtWtWorktree`, `edt new`): `git worktree add --no-checkout`, затем `Initialize-EdtWtWorktreeFiles` копирует индекс клона (первым, с его датой) и отслеживаемые файлы с датами (`Invoke-EdtWtRobocopy`, неотслеживаемое исключается полными путями), `update-index -q --refresh`, `git reset --hard`, хук `post-checkout` (`git hook run`). Условия копирования — `Get-EdtWtFastCopyBlocker`; при отказе или сбое — обычная выгрузка. `reset --hard` и `worktree remove --force` выполняются только в worktree, созданном этим вызовом; клон только читается. В `Invoke-EdtWtGit` разделитель `--` передавать в кавычках (`'--'`): PowerShell иначе съедает его.
- **Привязка EGit** (`.projects\<project>\org.eclipse.egit.core`) при перепривязке не удаляется: признак Team Provider хранится в свойствах ресурсов, и без файла EGit пишет `NoSuchFileException` на каждую отрисовку дерева.
- **Порт MCP**: порт MCP писать только при закрытой IDE, после prefs. EDT перезаписывает настройки области при выходе (`Assert-EdtWtMcpPortWritable`), а перенос настроек IDE (`Copy-EdtWtPreferences`) не должен затирать записанный порт: `Set-EdtWtMcpPort` вызывается после него и до `Start-EdtWtGui`. При `-Refresh` прежний порт пишется ещё и сразу после клонирования, чтобы сбой следующих шагов его не потерял. Выбор и запись идут под мьютексом `Local\EdtWorktree.McpPort`. Источник истины — prefs области, отдельного реестра портов нет; токен EDT-MCP модуль не читает и не выводит, `edt doctor` в сеть не ходит.

## 5. Конфиг пользователя `config.json`

- Один файл: `%APPDATA%\EdtWorktree\config.json` (схема v3, `version: 3`, модель `[EdtConfig]`), путь — `Get-EdtWtUserConfigPath`, переопределяется `EDT_CONFIG_PATH`. Конфига в репозиториях проектов нет.
- Пишется только через `Save-EdtWtConfig`: UTF-8 **без** BOM, временный файл + `Move-Item`, схема целиком; ключи, которых модуль не знает, сохраняются в `.extra`.
- Битый JSON — ошибка «Конфиг повреждён», файл не перезаписывается.
- Автодополнение (`Get-EdtWtConfigForCompletion`) читает конфиг только без записи.
- Тесты и любой запуск модуля вне Pester при разработке — только с `EDT_CONFIG_PATH` во временном каталоге; PATH и `Modules` в тестах — через `EDT_PATH_SCOPE=Process` и `EDT_MODULES_DIR`.

## 6. Слоистая архитектура модуля (25 файлов, строгий DAG)

- Исходники модуля в `src/EdtWorktree/` организованы в 5 слоёв (25 файлов `.ps1`, перечислены в `# <build:files>` в `EdtWorktree.psm1`):
  - `Classes/` (2 файла): `Types.ps1` (модели и `enum`), `Exceptions.ps1` (`EdtUsageException`, `EdtGitException`, `EdtLockException`, `EdtProcessException`);
  - `Services/` (10 файлов, строгий порядок снизу вверх): `Common.ps1`, `Interaction.ps1`, `Git.ps1`, `Config.ps1`, `Eclipse.ps1`, `Edt.ps1`, `Project.ps1`, `Workspace.ps1`, `Mcp.ps1`, `Install.ps1`;
  - `Commands/` (7 файлов): `Worktree.ps1`, `Warmup.ps1`, `Project.ps1`, `Config.ps1`, `Mcp.ps1`, `Vrunner.ps1`, `Self.ps1`;
  - `Cli/` (5 файлов): `CommandTable.ps1`, `Parser.ps1`, `Output.ps1`, `Help.ps1`, `Completers.ps1`;
  - `Public/` (1 файл): `Invoke-EdtCommand.ps1` — единственная экспортируемая функция модуля (`FunctionsToExport = @('Invoke-EdtCommand')`) + алиас `edt` (`AliasesToExport = @('edt')`).
- Функция любого слоя может вызывать только функции своего слоя и слоёв ниже (проверяется AST-тестом в `Tests/Layout.Tests.ps1`, как и отсутствие мёртвых внутренних функций).
- Код вне функций/классов/перечислений и `Set-StrictMode` в этих 25 файлах запрещены; `Set-StrictMode` и переменные модуля — только в `EdtWorktree.psm1` (и точках входа `bin/`).
- Таблица команд `Cli/CommandTable.ps1` — единственный источник истины для `Parser.ps1`, `Help.ps1`, `Completers.ps1`, `Invoke-EdtCommand` и `bin/edt.ps1`.
- Коды возврата CLI определяются по типу исключения (`[EdtUsageException]` → `2`, прочие ошибки → `1`, успех → `0`), а не по тексту сообщения. Для неинтерактивного режима (`CI=true`, перенаправленный ввод) `Confirm-EdtWtAction` / `Confirm-EdtWtCloseProcess` требуют `-Yes`.

## 7. Раскладка репозитория, shim и выпуск

- Репозиторий: `src/EdtWorktree/` — модуль (манифест, загрузчик, `Classes/`, `Services/`, `Commands/`, `Cli/`, `Public/Invoke-EdtCommand.ps1`, `bin/`, `bin/shim/`); `scripts/` — `install.ps1` (самодостаточный установщик), `build.ps1` (сборка выпуска в `out/`), `Invoke-EdtWtChecks.ps1`, `Install-EdtWtDevTools.ps1`, `Invoke-EdtWtBench.ps1`, `tools.psd1`; `Tests/` — Pester 6; `docs/` — `COMMANDS.md`, `architecture.md`, `1cedtcli.md`, `evolve.md`, `superpowers/`; `.github/workflows/` — `checks.yml` и `release.yml`.
- В PATH пользователя попадает только каталог постоянного shim `%LOCALAPPDATA%\Programs\EdtWorktree\bin` (`edt.cmd`, `edt.ps1`), а не `bin` клона или каталог версии модуля: shim берёт наибольшую установленную версию. Внутрь клона EdtWorktree (`.git` и `EdtWorktree.psd1` в корне или в `src\EdtWorktree`) shim не ставится. Статус shim в `edt doctor` — `ok`/`warn`.
- Виды установки (`[EdtInstallKind]`): `Gallery`, `Zip`, `Dev`. `self-update` и `uninstall` действуют по виду; конфиг, клоны проектов, worktree и рабочие области не трогаются (конфиг — только `uninstall -Purge`).
- Выпуск делает только CI по тегу `vX.Y.Z`, совпадающему с `ModuleVersion` (`release.yml`: `mise run check`, `build.ps1 -Release`, `Publish-PSResource`, затем GitHub Release). Не ставить теги, не пушить и не публиковать в Gallery вручную без прямого указания пользователя: публикация необратима, нужен секрет `PSGALLERY_API_KEY`.
- Локально установщик не запускать (он пишет в настоящие `Documents\PowerShell\Modules` и PATH); его тесты используют `EDT_MODULES_DIR`, `EDT_SHIM_DIR`, `EDT_PATH_SCOPE=Process`.
