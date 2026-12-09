# HyperOS-FCM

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
sh <MODDIR>/lib/opts.sh list | set <night|aurogon|conn|bgops> <on|off> | watch <30|60|120> | lang <auto|ja|zh-CN>
sh <MODDIR>/lib/links.sh autostart|appdetails <pkg>|hidden <pkg>|battery|gcmdiag|bootid
```

- **Auto-guard (service.sh)**: initial recovery, a watch (30 / 60 / 120 s, default 60) of the exemption lists and the Aurogon rule, and a full patrol every 15 minutes (`config/interval`, 60–86400 s). Per-app repairs: at most 3 rounds per package per boot, 30 minutes apart.
- **Check items**: ROM / region, MILLET and game-allowlist membership, Greezer limiter, Greezer GMS freeze records (cumulative on-device history), FCM socket on 5228–5230, GcmService / MCS state, mtalk.google.com:5228 reachability (from the shell uid), GMS netpolicy block, per-app stopped / autostart / Doze / bucket / notification / background ops.
- **Language**: the WebUI and CLI scripts support Japanese (`ja`) and Simplified Chinese (`zh-CN`). By default (`auto`), the language follows the device/browser locale (`zh*` → Simplified Chinese, otherwise Japanese); you can override it from the WebUI header selector or `opts.sh lang <auto|ja|zh-CN>` (or `HYPEROS_FCM_LANG=zh-CN` for a single CLI run).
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

ほかに、FCM を使うアプリの一覧（自動起動の状態つき、ワンタップで対象に追加）、GMS の FCM 診断画面・自動起動管理画面へのショートカット、日本語 / 簡体字中国語の切り替え（既定は端末・ブラウザ言語の自動判別、`opts.sh lang <auto|ja|zh-CN>` または WebUI 右上から切替可能）。オプションは WebUI か `opts.sh` で切り替え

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

---

# HyperOS-FCM（简体中文）

**面向国行小米 HyperOS（澎湃 OS）的 FCM 推送守护模块** —— 基于 Shizuku / Shevery 的纯 Shell ADB 模块，仅使用 ADB shell（uid 2000）或 root 模式下的 Shizuku（uid 0）运行，拒绝其他 uid。移植自 [ColorOS-FCM](https://github.com/kabukabu-a11y/coloros-fcm) v0.2.0。

## 为什么国行 HyperOS 收不到 FCM 推送

主要原因不是 Doze 省电，而是小米的进程冻结机制 **Greezer（墓碑）**。息屏几秒后，Greezer 会冻结 `com.google.android.gms` 的 uid，导致 GMS 无法维持 FCM 长连接（`mtalk.google.com:5228`）也无法触发重连定时任务，消息只能等到亮屏后才收到。AOSP Doze 白名单与 `RUN_ANY_IN_BACKGROUND` 无法阻止 Greezer 冻结。

本模块通过「检测 → 修复 → 验证」循环守护以下路径：

1. **Greezer 冻结豁免列表** —— `Settings.System MILLET_NO_RESTRICT_APP`（逗号分隔）。Greezer 会跳过该列表中的应用。本模块以追加方式写入 GMS，保留所有已有条目；由于 PowerKeeper 会在安装/更新应用时重写该列表，后台每 60 秒巡查并补回 GMS。若读取结果为空（可能是 PowerKeeper 正在重建列表），除非已有本地缓存，否则不盲目覆盖。
2. **夜间保护**（选项 `night`，默认开启）—— `Settings.System com.miui.game.allowlist`（下划线分隔）。HyperOS 4 即使在 MILLET 列表中仍可能在夜间冻结 GMS，此白名单可避免夜间被冻。追加 GMS 后，每次开机触发一次尾部 `_` 变更以通知框架重新加载。关闭选项时，仅移除本模块添加的 GMS 条目。
2b. **Aurogon 广播控制**（选项 `aurogon`，默认开启）—— `Settings.Global aurogon_enable` 可能会拦截发往应用的 `com.google.android.c2dm.intent.RECEIVE` 广播。本模块维护一段带专属标记的规则以放行守护目标的 FCM 广播，不改动其他规则，也不会覆盖 `broadcastctrl:false`。关闭选项时仅删除本模块规则。
3. **Greezer GMS 限制器** —— 执行 `dumpsys greezer IM GMS disable` 与 `dumpsys greezer LM add com.google.android.gms`。重启后会失效，模块会在每次重启后自动重新应用。
4. **MIUI 自启动** —— 为守护目标放行 app-ops `10008`（实际生效）与 `10053`（设置界面开关，部分版本无此项则跳过）。否则 GMS 无法拉起已退出的应用以投递消息。
5. **stopped 停止状态、Doze 电池优化白名单与应用待机分组** —— 与 ColorOS-FCM 相同（`cmd package unstop`、`deviceidle whitelist`、`am set-standby-bucket active`）。
6. **后台运行权限**（选项 `bgops`，默认开启）—— 若守护目标的 `RUN_IN_BACKGROUND` / `RUN_ANY_IN_BACKGROUND` 被忽略或拒绝，自动设为允许。
7. **FCM 连接保护**（选项 `conn`，默认关闭）—— 针对国行 Play 服务重连偏慢的场景：监控发现缺少 FCM Socket 时解冻 GMS 并发送 `GCM_RECONNECT`（每 5 分钟最多一次），且每次定期巡检都会请求重连。

修复完成后，模块会解冻 GMS（通过带 `option -1` 的 `com.xiaomi.mipush.REFRESH_WHITE_LIST_ACTION`，不改变 MiPush 成员），请求重连（`GCM_RECONNECT`），触发 `GTALK_HEARTBEAT`（若安装了旧版 GSF 也会向其发送 `MCS_HEARTBEAT`），并发送 3 种心跳广播。

此外还提供 **FCM 应用扫描器**（列出声明了 FCM/GCM 接收器或 `MESSAGING_EVENT` 服务的用户应用及自启动状态，支持一键加入守护）、GMS FCM 诊断界面与自启动管理界面快捷入口，以及 **简体中文 / 日语** 界面与命令行输出切换（默认 `auto` 自动跟随设备/浏览器语言，也可通过 WebUI 右上角或 `opts.sh lang <auto|ja|zh-CN>` 手动切换）。

## 运行要求

- 运行**国行 HyperOS** 且 Google 基础服务正常开启（Play 服务已更新）的小米 / Redmi / POCO 设备
- 通过**无线调试 / ADB** 或 root 模式激活的 Shevery（或 Shizuku-Next）
- 模块权限设置：**Access mode = Full access**，并开启 **Allow background actions**
- Android 16+ 上 shell 可能缺少 `WRITE_SETTINGS` 权限；模块仅在 `Settings.System` 写入被拒绝后才为 `com.android.shell` 授予该权限

## 安装方法

1. 从 Releases 下载 `HyperOS-FCM-0.3.0.zip`
2. 打开 Shevery → Modules → Install from ZIP 安装模块
3. 按上述要求配置模块权限，然后点击模块卡片的 Action 运行一次
4. 通过 WebUI 或执行 `targets.sh add org.telegram.messenger` 添加需要守护推送的应用

## 命令行用法

```
sh <MODDIR>/lib/check.sh            # 只读诊断（末尾输出单行 JSON）
sh <MODDIR>/lib/fix.sh              # 豁免列表 + 限制器 + 自启动 + unstop + 白名单 + 心跳
sh <MODDIR>/lib/fix.sh --hb-only    # 仅发送 3 种心跳广播
sh <MODDIR>/lib/fix.sh --net-bounce # 开启飞行模式 3 秒后关闭：重置 GMS 重连退避等待
sh <MODDIR>/lib/watch.sh 90 15 4    # 短时交互监控循环
sh <MODDIR>/service.sh --stop       # 停止后台定期巡检
sh <MODDIR>/lib/targets.sh list|add <pkg>|remove <pkg>|reset
sh <MODDIR>/lib/scan.sh             # 扫描设备上使用 FCM 的应用
sh <MODDIR>/lib/opts.sh list | set <night|aurogon|conn|bgops> <on|off> | watch <30|60|120> | lang <auto|ja|zh-CN>
sh <MODDIR>/lib/links.sh autostart|appdetails <pkg>|hidden <pkg>|battery|gcmdiag|bootid
```

- **自动守护（service.sh）**：包含启动初次修复、轻量监控（30 / 60 / 120 秒，默认 60 秒，守卫豁免列表与 Aurogon 规则）以及默认每 15 分钟一次的完整巡检（可通过 `config/interval` 设为 60–86400 秒）。单个应用的自动修复每次开机最多执行 3 轮，且间隔至少 30 分钟。
- **检测项**：ROM 与地区、MILLET 与游戏白名单状态、Greezer 限制器、Greezer GMS 冻结累计记录、5228–5230 端口 FCM Socket、GcmService / MCS 状态、`mtalk.google.com:5228` 连通性（从 shell uid 测试）、GMS 网络限制（netpolicy），以及各目标应用的 stopped / 自启动 / Doze / 待机分组 / 通知权限 / 后台运行权限状态。
- 若确认设备的 MILLET 列表原本就为空，可创建 `config/allow_empty_millet` 允许模块单独写入 GMS。

## 注意事项

- 若 GMS 一度断连，其重连退避时间可能拉长至 1 小时以上；此时可在 WebUI 点击「网络重连」（开关飞行模式 3 秒）解除退避等待（通话或开启热点时请勿使用）。
- 不同系统版本的 `dumpsys greezer` 输出存在差异，限制器状态可能显示为未提供。
- 对于重要应用，仍建议在 HyperOS 系统设置中将其**省电策略设为「无限制」**。
- 网络层面的阻断（如 DNS 异常、5228–5230 端口被封锁）不在本模块解决范围内。

## 数据位置

设置（守护目标、选项）与状态（历史记录、上次检查结果）保存在模块目录外的 `/data/local/tmp/hyperos_fcm`，更新模块时会自动保留配置，且便于管理器正常覆盖安装。如需重置，删除该目录即可。

从旧版本在 Shizuku-Next 中更新时，若出现 `NOT_A_MODULE` 报错，请先删除旧模块目录后重新安装：`rm -rf /sdcard/Android/data/moe.shizuku.privileged.api/files/adb_modules/hyperos_fcm`。

MIT License.
