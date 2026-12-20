# SidexPlayer

Музыкальный плеер для iPhone на SwiftUI: своя музыка и голосовые, плейлисты, Коран с переводом, время намаза, бесплатная онлайн-музыка, эквалайзер, виджет, светлая и тёмная тема.

## Как получить IPA
Каждый пуш в `main` запускает GitHub Actions. Он собирает IPA без подписи и выкладывает его в **Releases** как `build-<номер>` с файлом `SidexPlayer-<номер>.ipa` и скриншотами из симулятора. IPA подписывается своим сертификатом и ставится на iPhone.

Запустить сборку вручную: вкладка **Actions** → **Build IPA** → **Run workflow**.

## Сборка на Mac (по желанию)
```
brew install xcodegen
xcodegen generate
open SidexPlayer.xcodeproj
```
Проект генерируется из `project.yml`. Файлы `.xcodeproj` и `Info.plist` в репозиторий не коммитятся.

## Структура
- `SidexPlayer/`: приложение (модели, плеер, эквалайзер, онлайн-сервисы, экраны в `Views/`)
- `Shared/`: общий код приложения и виджета (тема, кнопки виджета)
- `SidexWidget/`: виджет для главного экрана
- `.github/workflows/build.yml`: сборка IPA и скриншоты

Подробности для ИИ-агентов (Codex и другие) лежат в [AGENTS.md](AGENTS.md).

## Источники
Только бесплатные и легальные: mp3quran.net, alquran.cloud, Audius, LRCLIB, Aladhan.
