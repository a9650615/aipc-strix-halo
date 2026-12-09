# 系統映像更新：CI 根因、base 釘版與更新流程

結論先行：CI 連續失敗的根因是 Containerfile 在 buildah（容器建置）內用
`rpm-ostree install`，而 rpm-ostree 只能在 ostree 開機的宿主上跑；上游
`bazzite-dx:stable` 從 2026-11-03 起跳到 F45 後這條路必死。修法是建置期
改用 `dnf5 install`（上游 Universal Blue 範本的現行寫法）、把 base 釘回
aipc 目前在跑的 F44 digest、並讓 PR 建置只能推 `ci-*` 測試標籤。系統更新
本身由 `tools/system-update.sh` 腳本化：預檢 → pin 舊 deployment →
`rpm-ostree rebase` 只 stage、不自動重開機；開機後健康檢查失敗只回報
回退指令，不自動 rollback。

## 根因（附來源）

- 失敗訊息：`error: This system was not booted via libostree`，出在
  workflow 的「Build image」步驟（buildah 執行 Containerfile 的
  `RUN rpm-ostree install -y ...`）。2026-11-02 的排程建置成功、
  2026-11-09 起連續失敗，與上游時間線吻合：Bazzite 首個 F45 stable
  是 2026-11-03 的 `45.20261103`，浮動的 `:stable` 自此不再是 F44。
- 正確寫法：Fedora bootc 的設計是「映像模式下用 dnf5 在容器建置期裝
  套件、rpm-ostree 在開機後的宿主上做 layered install／升級」。
  Universal Blue 官方範本 `ublue-os/image-template` 的
  `build_files/build.sh` 現行寫法就是 `dnf5 install -y <pkgs>`，
  Bazzite 本體映像也是在建置腳本裡用 dnf5 裝套件。
- 因此本 repo 的修正範圍是所有「建置期」安裝點，不動「開機後宿主」
  的 `rpm-ostree install`（那仍是正確工具）：
  `render_bootc.py` 的聚合安裝列、`modules/dev-ai-warp/post-install.sh`、
  `modules/ai-rocm/post-install.sh`（目前停用，日後啟用不能再踩同一雷）。

## base 釘版

`tools/aipc_lib/cli.py` 的 `_DEFAULT_BASE` 已由浮動的
`ghcr.io/ublue-os/bazzite-dx:stable` 改為釘 digest：

```
ghcr.io/ublue-os/bazzite-dx:44.20261026@sha256:8b017f598e5da6c87d7d7ac0a9fc8a2354c924b5f734125d59c4fd09c0a4f593
```

digest 來源（兩路互證）：

1. 唯讀查 aipc 現行 deployment：`rpm-ostree status --json` 的
   `base-commit-meta.ostree.manifest-digest` 註解欄位
   `org.opencontainers.image.base.digest` =
   `sha256:8b017f59...c4f593`，`base.name` =
   `ghcr.io/ublue-os/bazzite-dx:stable`，映像版本 `44.20261026`。
2. `skopeo inspect docker://ghcr.io/ublue-os/bazzite-dx:44.20261026`
   的 Digest 與 version label（`44.20261026`）與上完全相同。

保留 `:44.20261026` 標籤只是給人看版本；buildah 實際以 digest 為準，
`:stable` 再怎麼跳版都不會影響建置基底，直到有人刻意改這一行。

## 日後升 F45 的明確步驟（不在修 CI 這輪做）

1. 唯讀確認目標版本：`skopeo inspect docker://ghcr.io/ublue-os/bazzite-dx:<45.x.y>`，
   記下 Digest 與 version label，確認是 F45（label 以 `45.` 開頭）。
2. 只改 `cli.py` 的 `_DEFAULT_BASE` digest（tag 同步改新版號），開一支
   升版分支 PR，不要直接改浮動 `:stable` 再「順便升」。
