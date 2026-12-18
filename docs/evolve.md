Для комфортной работы с PowerShell и профессиональной разработки собственных модулей (.psm1 и манифестов .psd1) в сообществе сложился «золотой стандарт» инструментов. Лучше всего разделить их на две группы: для самой среды разработки и для сборки, тестирования и упаковки модулей.

1. Инструменты для разработки и сборки модулей (.psm1 / .psd1)

При написании больших модулей неудобно держать весь код в одном .psm1 файле. Современный подход подразумевает разбиение функций по отдельным .ps1 файлам (папки Public, Private, Classes) с последующей автоматической сборкой в релизный модуль.
• Sampler или Plaster (Генераторы шаблонов). Создают правильную структуру папок, заготовку манифеста .psd1, файлы для CI/CD и базовые тесты одной командой. Sampler сейчас является более современным и комплексным стандартом для open-source и enterprise-модулей. [1] (https://www.youtube.com/watch?v=xrNKDBO6RI0), [2] (https://pipe.how/new-plastermodule/)
• ModuleBuilder (Сборщик модуля). Берет ваши разрозненные .ps1 файлы из исходников, склеивает их в один быстрый и оптимизированный .psm1 файл, правильно расставляет using-директивы и автоматически обновляет FunctionsToExport и AliasesToExport в файле .psd1. [1] (https://github.com/poshcode/modulebuilder)
• Invoke-Build (Автоматизация задач сборки). Аналог Make или Rake для PowerShell. Позволяет описать пайплайн: очистить папку релиза → прогнать линтер → собрать .psm1 → запустить тесты → опубликовать модуль. [1] (https://xainey.github.io/2017/powershell-module-pipeline/), [2] (https://pipe.how/new-plastermodule/)
• PSScriptAnalyzer (Линтер и статический анализатор). Проверяет код на соответствие лучшим практикам, ищет потенциальные ошибки безопасности, неиспользуемые переменные и автоматически форматирует код. [1] (https://devblogs.microsoft.com/powershell/powershell-script-analyzer-static-code-analysis-for-windows-powershell-scripts-modules/), [2] (https://khimananda.com/blog/powershell-automation-for-windows-servers)
• Pester (Фреймворк тестирования). Стандарт де-факто для unit- и интеграционного тестирования в PowerShell. Позволяет мокать (подменять) любые командлеты и проверять логику модуля до публикации. [1] (https://khimananda.com/blog/powershell-automation-for-windows-servers)
• platyPS (Генератор документации). Превращает комментарии справки (<# .SYNOPSIS ... #>) внутри ваших функций в полноценные Markdown-файлы для GitHub/GitLab и в XML-справку для Get-Help. [1] (https://github.com/markwragg/awesome-powershell-modules)
Посмотреть, как эти инструменты объединяются в единый современный рабочий процесс разработки модулей, можно в этом докладе:

2. Базовые модули для повседневной работы в консоли

Чтобы писать скрипты быстрее и не изобретать велосипед, стоит добавить в свой профиль ($PROFILE) следующие утилиты:
• PSReadLine (Умный ввод и автодополнение). Обеспечивает подсветку синтаксиса прямо в терминале, многострочное редактирование и интеллектуальные подсказки из истории команд (PredictionSource HistoryAndPlugin). [1] (https://www.reddit.com/r/sysadmin/comments/1shaktp/powershell_scripts_you_created_for_your_day_to/?tl=ru), [2] (https://www.xda-developers.com/powershell-modules-you-should-try-out/)
• PSFramework (Инфраструктура для своих модулей). Мощная библиотека, которая избавляет от необходимости писать с нуля логирование, управление конфигурациями, кэширование и обработку ошибок в ваших собственных .psm1 модулях. [1] (https://www.pdq.com/blog/best-powershell-resources-for-beginners-and-it-pros/)
• Crescendo (Обертка над CLI-утилитами). Позволяет быстро обернуть любую консольную утилиту (например, git, docker или кастомный .exe) в полноценный PowerShell-модуль с объектным выводом, описав параметры в JSON. [1] (https://powershellisfun.com/2022/10/03/favorite-powershell-modules-that-i-use/)
• posh-git (Интеграция с Git). Добавляет автодополнение веток, тегов и команд Git по клавише Tab, а также отображает статус репозитория в командной строке. [1] (https://community.spiceworks.com/t/what-are-your-top-powershell-modules-in-use-and-why/750546), [2] (https://www.pdq.com/blog/best-powershell-resources-for-beginners-and-it-pros/)
• ImportExcel (Работа с таблицами без Excel). Позволяет читать, создавать и форматировать .xlsx отчеты прямо из скриптов на любой ОС, даже если сам Microsoft Office не установлен. [1] (https://powershellisfun.com/2022/10/03/favorite-powershell-modules-that-i-use/), [2] (https://www.xda-developers.com/powershell-modules-you-should-try-out/)

Быстрый старт: минимальный набор

Все перечисленные инструменты устанавливаются напрямую из PowerShell Gallery. Для старта разработки модулей достаточно выполнить: [1] (https://www.youtube.com/watch?v=xrNKDBO6RI0)
powershell
Install-Module -Name Sampler, ModuleBuilder, InvokeBuild, PSScriptAnalyzer, Pester, platyPS -Scope CurrentUser
Используйте код с осторожностью.
После установки можно создать каркас нового проекта с готовыми настройками .psd1 и структурой папок через New-SampleModule (из модуля Sampler).
Могу помочь с дальнейшими шагами — подскажите, что актуальнее:
Показать шаблон структуры .psm1 и .psd1 с правильным экспортом функций и классовРазобрать пример сборочного скрипта на Invoke-Build + ModuleBuilderНастроить CI/CD пайплайн (GitLab CI / GitHub Actions) для автоматического тестирования и публикации модулей


Для работы с PowerShell и сборки .psm1 / .psd1 модулей в Claude Code (и Claude Desktop) в сообществе выделились несколько специализированных скиллов. [1] (https://github.com/hmohamed01/powershell-expert), [2] (https://github.com/agent-shells/powershell-skills), [3] (https://www.powershellengineer.com/claude-skill)
Если собирать рабочий стек под разработку модулей, лучше всего скомбинировать один базовый скилл для архитектуры/линтера и один скилл для надежного запуска команд в терминале. [1] (https://github.com/agent-shells/powershell-skills), [2] (https://github.com/hmohamed01/powershell-expert)

1. Скиллы для разработки и архитектуры модулей (.psm1 / .psd1)

• powershell-expert (от hmohamed01) — самый комплексный.
	• Что умеет: Генерирует шаблоны модулей и продвинутых функций ([CmdletBinding()]), следит за соглашениями об именовании командлетов (Approved Verbs), проектирует пайплайны и проверяет синтаксис и существование модулей напрямую по актуальной документации Microsoft Learn и PowerShell Gallery.
	• Установка: В репозитории лежит готовый упакованный файл powershell-expert.skill, который можно добавить в Claude Desktop или распаковать в ~/.claude/skills/. [1] (https://github.com/hmohamed01/powershell-expert), [2] (https://www.powershellengineer.com/claude-skill)
• powershell-scripting (из набора everything-antigravity) — лучший под связку с Pester и PSScriptAnalyzer.
	• Что умеет: Заточен под PowerShell 7+, создание манифестов .psd1, обработку терминирующих и нетерминирующих ошибок, поддержку -WhatIf/-Confirm и автоматический прогон тестов Pester 5 и линтера PSScriptAnalyzer перед завершением задачи.
	• Установка: npx -y skills add purvanshbhatt/everything-antigravity --skill powershell-scripting --agent claude-code [1] (https://www.skillsdirectory.com/skills/purvanshbhatt-powershell-scripting)
• powershell-engineer — узкоспециализированный скилл от практиков.
	• Что умеет: Фокусируется на продакшен-скриптинге, работе с объектами (вместо парсинга текста) и правильной структуре модулей. Вызывается принудительно через /powershell-engineer или срабатывает автоматически при работе с .ps1/.psm1 файлами. [1] (https://www.powershellengineer.com/claude-skill)
• powershell-module-creation и powershell-pester-testing (от LoopyLuci).
	• Что умеют: Два компактных модульных скилла: первый отвечает строго за структуру папок, манифест .psd1, справку about_*.help.txt и публикацию в Gallery, второй — за написание BDD/unit-тестов на Pester. Хороши тем, что не перегружают контекстное окно лишними инструкциями (например, про Windows Forms/WPF). [1] (https://www.skillsdirectory.com/skills/loopyluci-powershell-module-creation), [2] (https://www.skillsdirectory.com/skills/loopyluci-powershell-pester-testing)

2. Скиллы для выполнения команд в терминале (Guardrails)

Когда Claude Code работает в Windows/PowerShell, он часто ломается на экранировании кавычек, путях с обратным слешем (C:\...) и привычке писать bash-команды вроде /dev/null или grep. Эти скиллы решают проблему: [1] (https://github.com/nicoforclaude/claude-windows-shell), [2] (https://github.com/agent-shells/powershell-skills)
• agent-shells/powershell-skills — страховка при запуске команд.
	• Что умеет: Дает агенту безопасные паттерны выполнения команд, хелпер-скрипты для разрешения путей и классификации ошибок, а также совместимость между PowerShell 5.1 и PowerShell 7.
	• Установка: [1] (https://github.com/agent-shells/powershell-skills)bash
npm install -g @agent-shells/powershell-skills
powershell-skills install claude-code
Используйте код с осторожностью.
• nicoforclaude/claude-windows-shell — плагин против «башизмов».
	• Что умеет: Блокирует типичные ошибки Claude Code в Windows-окружении (потеря контекста директории после cd, неэкранированные пути, ошибки конвейера). [1] (https://github.com/nicoforclaude/claude-windows-shell)

3. Готовые промпты-персоны (Subagents) под разные версии PowerShell

Если нужно разделить разработку под старые серверы (Windows Server / AD / RSAT) и современный кроссплатформенный код, из репозитория awesome-claude-code-subagents можно забрать два отдельных профиля: [1] (https://github.com/VoltAgent/awesome-claude-code-subagents/blob/main/categories/02-language-specialists/powershell-5.1-expert.md), [2] (https://github.com/VoltAgent/awesome-claude-code-subagents/blob/main/categories/02-language-specialists/powershell-7-expert.md)
• powershell-5.1-expert.md — следит, чтобы агент случайно не использовал синтаксис PowerShell 7+ (тернарные операторы, && и т.д.) и правильно работал с .NET Framework.
• powershell-7-expert.md — наоборот, использует параллелизм (ForEach-Object -Parallel), современные классы и .NET 6/7+. [1] (https://github.com/VoltAgent/awesome-claude-code-subagents/blob/main/categories/02-language-specialists/powershell-7-expert.md), [2] (https://github.com/VoltAgent/awesome-claude-code-subagents/blob/main/categories/02-language-specialists/powershell-5.1-expert.md)

Что выбрать?

1. Для быстрого старта с модулями поставьте связку powershell-scripting (дает строгие правила по манифестам, PSScriptAnalyzer и Pester) + @agent-shells/powershell-skills (чтобы агент не спотыкался при запуске тестов и сборки в консоли).
2. В корень вашего репозитория с модулем дополнительно положите файл CLAUDE.md, где жестко зафиксируйте вашу структуру папок (src/Public, src/Private, tests/) и команду сборки (например, Invoke-Build) — скиллы дадут общие лучшие практики, а CLAUDE.md привяжет их к конкретной архитектуре вашего проекта. [1] (https://dev.to/omiossec/using-claude-code-in-a-powershell-project-an-introduction-56j9), [2] (https://github.com/agent-shells/powershell-skills), [3] (https://www.skillsdirectory.com/skills/purvanshbhatt-powershell-scripting)
Могу помочь с настройкой под ваш рабочий процесс:
Сгенерировать готовый CLAUDE.md для репозитория PowerShell-модуля (под ModuleBuilder + Invoke-Build + Pester)Собрать единый компактный SKILL.md, объединяющий лучшие правила из этих скиллов без лишней «воды»
