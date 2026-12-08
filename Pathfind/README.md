# pathfind

пакет для roblox: навигация по `PathfindingService`, utility-мозг, боевой слой через knit-remotes игры, визуализация на `Beam`.

## структура

```
pathfind/
  init.lua              фасад: new / start / stop / goto / бой
  core/
    config.lua          настройки (motor, perception, nav, brain, combat, visual)
    util.lua            лучи, миры, мелочи
    motor.lua           тело: move, прыжки, спринт
    perception.lua      цели, видимость, hp
    navigator.lua       путь, вейпоинты, застревания, восстановление
    brain.lua           выбор поведения (utility)
    telemetry.lua       fps, dps, отчёт
  visual/
    visual.lua          пунктирные beams, трейл, аура, фокус
    ui.lua              панель старт/стоп
  adapters/
    generic.lua         обычные игроки из players
    jjk.lua             info-флаги, sprint, speed игры
  game/                 игровой слой (remotes игры 3508322461)
    remotes.lua         knit: getservice, re-события, fire с pcall
    moveset.lua         character.moveset: key, service, tip, readiness
    combat.lua          m1, скиллы, блок, дэш, чейз
    domain.lua          workspace.domains: внутри или снаружи, точка выхода
    agent.lua           блок/уклонение/скиллы/м1 по ситуации
```

## подключение

```lua
local Pathfind = require(game.ReplicatedStorage.Pathfind)
local bot = Pathfind.new({ brain = { mode = "path" }, visual = { enabled = true } })
bot:Start()
bot:GoTo(Vector3.new(0, 5, 40))
```

## бой

работает через remotes игры (knit). если remote не найден — просто ничего не шлём.

```lua
bot:Attack()                 -- m1 по текущей цели
bot:Block(true)              -- включить блок
bot:Dash("Front")            -- дэш вперёд
bot:UseSkill("Lapse Blue")   -- скилл по имени из character.moveset
bot:GetSkills()              -- список скиллов с атрибутами
bot:InDomain()               -- стоим ли в куполе
```

домейны: если мы внутри `workspace.Domains`, бот сам строит цель на выход и дэшит наружу.
в бою агент сначала блокирует/уклоняется, потом кидает готовые скиллы, потом бьёт m1.

## где примеры

клиентские скрипты лежат рядом, в `PATHFIND USAGE/EXECUTOR`: загрузчик, готовая сборка
и примеры на клик мышью.

## сборка

`tools/build.py` собирает всё в один файл: `dist/pathfind.lua` и `dist/pathfind_executor.lua`.
