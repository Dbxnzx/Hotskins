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
2. **Найти карты** — приложение открывает `/private/var/mobile/Library/Passes/Cards`
   и показывает список карт с превью текущего скина.
3. Тап по карте → выбрать фото → приложение собирает 11 файлов, пишет их в
   `<card-id>.pkpass` и портит кэш отрисовки.
4. Смахнуть Wallet из переключателя приложений и открыть заново. Если фон не
   сменился — перезагрузить устройство.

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