3. 在該 PR 分支等 CI 建置綠燈，映像只會推到 `ci-pr-<號>` 測試標籤；
   檢查建置 log 裡套件解析全部成功（F45 的套件庫與 F44 不同），並以
   `skopeo inspect` 確認測試映像的 base digest 是新釘的那顆。
4. 另外驗 Python 3.15 相容（宿主服務與 venv）後才合併；合併後 main
   建置才會推 `rolling`＋日期標籤。
5. 在 aipc 上先 `system-update.sh dry-run --json <新映像@digest>` 預檢，
   再 `sudo system-update.sh apply --yes <新映像@digest>`（先 pin 舊版），
   重開機時機由 Boss 決定；開機後 `system-update.sh health --json`，
   失敗依 `rollback-info` 手動 `rpm-ostree rollback`。
6. 穩定一週後再刪中間 deployment；pin 住的回退版不要先刪。

## CI 標籤安全

`build-image.yml` 的標籤邏輯改為：只有 main 的 push／排程／手動建置
能推 live 標籤（`rolling`、日期、可選 `stable`）；pull_request 建置一律
只推 `ci-pr-<PR號>`，在 feature 分支手動 dispatch 只推
`ci-test-<分支slug>-<日期>`。這樣未合併的分支永遠蓋不掉 aipc 正在開機
的那顆映像標籤。Fork PR 的 token 是唯讀的，login／push 步驟已用 `if`
跳過（建置本身仍會跑）。

## 更新流程（腳本化，穩定優先）

```
CI 建出釘 digest 的新映像
  → check / dry-run（唯讀預檢：deployment 可讀、/sysroot（不是根目錄，
    根目錄在 ostree 上是 composefs 顯示 0 可用）磁碟空間、/boot 空間、
    目前 deployment pin 狀態、flow 無在跑的單、admission 8001 有回應、
    tailscale 狀態）
  → apply（需要 root + --yes + digest 釘版 target）：
      flock 防並行 → 預檢 → ostree admin pin booted（舊版留死）
      → rpm-ostree rebase <target>（只 stage，絕不重開機）
      → state.json 寫入 staged 與每步結果
  → （人決定）重開機
  → health（唯讀：已切到新 deployment、ttm.pages_limit=20971520、
    rocm-smi、admission 8001、flow status、tailscale）
      失敗 → 只標記 health-failed 並印 rollback-info，不做任何刪除或切換
  → 回退（人手動）：已開機後 sudo rpm-ostree rollback；
    未重開機先 ostree admin status 看 pending 編號再 undeploy
```

每步可中止、重跑冪等：pin 與 rebase 重複執行結果相同；預檢失敗時
apply 尚未做任何變更就停。

## 腳本介面（`tools/system-update.sh`）

本機路徑（repo 內）：`tools/system-update.sh`。它隨映像出貨到
`/usr/lib/aipc/tools/system-update.sh`（`render_bootc.py` 的
`COPY tools/ /usr/lib/aipc/tools/`），部署新映像後主機上直接可用；
在此之前可在 repo checkout 裡以唯讀子命令先驗（下述 status/check/
dry-run/health 都不需要 root、不寫任何東西）。

| 子命令 | 作用 | 會改系統嗎 |
|---|---|---|
| `status [--json]` | 目前 deployment 摘要 + 上次 state | 否 |
| `last [--json]` | 只看上次執行結果（無紀錄回 `result: none`） | 否 |
| `check [--json]` | 更新前預檢（同 apply 的預檢段） | 否 |
| `dry-run [--json] [target]` | 預檢 + 列出 apply 會做的步驟 | 否 |
| `apply [--json] --yes <target>` | pin booted → rebase（只 stage） | 是（不重開機） |
| `health [--json]` | 開機後健康檢查；可寫時更新 state | 否（檢查本身） |
| `rollback-info [--json]` | 印出回退指令 | 否 |

