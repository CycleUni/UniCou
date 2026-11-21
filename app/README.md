# UniCou App

UniCou 的 Flutter 前端（iOS、Android、Web）。設計見後端 repo 的 `docs/02-SDD.md` §16，任務見 `docs/03-dev-plan.md`（M*-F*）。

## 狀態

M0 完成 F01～F07：專案骨架（Riverpod、go_router、dio、freezed、gen-l10n zh_TW、嚴格 lint）、adaptive layout 與共用元件（含三斷點 golden）、API client 與三種 TokenStore（cookie／bearer 後備／原生）、錯誤碼翻譯與檢查工具、路由與守衛、App Worker（Static Assets）建置與部署設定、CI。

## 開發

需要 Flutter 3.50 以上與 Node 22 以上（wrangler）。

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs
flutter analyze && flutter test
```

| 命令 | 用途 |
|---|---|
| `flutter run -d chrome --dart-define-from-file=env/local.json` | 本機開發（API 在 `http://localhost:8787`） |
| `tool/build_web.sh --mode root --env staging` | W 階段建置（`<base href="/">`） |
| `tool/build_web.sh --mode route --prefix /app --env staging-domain` | D 階段建置（資產在 `/app/`） |
| `npx wrangler dev --port 8080` | 以 App Worker 在本機提供 `build/site`（含 SPA fallback 與 `_headers`） |
| `dart run tool/check_error_codes.dart --codes <error-codes.json> [--write]` | 檢查後端錯誤碼都有翻譯；`--write` 重新產生查表 |
| `flutter test --tags golden` / `--update-goldens` | golden 圖（在 macOS 產生與比對） |

`env/*.json` 的 `acct`、`unicou.example`、`TODO_TURNSTILE_SITE_KEY` 是佔位值，正式部署前要換成真實值（A-08）。
