# Релизы и CI/CD

## Ветки и автоматизация

- **`dev`** — основная ветка разработки. При открытии Pull Request в `main` запускается [ci.yml](.github/workflows/ci.yml) (`swift test` и сборка release-бинарника на `macos-latest`).
- **`main`** — релизная ветка. При `push` (мердже) в `main` запускается [release.yml](.github/workflows/release.yml).

## Как выпустить релиз

1. В ветке `dev` обновите `VERSION` и `BUILD` в файле `VERSION`, например:
   ```env
   VERSION=1.6.1
   BUILD=29
   ```
2. Убедитесь, что CI на PR в `main` прошёл успешно.
3. Смерджите `dev` в `main`.
4. Workflow [release.yml](.github/workflows/release.yml) автоматически:
   - проверит, что тега `v<VERSION>` ещё нет;
   - запустит `swift test`;
   - соберёт `Just Screenshot.app` строго под **Apple Silicon (`arm64`)** через `./scripts/build.sh` и упакует `JustScreenshot-v<VERSION>.zip` и `JustScreenshot-v<VERSION>.dmg`;
   - обновит и подпишет `appcast.xml` (если задан секрет `SPARKLE_PRIVATE_KEY`) и закоммитит его в `main` с `[skip ci]`;
   - создаст тег `v<VERSION>` и опубликует GitHub Release с `.dmg`, `.zip` и `appcast.xml`.

> `scripts/build.sh` и `scripts/build_dmg.sh` используются в CI и для локальной сборки — удалять их не нужно.

## GitHub Secrets

В **Settings → Secrets and variables → Actions** можно задать:

| Секрет | Назначение | Обязательность |
|---|---|---|
| `SPARKLE_PRIVATE_KEY` | Содержимое `certificates/sparkle_priv.key` для Ed25519-подписи `appcast.xml` | Нужен для автообновлений Sparkle |
| `MACOS_CERTIFICATE_P12` | Сертификат подписи `.p12` в base64 (`base64 -i cert.p12 \| pbcopy`) | Опционально (без него будет ad-hoc подпись `-`) |
| `MACOS_CERTIFICATE_PASSWORD` | Пароль от `.p12` | Нужен, если задан `MACOS_CERTIFICATE_P12` |
| `APPLE_ID` | Apple ID для нотаризации (`xcrun notarytool`) | Опционально (при Developer ID подписи) |
| `APPLE_TEAM_ID` | Team ID разработчика Apple | Нужен, если задан `APPLE_ID` |
| `APPLE_APP_PASSWORD` | App-specific password для `notarytool` | Нужен, если задан `APPLE_ID` |

> **Безопасность:** не храните приватный ключ `certificates/sparkle_priv.key` и `.p12`/`.key` файлы в папке `~/Documents`, если она синхронизируется с iCloud Drive или резервными копиями. После настройки GitHub Secrets перенесите локальную копию ключей в Keychain или зашифрованный менеджер паролей.
