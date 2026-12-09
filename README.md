# HyperOS-FCM

**FCM push guardian for Chinese Xiaomi HyperOS** — a Shizuku / Shevery ADB module. Shell-only: it runs as the ADB shell identity (uid 2000), or as uid 0 when Shizuku itself runs in root mode, and refuses any other uid. Ported from [ColorOS-FCM](https://github.com/kabukabu-a11y/coloros-fcm) v0.2.0.

## Why push dies on China HyperOS

The main cause is not Doze. Xiaomi's process freezer **Greezer** freezes the `com.google.android.gms` uid a few seconds after the screen goes off. A frozen GMS cannot keep its FCM socket (mtalk.google.com:5228) or run its reconnect alarm, so messages arrive only when the screen wakes. AOSP Doze whitelisting and `RUN_ANY_IN_BACKGROUND` do not stop this freezer.

This module guards these routes with a detect → fix → verify cycle:

1. **Greezer exemption list** — `Settings.System MILLET_NO_RESTRICT_APP` (comma separated). Greezer skips packages in it. GMS is appended; every existing entry is kept. PowerKeeper rewrites this list on app installs/updates, so a 60-second watch re-adds GMS. If a read comes back empty (PowerKeeper rebuilding), nothing is written unless a cached copy exists.
2. **Second freeze gate** — `Settings.System com.miui.game.allowlist` (underscore separated, HyperOS 4). GMS is appended.
3. **Greezer GMS limiter** — `dumpsys greezer IM GMS disable` and `dumpsys greezer LM add com.google.android.gms`. Volatile; re-applied after each reboot.
4. **MIUI autostart** for guarded apps — app-ops `10008` (enforcement) and `10053` (UI switch, skipped where the build lacks it). Without it, GMS cannot start a killed app to deliver its message.
5. **Stopped state**, **Doze whitelist** and **standby bucket** — same as ColorOS-FCM (`cmd package unstop`, `deviceidle whitelist`, `am set-standby-bucket active`).

After a repair, GMS is thawed (`com.xiaomi.mipush.REFRESH_WHITE_LIST_ACTION` with option -1, which changes no MiPush membership), asked to reconnect (`GCM_RECONNECT`), and sent the three heartbeat broadcasts.

## Requirements

- Xiaomi / Redmi / POCO on **China HyperOS** with Google services working (Basic Google services on, Play services up to date)
- Shevery (or Shizuku-Next) activated via **wireless debugging / ADB**, or root mode
- Module settings: **Access mode = Full access** and **Allow background actions** on
- On Android 16+, shell may lack `WRITE_SETTINGS`; the module grants it to `com.android.shell` only after a Settings.System write was refused

## Installation

1. Download `dist/HyperOS-FCM-0.1.0.zip`
2. Shevery → Modules → Install from ZIP
3. Apply the Access mode settings above, then run the module card's Action once
4. Add the apps you want push for: `targets.sh add org.telegram.messenger` (or from the WebUI)

## Usage

```
sh <MODDIR>/lib/check.sh            # read-only check (one-line JSON at the end)
sh <MODDIR>/lib/fix.sh              # exemptions + limiter + autostart + unstop + whitelist + heartbeat
sh <MODDIR>/lib/fix.sh --hb-only    # heartbeat broadcasts only
sh <MODDIR>/lib/watch.sh 90 15 4    # short watch loop
sh <MODDIR>/service.sh --stop       # stop the background patrol
sh <MODDIR>/lib/targets.sh list|add <pkg>|remove <pkg>|reset
sh <MODDIR>/lib/links.sh autostart|appdetails <pkg>|battery|bootid
```

- **Auto-guard (service.sh)**: initial recovery, a 60-second watch of the two exemption lists, and a full patrol every 15 minutes (`config/interval`, 60–86400 s). Per-app repairs: at most 3 rounds per package per boot, 30 minutes apart.
- **Check items**: ROM / region, MILLET and game-allowlist membership, Greezer limiter, Greezer GMS freeze records (cumulative on-device history), FCM socket on 5228–5230, GcmService / MCS state, per-app stopped / autostart / Doze / bucket / notification / background ops.
- If your MILLET list is genuinely empty, create `config/allow_empty_millet` to let the module write GMS alone.

## Limitations

- Not tested on a real device yet. Settings keys and Greezer commands follow public research on HyperOS 2–4 China builds; Xiaomi can change them in any update.
- `dumpsys greezer` output differs between builds; the limiter state may show as unavailable.
- Per-app **battery saver = No restrictions** in HyperOS's own UI is still worth setting for important apps.
- Network-level blocks (DNS, ports 5228–5230) are out of scope.

## Credits

Design follows ColorOS-FCM / Berry-FCM. HyperOS mechanisms are based on the public investigations in dingwen07/hyperos-fcm-fix, Kr328/HyperOSFCMFix and kingwatam/hyperos-gms-fcm-fix. Original shell code. MIT License.

---

# HyperOS-FCM（日本語）

**中国版 Xiaomi HyperOS 向け FCM プッシュ守護モジュール**。Shizuku / Shevery の ADB モジュール形式、純 shell（uid 2000、root モードの Shizuku なら uid 0）。ColorOS-FCM v0.2.0 からの移植。

## なぜ届かないか

主因は Doze ではなく、小米のプロセス凍結機構 **Greezer**。画面オフの数秒後に GMS の uid を凍結し、FCM ソケットと再接続アラームが止まる。Doze ホワイトリストや `RUN_ANY_IN_BACKGROUND` では防げない。

守る経路：

1. **Greezer 免除リスト** `MILLET_NO_RESTRICT_APP`（カンマ区切り）に GMS を追記。既存の登録は全部残す。PowerKeeper がアプリの更新時に書き換えるので、60秒ごとに見張って戻す。読み取りが空だった時は（再構築中の可能性）、キャッシュが無ければ書き込まない
2. **第2の凍結ゲート** `com.miui.game.allowlist`（アンダースコア区切り、HyperOS 4）に GMS を追記
3. **Greezer の GMS リミッター** を無効化（再起動で戻るので毎回かけ直す）
4. **MIUI 自動起動**（app-op 10008 / 10053）を守護対象アプリに許可。これが無いと、殺されたアプリを GMS が起こせない
5. stopped 解除・Doze ホワイトリスト・スタンバイバケット固定は ColorOS-FCM と同じ

修復後は GMS を解凍 → `GCM_RECONNECT` → 3種 heartbeat。

## 使い方

1. `dist/HyperOS-FCM-0.1.0.zip` を Shevery → Modules → Install from ZIP
2. Access mode = Full access、Allow background actions をオン
3. モジュールカードの Action を一度実行
4. 通知を守りたいアプリを `targets.sh add <パッケージ名>` か WebUI で追加

## 注意

- 実機未検証。設定キーと Greezer コマンドは HyperOS 2〜4 中国版の公開調査に基づく。アップデートで変わる可能性あり
- 大事なアプリは HyperOS の設定で「省電力 = 制限なし」もしておくと確実
- MILLET リストが本当に空の端末では `config/allow_empty_millet` を作ると GMS 単独で書き込む

MIT License.
