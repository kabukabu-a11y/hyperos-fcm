# HyperOS-FCM

![banner](banner.jpg)


**FCM push guardian for Chinese Xiaomi HyperOS** — a Shizuku / Shevery ADB module. Shell-only: it runs as the ADB shell identity (uid 2000), or as uid 0 when Shizuku itself runs in root mode, and refuses any other uid. Ported from [ColorOS-FCM](https://github.com/kabukabu-a11y/coloros-fcm) v0.2.0.

## Why push dies on China HyperOS

The main cause is not Doze. Xiaomi's process freezer **Greezer** freezes the `com.google.android.gms` uid a few seconds after the screen goes off. A frozen GMS cannot keep its FCM socket (mtalk.google.com:5228) or run its reconnect alarm, so messages arrive only when the screen wakes. AOSP Doze whitelisting and `RUN_ANY_IN_BACKGROUND` do not stop this freezer.

This module guards these routes with a detect → fix → verify cycle:

1. **Greezer exemption list** — `Settings.System MILLET_NO_RESTRICT_APP` (comma separated). Greezer skips packages in it. GMS is appended; every existing entry is kept. PowerKeeper rewrites this list on app installs/updates, so a 60-second watch re-adds GMS. If a read comes back empty (PowerKeeper rebuilding), nothing is written unless a cached copy exists.
2. **Night protection** (option `night`, on by default) — `Settings.System com.miui.game.allowlist` (underscore separated). HyperOS 4 freezes GMS overnight even when it is in the MILLET list; this list stops that. GMS is appended, and once per boot the value is nudged (a trailing `_`) because an identical write does not make the framework reload it. Turning the option off removes GMS only if this module added it.
2b. **Aurogon broadcast control** (option `aurogon`, on by default) — `Settings.Global aurogon_enable` can block `com.google.android.c2dm.intent.RECEIVE` to an app. The module keeps one marked section of its own that allows the FCM broadcast for guarded apps, leaves every other rule alone, and never overrides `broadcastctrl:false`. Turning the option off deletes only that section.
3. **Greezer GMS limiter** — `dumpsys greezer IM GMS disable` and `dumpsys greezer LM add com.google.android.gms`. Volatile; re-applied after each reboot.
4. **MIUI autostart** for guarded apps — app-ops `10008` (enforcement) and `10053` (UI switch, skipped where the build lacks it). Without it, GMS cannot start a killed app to deliver its message.
5. **Stopped state**, **Doze whitelist** and **standby bucket** — same as ColorOS-FCM (`cmd package unstop`, `deviceidle whitelist`, `am set-standby-bucket active`).
6. **Background app-ops** (option `bgops`, on by default) — `RUN_IN_BACKGROUND` / `RUN_ANY_IN_BACKGROUND` set to allow for guarded apps when they are ignored or denied.
7. **FCM connection protection** (option `conn`, off by default) — for CN Play services builds that are slow to reconnect: when the watch finds no FCM socket it thaws GMS and sends `GCM_RECONNECT` (at most every 5 minutes), and every patrol requests a reconnect.

After a repair, GMS is thawed (`com.xiaomi.mipush.REFRESH_WHITE_LIST_ACTION` with option -1, which changes no MiPush membership), asked to reconnect (`GCM_RECONNECT`), kicked with `GTALK_HEARTBEAT` (and `MCS_HEARTBEAT` to the legacy GSF when installed), and sent the three heartbeat broadcasts.

**FCM app finder** — lists user apps that declare an FCM/GCM receiver or `MESSAGING_EVENT` service, with their autostart state (enabled / partial / disabled), so you can add them as targets in one tap.

## Requirements

- Xiaomi / Redmi / POCO on **China HyperOS** with Google services working (Basic Google services on, Play services up to date)
- Shevery (or Shizuku-Next) activated via **wireless debugging / ADB**, or root mode
- Module settings: **Access mode = Full access** and **Allow background actions** on
- On Android 16+, shell may lack `WRITE_SETTINGS`; the module grants it to `com.android.shell` only after a Settings.System write was refused

## Installation

1. Download `HyperOS-FCM-0.3.0.zip` from Releases
2. Shevery → Modules → Install from ZIP
3. Apply the Access mode settings above, then run the module card's Action once
4. Add the apps you want push for: `targets.sh add org.telegram.messenger` (or from the WebUI)

## Usage

```
sh <MODDIR>/lib/check.sh            # read-only check (one-line JSON at the end)
sh <MODDIR>/lib/fix.sh              # exemptions + limiter + autostart + unstop + whitelist + heartbeat
sh <MODDIR>/lib/fix.sh --hb-only    # heartbeat broadcasts only
sh <MODDIR>/lib/fix.sh --net-bounce # airplane mode on for 3 s, then off: resets GMS reconnect backoff
sh <MODDIR>/lib/watch.sh 90 15 4    # short watch loop
sh <MODDIR>/service.sh --stop       # stop the background patrol
sh <MODDIR>/lib/targets.sh list|add <pkg>|remove <pkg>|reset
sh <MODDIR>/lib/scan.sh             # FCM apps on the device
sh <MODDIR>/lib/opts.sh list | set <night|aurogon|conn|bgops> <on|off> | watch <30|60|120>
sh <MODDIR>/lib/links.sh autostart|appdetails <pkg>|hidden <pkg>|battery|gcmdiag|bootid
```

- **Auto-guard (service.sh)**: initial recovery, a watch (30 / 60 / 120 s, default 60) of the exemption lists and the Aurogon rule, and a full patrol every 15 minutes (`config/interval`, 60–86400 s). Per-app repairs: at most 3 rounds per package per boot, 30 minutes apart.
- **Check items**: ROM / region, MILLET and game-allowlist membership, Greezer limiter, Greezer GMS freeze records (cumulative on-device history), FCM socket on 5228–5230, GcmService / MCS state, mtalk.google.com:5228 reachability (from the shell uid), GMS netpolicy block, per-app stopped / autostart / Doze / bucket / notification / background ops.
- If your MILLET list is genuinely empty, create `config/allow_empty_millet` to let the module write GMS alone.

## Limitations

- Not tested on a real device yet. Settings keys and Greezer commands follow public research on HyperOS 2–4 China builds; Xiaomi can change them in any update.
- `dumpsys greezer` output differs between builds; the limiter state may show as unavailable.
- Per-app **battery saver = No restrictions** in HyperOS's own UI is still worth setting for important apps.
- Network-level blocks (DNS, ports 5228–5230) are out of scope.

## Credits

Design follows ColorOS-FCM / Berry-FCM. HyperOS mechanisms are based on the public investigations and documented behavior of [HyperOS FCM Fix](https://github.com/dingwen07/hyperos-fcm-fix) (dingwen07: Greezer limiter, night protection, Aurogon, connection protection, auto unstop), [FCM Guard](https://github.com/ReedGAOOO/FCMGuard-HyperOS) (ReedGAOOO: GTALK/MCS heartbeat kick, autostart read-out, FCM app scan, diagnostics shortcut), Kr328/HyperOSFCMFix and kingwatam/hyperos-gms-fcm-fix. No code is copied from those projects; this is original shell code. MIT License.

---

# HyperOS-FCM（日本語）

**中国版 Xiaomi HyperOS 向け FCM プッシュ守護モジュール**。Shizuku / Shevery の ADB モジュール形式、純 shell（uid 2000、root モードの Shizuku なら uid 0）。ColorOS-FCM v0.2.0 からの移植。

## なぜ届かないか

主因は Doze ではなく、小米のプロセス凍結機構 **Greezer**。画面オフの数秒後に GMS の uid を凍結し、FCM ソケットと再接続アラームが止まる。Doze ホワイトリストや `RUN_ANY_IN_BACKGROUND` では防げない。

守る経路：

1. **Greezer 免除リスト** `MILLET_NO_RESTRICT_APP`（カンマ区切り）に GMS を追記。既存の登録は全部残す。PowerKeeper がアプリの更新時に書き換えるので、60秒ごとに見張って戻す。読み取りが空だった時は（再構築中の可能性）、キャッシュが無ければ書き込まない
2. **夜間保護**（`night`、既定オン）`com.miui.game.allowlist` に GMS を追記。HyperOS 4 は MILLET に入っていても夜間に GMS を凍結するため。同じ値の書き込みでは再読み込みされないので、起動ごとに一度だけ末尾の `_` で通知する。オフにすると、このモジュールが足した GMS だけを消す
3. **Aurogon 放送制御**（`aurogon`、既定オン）`aurogon_enable` が対象アプリへの FCM 放送を止めないよう、印付きの自前ルールを1つだけ維持。他のルールは触らず、`broadcastctrl:false` は上書きしない
4. **Greezer の GMS リミッター** を無効化（再起動で戻るので毎回かけ直す）
5. **MIUI 自動起動**（app-op 10008 / 10053）を守護対象アプリに許可。これが無いと、殺されたアプリを GMS が起こせない
6. stopped 解除・Doze ホワイトリスト・スタンバイバケット固定は ColorOS-FCM と同じ
7. **バックグラウンド実行の許可**（`bgops`、既定オン）対象アプリの RUN_IN_BACKGROUND が拒否されていれば許可
8. **接続保護**（`conn`、既定オフ）FCM ソケットが無ければ解凍＋再接続（5分に1回まで）、巡回ごとにも再接続要求

ほかに、FCM を使うアプリの一覧（自動起動の状態つき、ワンタップで対象に追加）、GMS の FCM 診断画面・自動起動管理画面へのショートカット。オプションは WebUI か `opts.sh` で切り替え

修復後は GMS を解凍 → `GCM_RECONNECT` → GTALK/MCS heartbeat → 3種 heartbeat。

## 使い方

1. Releases の `HyperOS-FCM-0.3.0.zip` を Shevery → Modules → Install from ZIP
2. Access mode = Full access、Allow background actions をオン
3. モジュールカードの Action を一度実行
4. 通知を守りたいアプリを `targets.sh add <パッケージ名>` か WebUI で追加

## 注意

- HyperOS OS4.0.7.0（中国版）の実機で check / fix の動作を確認（v0.2.0）。v0.3.0 の修正点は実機未確認
- GMS が一度つながらないと再接続が 1 時間以上先になることがある（バックオフ）。そのときは WebUI の「ネットワーク再接続」（機内モード 3 秒）で待ちを解除できる
- 大事なアプリは HyperOS の設定で「省電力 = 制限なし」もしておくと確実
- MILLET リストが本当に空の端末では `config/allow_empty_millet` を作ると GMS 単独で書き込む

MIT License.

## Data / データの場所

Settings (targets, options) and state (history, last check) are kept in `/data/local/tmp/hyperos_fcm`, outside the module folder, so updates keep them and the module manager can replace the module. Delete that folder to reset.

設定（対象アプリ・オプション）と状態（履歴・最後のチェック結果）はモジュールの外の `/data/local/tmp/hyperos_fcm` に保存します。更新しても残り、管理アプリがモジュールを入れ替えられます。初期化したいときはこのフォルダを消してください。

Updating from an older version in Shizuku-Next fails with NOT_A_MODULE once; remove the old module folder first: `rm -rf /sdcard/Android/data/moe.shizuku.privileged.api/files/adb_modules/hyperos_fcm` / 旧版からの更新が NOT_A_MODULE になる場合は、上のコマンドで旧モジュールのフォルダを消してから入れてください。
