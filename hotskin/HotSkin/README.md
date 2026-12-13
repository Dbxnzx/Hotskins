# HotSkin — скины карт Wallet без pairing

Приложение под hotd0g: даёшь фото — оно само собирает нужные файлы и переписывает
скин карты прямо на устройстве. Ни pairing-файла, ни туннеля `10.7.0.1`, ни
компьютера, ни Rust-прослойки `AirliftFFI`.

## Что внутри

```
HotSkin/
├── Skins.xcodeproj          # готовый проект (Xcode 16+, синхронизированная папка Sources)
├── Info.plist
└── Sources/
    ├── HotSkinApp.swift     # точка входа
    ├── ContentView.swift    # экран: доступ → карты → лог
    ├── SkinRenderer.swift   # фото → 11 файлов Wallet
    ├── Icon*.png            # иконка приложения (без asset catalog)
    ├── PasscodeSkin.swift   # фото → тайлы клавиатуры (выключено, см. ниже)
    ├── PasscodeTheme.swift  # разбор пакета .passthm (выключено)
    ├── ZipArchive.swift     # минимальный zip-ридер (stored + deflate)
    ├── HDWallet.h/.m        # слой Wallet: список карт, запись скинов, сброс кэша
    ├── Hotd0gShim.h/.m      # вендоренный shim hotd0g (GPL-3.0) + наши правки
    └── BridgingHeader.h
```

## Как собрать

1. Открыть `Skins.xcodeproj` в Xcode.
2. Выбрать target **Skins** → Signing & Capabilities → **Team** = свой Apple ID
   (Personal Team подходит; App Group не нужен — наоборот, без него путь идёт через hotd0g).
3. Подключить iPhone, выбрать его как destination, **Run**.
4. На телефоне: Настройки → Основные → VPN и управление устройством → доверить профилю.

Сборка из терминала (без подписи, только проверка компиляции):

```bash
xcodebuild -project Skins.xcodeproj -scheme Skins -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath build/DD CODE_SIGNING_ALLOWED=NO build
```

## Как пользоваться

1. **Выбрать папку-носитель** — один раз, любую папку в «На iPhone». Это bookmark,
   из которого hotd0g берёт FileProvider-идентификатор; без него доступа нет.
2. **Вкладка «Карты»** — приложение открывает `/private/var/mobile/Library/Passes/Cards`
   и показывает карты с превью их текущего скина. Тап по карте → фото → 11 файлов
   пишутся в `<card-id>.pkpass`, кэш отрисовки портится. Затем смахнуть Wallet из
   переключателя приложений; если фон не сменился — перезагрузить устройство.
Вкладка «Пароль» (тема клавиатуры) сейчас выключена — см. раздел ниже.

## Как это работает под капотом

- **Доступ.** `hd_direct_grant()` идёт от самого глубокого предка, который процесс
  может `lstat` (обычно `/private/var`), вниз по одной компоненте: grant inode →
  `opendir` → `readdir` → следующий inode. Это маршрут `LocalStorage fid=<inode>`
  от `siriactionsd`. Никакого свипа по миллиону inode — несколько XPC-раундов на путь.
- **Освобождение.** Промежуточные расширения освобождаются по мере спуска, целевое —
  сразу после операции (`hd_release_extension`). На листинг — один grant, на запись
  карты — один, на кэш — до двух. Двадцать карт не оставляют двадцать расширений.
- **Запись.** Обычный `NSFileManager`/POSIX после grant. Права (`0644`) и класс защиты
  данных берутся у старого файла — `passd` должен суметь прочитать новый.
- **Кэш.** `FrontFace`/`Preview`/`PlaceHolder` в `<id>.cache` и `<id>.pkcache`
  затираются мусором — тот же приём, что в AirCard, чтобы Wallet перерисовал карту.
- **Файлы скина.** `cardBackgroundCombined`, `diffuse`, `background`, `strip` в
  `@3x` (1536×969) и `@2x` (1024×646) + три PDF — ровно набор AirCard.

## Обои PosterBoard (Tendies): выключено

Вкладка «Обои» спрятана за флагом `posterEnabled = false` в `ContentView.swift`.
Причина: обои живут в контейнере `com.apple.PosterBoard`, и пока не подтверждено, что
hotd0g его достаёт, писать дескрипторы некуда. Код пробы и разбора `.tendies` оставлен —
включается одним флагом, если доступ подтвердится.

## Как это устроено (для истории)

Обои Tendies живут в **чужом контейнере** `com.apple.PosterBoard`:

```
<container com.apple.PosterBoard>/Library/Application Support/
    PRBPosterExtensionDataStore/<версия>/Extensions/<расширение>/descriptors/<UUID>/
<container com.apple.PosterBoard>/Library/Preferences/com.apple.PosterBoard.unprotectedUserDefaults.plist
```

Маршрут доступа: inode-walk (`hd_direct_grant`) до контейнеров не доходит, поэтому
добавлен `hd_container_grant()`, который сначала пробует walk, а при отказе идёт
PhotosFileProvider-traversal (`hd_photos_grant`) — тот самый, что в hotd0g открывает
`/private/var/mobile/Containers`. Проверка перечисляет контейнеры, читает
`.com.apple.mobile_container_manager.metadata.plist`, находит `com.apple.PosterBoard`
и показывает версии хранилища и имена расширений.