`--json` 模式：stdout 逐行 JSON，人類訊息走 stderr。每步一行
`{"event":"step","command":...,"step":...,"status":"ok|warn|fail|skip|info","detail":...}`，
最後一行 summary：`{"event":"summary","command":...,"result":...,"exit_code":N,"target":...,"started_at":...,"finished_at":...,"steps":[...]}`；
`status`／`last` 則直接輸出單一物件（含 `state` 與 `deployment`）。
結束碼固定：`0` 成功／`1` 一般失敗／`2` 預檢失敗／`3` apply 失敗／
`4` 健康檢查失敗／`5` 使用方式或參數錯誤／`6` 已有更新在跑。
State file 在 `/var/lib/aipc-system-update/state.json`（可用
`AIPC_UPDATE_STATE_DIR` 覆寫，測試用），apply 與 health 會以
「寫 tmp 再 rename」原子更新，dashboard 隨時可唯讀查詢。
Target 規則：必須是 `IMAGE@sha256:<64 hex>` 釘版；浮動標籤除非顯式
`--allow-floating`，apply/check 會以結束碼 5 拒絕。可調整的環境變數：
`AIPC_UPDATE_MIN_FREE_KB`（預設 15 GiB）、`AIPC_UPDATE_ADMISSION_URL`。

## 接進 aipc dashboard 的整合方案（邊界外，另開單）

現況（唯讀查證）：aipc dashboard 的後端在 `aipc_server` repo
（`src/aipc_server/api.py` 的固定路由 dispatcher，走 unix socket 的
`/api/v1` JSON API；job 型動作已有 `jobs.py` + services 動作的模式），
前端在該 repo 的 `web/`（Astro 靜態站）。本輪依邊界規定不改
`aipc_server`，整合時要改的是：

1. 後端（`api.py` 新增、`system.py` 或新模組）：`GET /api/v1/system-update/status`
   透傳 `system-update.sh status --json`（唯讀，可短快取）；`POST /api/v1/system-update/apply`
   比照既有 service action 走 job 派發＋mutation 權限檢查，body 只收
   已釘 digest 的 target 與 `--yes` 語意，執行完用 `last --json` 收結果；
   `POST /api/v1/system-update/health` 觸發唯讀健康檢查。前端永遠不直呼
   腳本、不直連 8001 或 shell。
2. 前端（`web/` 新增一頁或卡片）：顯示 `status` 的 deployment/digest、
   上次結果與每步狀態（JSON 的 `steps[]`）、dry-run 結果；apply 按鈕需
   二次確認且只接受 digest 釘版 target，畫面上明示「不會自動重開機」。
3. 部署前提：主機上要有腳本本體（新映像部署後在
   `/usr/lib/aipc/tools/system-update.sh`）；在此之前 dashboard 呼叫會
   得到 `rpm-ostree` 或腳本不存在的明確錯誤 JSON，不會靜默假裝成功。

## 已知風險與邊界

- dnf5 在建置期不處理 kernel 套件的安裝／切換（Fedora 的已知例外）；
  本 repo 目前沒有任何模組在建置期裝 kernel，升 F45 前若新增此需求
  需另尋出路（例如 akmods 類比作法），不要用 rpm-ostree 硬裝。
- 「flow 無在跑單」是以 `flow status` 人類輸出的關鍵行計數判斷；
  無法解析時降級為 warn 而非假裝通過，正式更新前仍建議人眼看一次
  `flow status`。
- admission 健康檢查只驗 HTTP 有回應（服務存活），不等於推論真的
  可用；開機後仍建議實際打一次模型請求。
- 健康失敗不自動 rollback 是刻意設計：自動切版可能在人不在場時造成
  預期外重啟循環，代價是需要人看 `health-failed` 與 `rollback-info`。
- 來源：Universal Blue image-template
  `build_files/build.sh`（dnf5 寫法）、Fedora「DNF and bootc in image
  mode」變更說明（dnf5 用於容器建置、rpm-ostree 留給開機後宿主）、
  RHEL image mode 文件（`dnf clean all` 與 `/var` 清理慣例）、
  本機 `rpm-ostree status --json` 與 `skopeo inspect` 實測。