Кнопка «Проверить PosterBoard» ничего не пишет — только читает.

### Разбор `.tendies`

`.tendies` — это zip с деревом контейнера PosterBoard (анимированные обои):

```
Container/Library/Application Support/PRBPosterExtensionDataStore/<версия>/
    Extensions/<bundle-id расширения>/descriptors/<UUID>/…
preview.jpg | Images/… | .heic/.png/.jpg
```

Кнопка «Разобрать .tendies» читает пакет **не записывая ничего** и печатает: размер,
число записей, число картинок, распакованный объём, наличие дерева `Container`, форматы
картинок, верхний уровень путей и предупреждение, если внутри лежит
`PBFPosterExtensionDataStoreSQLiteDatabase.sqlite3` (это база PosterBoard — пакет с ней
трогать нельзя).

Инъекция — следующий шаг, и она зависит от проверки выше: если контейнер
`com.apple.PosterBoard` недоступен, писать дескрипторы некуда.

### Почему не worse_query

`worse_query` требует entitlement **App Group** (подпись бесплатным Apple ID его не даёт)
и пропатчен в iOS 27.3 beta 2. Для контейнеров он не нужен: hotd0g достаёт их через
PhotosFileProvider, а запись идёт тем же циклом grant → операция → release.

## Тема клавиатуры пароля: реализовано, но не работает на iOS 27

Код есть и **пишет корректно**, но на iOS 27.x тема не отображается, поэтому вкладка
спрятана за флагом `keypadEnabled` в `ContentView.swift` (по умолчанию `false`).

Что проверено на устройстве (iPhone 15, iOS 27.x):

- грант на `Library/Caches` выдаётся записываемым;
- файлы клавиатуры **реально пишутся** в `TelephonyUI-10` и `TelephonyUI-9`:
  `verify en-3---white-bold.png: ok (4153/4153 B)`, каталог вырос с 49 до 119 записей;
- имена совпадают с системными (`_big`, `en-0---white.png`, `en-2-A B C--white.png`),
  то есть схема AirCard на этом билде верна;
- полная перезагрузка устройства тему не включает.

Вывод: на iOS 27 SpringBoard рисует клавиатуру блокировки не из этого кэша. Файлы
ложатся рядом с системными и не читаются. Это не ошибка записи — механизм на этой
прошивке мёртв; на iOS 15–18, где кэш был источником картинок, он должен работать.

Как включить обратно для проверки на старой прошивке: поставить `keypadEnabled = true`.
Тогда вернутся вторая вкладка, предпросмотр, режимы «Бесшовно»/«Круги» и импорт
`.passthm`.

### Что там внутри (для истории)

Фото режется на 10 тайлов сетки 915×1148 (ячейки 305×287, «0» на всю ширину) в одном из
двух режимов — «Бесшовно» или «Круги» (вырезка 225×225). Каждый тайл пишется под все
имена, которые может запросить iOS: язык × цифра × подпись × начертание, плюс маркер
`_big`. Пакет `.passthm` (zip с готовыми `TelephonyUI-N/…` файлами) принимается как есть,
без пересборки имён; zip читается встроенным ридером (`ZipArchive.swift`, stored + deflate).

## Проверено на устройстве

iOS 27.x (iPhone 15): доступ к `Passes/Cards` получен маршрутом
`LocalStorage fid=<inode>`, расширение выдано записываемым, скин записан в
`.pkpass` и Wallet перерисовал карту. Компьютер, pairing-файл и туннель не
участвовали.

Если на другой прошивке что-то из этого сломается:

| Симптом | Что значит |
|---|---|
| `no access to Passes/Cards: …` | grant по inode не прошёл: в логе будет `direct grant …: anchor …` и конкретная компонента, на которой отказали |
| `N file(s) could not be written` | расширение выдано read-only — демон счёл папку неwritable; тогда запись надо вести не через `LocalStorage`, а через маршрут `PhotosFileProvider` (он в шиме есть, `hd_photos_grant`) |
| `Siri Shortcuts service unavailable … 4097` | подпись не совпадает с bundle id, или iOS ещё не зарегистрировала приложение (переустановить/перезагрузить) |
| карты нашлись, скин не применился | кэш не сброшен: проверить в логе строку `cache: … leaf file(s) invalidated` |

## Лицензия

`Hotd0gShim.h/.m` — вендоренный код hotd0g (Simon Münch, GPL-3.0-or-later), с
добавленными `hd_set_carrier_bookmark`, `hd_direct_grant`, `hd_release_extension`.
Поэтому проект в целом — **GPL-3.0-or-later**. Для личной сборки на своё
устройство это ничего не меняет; для распространения — обязывает.

## Дальше

- Прикрутить полноценный UI AirCard (сетка карт, кроп фото, палитра) — сейчас
  интерфейс минимальный, но сценарий тот же.
- Иконка приложения, нормальные названия карт (по `pass.json` сети/банка).
