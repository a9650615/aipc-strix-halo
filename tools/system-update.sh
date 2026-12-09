#!/bin/bash
# system-update.sh — aipc (bootc / rpm-ostree) 系統更新，穩定優先設計
#
# 子命令：
#   status [--json]                  查目前 deployment 與上次更新結果（唯讀）
#   last [--json]                    只看上次執行結果（唯讀）
#   check [--json]                   更新前預檢，全部唯讀（唯讀）
#   dry-run [--json] [<target>]      預檢 + 列出 apply 會做的事，不改任何東西（唯讀）
#   apply [--json] --yes <target>    預檢 → pin 目前 deployment → rpm-ostree rebase
#                                    （只 stage、絕不自動重開機）
#   health [--json]                  開機後健康檢查（唯讀，失敗只回報不自動回退）
#   rollback-info [--json]           印出手動回退指令（唯讀）
#
# 機器可讀介面（給 aipc dashboard 接）：
#   --json 時 stdout 逐行輸出 JSON：先每步一行 {"event":"step",...}，
#   最後一行 {"event":"summary",...}；人類訊息一律走 stderr。
#   apply / health 會把每步與結果寫進 state file（見下），dashboard 之後
#   可直接呼叫 `status --json` 查詢進度與上次結果，不必解析 log。
#   明確結束碼：0 成功 / 1 一般失敗 / 2 預檢失敗 / 3 apply 失敗 /
#               4 健康檢查失敗 / 5 使用方式或參數錯誤 / 6 已有更新在跑（lock）
#
# 穩定規則（寫死在流程裡，不是選項）：
#   - apply 前自動 pin 目前（booted）deployment，舊版永遠保留可回退
#   - apply 目標必須是 digest 釘版（@sha256:...）；浮動標籤除非顯式
#     --allow-floating，否則拒絕——避免 :stable 這種標籤靜默跳大版本
#   - 永不自動重開機、永不自動 rollback、健康失敗不刪任何東西
#   - 每步可中止：任一步失敗就停，不往下跑；重跑 apply 冪等
#   - apply 需要 root 與 --yes；dry-run / check / health / status 不需要
#
# State file：${AIPC_UPDATE_STATE_DIR:-/var/lib/aipc-system-update}/state.json
# 設計與 dashboard 整合方案見 docs/system-update.md。

set -uo pipefail

STATE_DIR="${AIPC_UPDATE_STATE_DIR:-/var/lib/aipc-system-update}"
STATE_FILE="${STATE_DIR}/state.json"
LOCK_FILE="${STATE_DIR}/.apply.lock"
# 15 GiB（KiB）：新 deployment + 映像層至少要留的空間，可用環境變數調整
MIN_FREE_KB="${AIPC_UPDATE_MIN_FREE_KB:-15728640}"
EXPECTED_TTM_PAGES_LIMIT="20971520"
ADMISSION_URL="${AIPC_UPDATE_ADMISSION_URL:-http://127.0.0.1:8001/}"

JSON_MODE=0
COMMAND_NAME=""
TARGET_REF=""
ALLOW_FLOATING=0
CONFIRM=0
STARTED_AT=""
BEFORE_DIGEST=""
STATUS_JSON_FILE=""
STEPS_FILE=""

cleanup_tmp() {
    [ -n "${STEPS_FILE}" ] && rm -f "${STEPS_FILE}"
    [ -n "${STATUS_JSON_FILE}" ] && rm -f "${STATUS_JSON_FILE}"
    return 0
}
trap cleanup_tmp EXIT

usage() {
    printf '%s\n' "usage: system-update.sh <status|last|check|dry-run|apply|health|rollback-info> [--json] [--yes] [--allow-floating] [target]" >&2
}

# ---------------------------------------------------------------------------
# JSON 輔助（python3 是 aipc 映像與 CI runner 的既有工具，不額外加依賴）
# ---------------------------------------------------------------------------
emit_step_json() {
    python3 - "$COMMAND_NAME" "$1" "$2" "$3" <<'PY'
import json
import sys

print(json.dumps({
    "event": "step",
    "command": sys.argv[1],
    "step": sys.argv[2],
    "status": sys.argv[3],
    "detail": sys.argv[4],
}, ensure_ascii=False))
PY
}

record_step() {
    local step="$1" status="$2" detail="$3"
    local clean_detail
    clean_detail=$(printf '%s' "${detail}" | tr '\t\n\r' '   ')
    printf '%s\t%s\t%s\n' "${step}" "${status}" "${clean_detail}" >> "${STEPS_FILE}"
    if [ "${JSON_MODE}" -eq 1 ]; then
        emit_step_json "${step}" "${status}" "${clean_detail}"
    else
        printf '[step] %s: %s - %s\n' "${step}" "${status}" "${clean_detail}" >&2
    fi
}

emit_summary_json() {
    python3 - "$COMMAND_NAME" "$1" "$2" "$TARGET_REF" "$STARTED_AT" "${STEPS_FILE}" <<'PY'
import json
import sys

steps = []
try:
    with open(sys.argv[6], encoding="utf-8") as fh:
        for line in fh:
            parts = line.rstrip("\n").split("\t")
            if len(parts) == 3:
                steps.append({"step": parts[0], "status": parts[1], "detail": parts[2]})
except OSError:
    pass
print(json.dumps({
    "event": "summary",
    "command": sys.argv[1],
    "result": sys.argv[2],
    "exit_code": int(sys.argv[3]),
    "target": sys.argv[4],
    "started_at": sys.argv[5],
    "finished_at": __import__("datetime").datetime.now(
        __import__("datetime").timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "steps": steps,
}, ensure_ascii=False))
PY
}

finish_with() {
    # $1=result  $2=exit_code  [$3=是否寫 state file]
    local result="$1" code="$2" write_state="${3:-no}"
    if [ "${write_state}" = "yes" ]; then
        write_state_file "${result}" "${code}" || true
    fi
    if [ "${JSON_MODE}" -eq 1 ]; then
        emit_summary_json "${result}" "${code}"
    else
        printf 'RESULT %s (exit %s)\n' "${result}" "${code}"
    fi
    exit "${code}"
}

write_state_file() {
    local result="$1" code="$2"
    [ -d "${STATE_DIR}" ] || return 1
    [ -w "${STATE_DIR}" ] || return 1
    local tmp="${STATE_FILE}.tmp.$$"
    if python3 - "${tmp}" "${COMMAND_NAME}" "${TARGET_REF}" "${result}" "${code}" \
        "${STARTED_AT}" "${BEFORE_DIGEST}" "${STEPS_FILE}" <<'PY'
import json
import sys
from datetime import datetime, timezone

steps = []
try:
    with open(sys.argv[8], encoding="utf-8") as fh:
        for line in fh:
            parts = line.rstrip("\n").split("\t")
            if len(parts) == 3:
                steps.append({"step": parts[0], "status": parts[1], "detail": parts[2]})
except OSError:
    pass
state = {
    "event": "state",
    "command": sys.argv[2],
    "target": sys.argv[3],
    "result": sys.argv[4],
    "exit_code": int(sys.argv[5]),
    "started_at": sys.argv[6],
    "finished_at": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "before_digest": sys.argv[7],
    "steps": steps,
}
with open(sys.argv[1], "w", encoding="utf-8") as fh:
    json.dump(state, fh, ensure_ascii=False, indent=2)
    fh.write("\n")
PY
    then
        mv "${tmp}" "${STATE_FILE}"
        return 0
    fi
    rm -f "${tmp}"
    return 1
}

# ---------------------------------------------------------------------------
# deployment 唯讀解析（rpm-ostree status --json 的 deployments[0] = 目前開機版）
# ---------------------------------------------------------------------------
load_status_json() {
    STATUS_JSON_FILE=$(mktemp)
    if ! command -v rpm-ostree >/dev/null 2>&1; then
        return 1
    fi
    rpm-ostree status --json > "${STATUS_JSON_FILE}" 2>/dev/null
}

deployment_field() {
    python3 - "$1" "${STATUS_JSON_FILE}" <<'PY'
import json
import sys

field = sys.argv[1]
try:
    with open(sys.argv[2], encoding="utf-8") as fh:
        data = json.load(fh)
except (OSError, ValueError):
    print("")
    sys.exit(0)
deps = data.get("deployments") or []
if not deps:
    print("")
    sys.exit(0)
booted = deps[0]
if field == "digest":
    print((booted.get("base-commit-meta") or {}).get("ostree.manifest-digest", ""))
elif field == "version":
    print(booted.get("version", ""))
elif field == "pinned":
    print("true" if booted.get("pinned") else "false")
elif field == "origin":
    print(booted.get("origin", ""))
elif field == "count":
    print(len(deps))
else:
    print("")
PY
}

# ---------------------------------------------------------------------------
# 檢查項：每項 record_step 一次，fail 數由呼叫端統計 steps file
# ---------------------------------------------------------------------------
check_deployment() {
    if ! load_status_json; then
        record_step "deployment" "fail" "rpm-ostree 不可用或不在 ostree 開機系統上"
        return 1
    fi
    BEFORE_DIGEST=$(deployment_field digest)
    local version
    version=$(deployment_field version)
    if [ -z "${BEFORE_DIGEST}" ]; then
        record_step "deployment" "fail" "讀不到目前 deployment digest"
        return 1
    fi
    record_step "deployment" "ok" "booted version=${version} digest=${BEFORE_DIGEST}"
    return 0
}

check_disk_space() {
    local path="/"
    [ -d /sysroot ] && path="/sysroot"
    local avail_kb
    avail_kb=$(df -P -k "${path}" 2>/dev/null | awk 'NR==2 {print $4}')
    case "${avail_kb}" in
        ''|*[!0-9]*)
            record_step "disk_space" "warn" "讀不到 ${path} 可用空間，跳過磁碟檢查"
            return 0
            ;;
    esac
    local avail_gib=$((avail_kb / 1024 / 1024))
    local need_gib=$((MIN_FREE_KB / 1024 / 1024))
    if [ "${avail_kb}" -ge "${MIN_FREE_KB}" ]; then
        record_step "disk_space" "ok" "${path} 可用 ${avail_gib} GiB（需要 >= ${need_gib} GiB）"
    else
        record_step "disk_space" "fail" "${path} 可用僅 ${avail_gib} GiB（需要 >= ${need_gib} GiB）"
        return 1
    fi
    if [ -d /boot ]; then
        local boot_kb
        boot_kb=$(df -P -k /boot 2>/dev/null | awk 'NR==2 {print $4}')
        case "${boot_kb}" in
            ''|*[!0-9]*) : ;;
            *)
                if [ "${boot_kb}" -lt 102400 ]; then
                    record_step "boot_space" "warn" "/boot 可用僅 $((boot_kb / 1024)) MiB（寫入新開機項可能緊張）"
                else
                    record_step "boot_space" "ok" "/boot 可用 $((boot_kb / 1024)) MiB"
                fi
                ;;
        esac
    fi
    return 0
}

check_pin_state() {
    local pinned
    pinned=$(deployment_field pinned)
    if [ "${pinned}" = "true" ]; then
        record_step "pin_state" "ok" "目前 deployment 已 pin"
    else
        record_step "pin_state" "warn" "目前 deployment 未 pin（apply 會先 pin 它）"
    fi
    return 0
}

check_flow_idle() {
    if ! command -v flow >/dev/null 2>&1; then
        record_step "flow_idle" "skip" "找不到 flow CLI，無法確認是否有在跑的單"
        return 0
    fi
    if ! command -v timeout >/dev/null 2>&1; then
        record_step "flow_idle" "warn" "找不到 timeout，無法安全查詢 flow，跳過"
        return 0
    fi
    local out line writing verifying merging
    out=$(timeout 20 flow status 2>/dev/null) || true
    line=$(printf '%s\n' "${out}" | grep '流水線狀態' | head -n 1 || true)
    if [ -z "${line}" ]; then
        record_step "flow_idle" "warn" "flow status 無輸出或逾時，無法確認在跑的單"
        return 0
    fi
    writing=$(printf '%s' "${line}" | sed -n 's/.*撰寫中 \([0-9][0-9]*\).*/\1/p')
    verifying=$(printf '%s' "${line}" | sed -n 's/.*驗收中 \([0-9][0-9]*\).*/\1/p')
    merging=$(printf '%s' "${line}" | sed -n 's/.*合併中 \([0-9][0-9]*\).*/\1/p')
    case "${writing}${verifying}${merging}" in
        ''|*[!0-9]*)
            record_step "flow_idle" "warn" "flow status 格式無法解析，跳過在跑單檢查"
            return 0
            ;;
    esac
    local total=$((writing + verifying + merging))
    if [ "${total}" -gt 0 ]; then
        record_step "flow_idle" "fail" "flow 有在跑的單：撰寫中 ${writing}、驗收中 ${verifying}、合併中 ${merging}"
        return 1
    fi
    record_step "flow_idle" "ok" "flow 無撰寫中／驗收中／合併中單"
    return 0
}

check_admission() {
    if ! command -v curl >/dev/null 2>&1; then
        record_step "admission_8001" "skip" "找不到 curl，跳過 admission 檢查"
        return 0
    fi
    local code
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "${ADMISSION_URL}" 2>/dev/null || true)
    if [ -n "${code}" ] && [ "${code}" != "000" ]; then
        record_step "admission_8001" "ok" "Lemonade admission ${ADMISSION_URL} 回應 HTTP ${code}"
        return 0
    fi
    record_step "admission_8001" "fail" "Lemonade admission ${ADMISSION_URL} 無回應"
    return 1
}

tailscale_state() {
    if ! command -v tailscale >/dev/null 2>&1; then
        printf 'missing'
        return 0
    fi
    tailscale status --json 2>/dev/null | python3 -c '
import json, sys
try:
    print(json.load(sys.stdin).get("BackendState", "unknown"))
except Exception:
    print("unknown")
' 2>/dev/null || printf 'unknown'
}

check_tailscale() {
    local state
    state=$(tailscale_state)
    if [ "${state}" = "Running" ]; then
        record_step "tailscale" "ok" "tailscale BackendState=Running"
    elif [ "${state}" = "missing" ]; then
        record_step "tailscale" "skip" "找不到 tailscale CLI"
    else
        record_step "tailscale" "warn" "tailscale BackendState=${state}（遠端入口可能受影響，請先確認）"
    fi
    return 0
}

run_preflight() {
    check_deployment || true
    check_disk_space || true
    # deployment 載入成功才有得查 pin 狀態
    if [ -n "${STATUS_JSON_FILE}" ] && [ -s "${STATUS_JSON_FILE}" ]; then
        check_pin_state || true
    fi
    check_flow_idle || true
    check_admission || true
    check_tailscale || true
}

count_fail_steps() {
    local n
    n=$(awk -F '\t' '$2 == "fail" {c++} END {print c+0}' "${STEPS_FILE}")
    printf '%s' "${n}"
}

count_warn_steps() {
    local n
    n=$(awk -F '\t' '$2 == "warn" {c++} END {print c+0}' "${STEPS_FILE}")
    printf '%s' "${n}"
}

validate_target() {
    # $1 = target。回傳 0 合法；固定規則：registry/image[:tag][@sha256:64hex]
    local target="$1"
    case "${target}" in
        */*@sha256:*) : ;;
        *@sha256:*)
            record_step "target_pin" "fail" "target 格式錯誤（需含 registry/image 與 @sha256 digest）"
            return 1
            ;;
        *)
            if [ "${ALLOW_FLOATING}" -eq 1 ]; then
                record_step "target_pin" "warn" "target 未釘 digest（--allow-floating 明確放行）：${target}"
                return 0
            fi
            record_step "target_pin" "fail" "target 未釘 digest，拒絕浮動標籤：${target}（釘版請用 @sha256:...，或顯式 --allow-floating）"
            return 1
            ;;
    esac
    local digest_part="${target##*@sha256:}"
    case "${digest_part}" in
        *[!a-f0-9]*|'')
            record_step "target_pin" "fail" "target digest 不是合法 sha256 hex：${target}"
            return 1
            ;;
    esac
    if [ "${#digest_part}" -ne 64 ]; then
        record_step "target_pin" "fail" "target digest 長度不是 64 hex：${target}"
        return 1
    fi
    record_step "target_pin" "ok" "target 已釘 digest：${target}"
    return 0
}

# ---------------------------------------------------------------------------
# 開機後健康檢查（唯讀；失敗只回報，不自動 rollback、不刪東西）
# ---------------------------------------------------------------------------
health_ttm() {
    local file="/sys/module/ttm/parameters/pages_limit"
    if [ ! -r "${file}" ]; then
        record_step "ttm_pages_limit" "skip" "讀不到 ${file}（非本機型或模組未載入）"
        return 0
    fi
    local value
    value=$(cat "${file}" 2>/dev/null || true)
    if [ "${value}" = "${EXPECTED_TTM_PAGES_LIMIT}" ]; then
        record_step "ttm_pages_limit" "ok" "ttm.pages_limit=${value}（80 GiB）"
        return 0
    fi
    record_step "ttm_pages_limit" "fail" "ttm.pages_limit=${value:-空}，預期 ${EXPECTED_TTM_PAGES_LIMIT}（80 GiB）"
    return 1
}

health_gpu() {
    if ! command -v rocm-smi >/dev/null 2>&1; then
        record_step "gpu_rocm" "skip" "找不到 rocm-smi，跳過 GPU 檢查"
        return 0
    fi
    if ! command -v timeout >/dev/null 2>&1; then
        record_step "gpu_rocm" "warn" "找不到 timeout，跳過 GPU 檢查"
        return 0
    fi
    if timeout 15 rocm-smi --showid >/dev/null 2>&1; then
        record_step "gpu_rocm" "ok" "rocm-smi --showid 成功"
        return 0
    fi
    record_step "gpu_rocm" "fail" "rocm-smi --showid 失敗或逾時"
    return 1
}

health_flow() {
    if ! command -v flow >/dev/null 2>&1; then
        record_step "flow_status" "skip" "找不到 flow CLI"
        return 0
    fi
    if ! command -v timeout >/dev/null 2>&1; then
        record_step "flow_status" "warn" "找不到 timeout，跳過 flow 檢查"
        return 0
    fi
    if timeout 20 flow status >/dev/null 2>&1; then
        record_step "flow_status" "ok" "flow status 可用"
        return 0
    fi
    record_step "flow_status" "warn" "flow status 失敗或逾時（服務可能未起，請手動確認）"
    return 0
}

state_before_digest() {
    if [ -r "${STATE_FILE}" ]; then
        python3 - "${STATE_FILE}" <<'PY'
import json
import sys
try:
    with open(sys.argv[1], encoding="utf-8") as fh:
        print(json.load(fh).get("before_digest", ""))
except Exception:
    print("")
PY
    fi
}

run_health() {
    check_deployment || true
    local before current
    before=$(state_before_digest)
    current="${BEFORE_DIGEST}"
    if [ -z "${before}" ]; then
        record_step "deployment_changed" "skip" "無上次 apply 紀錄，無法比對更新前 digest"
    elif [ -n "${current}" ] && [ "${current}" != "${before}" ]; then
        record_step "deployment_changed" "ok" "已開機在新 deployment（digest 與更新前不同）"
    elif [ -n "${current}" ]; then
        record_step "deployment_changed" "warn" "仍開機在更新前 deployment（可能尚未重開機，或 rebase 未套用）"
    fi
    health_ttm || true
    health_gpu || true
    check_admission || true
    health_flow || true
    check_tailscale || true
}

# ---------------------------------------------------------------------------
# status / last / rollback-info（唯讀）
# ---------------------------------------------------------------------------
cmd_status() {
    local code=0
    local result="ok"
    if ! load_status_json; then
        record_step "deployment" "fail" "rpm-ostree 不可用或不在 ostree 開機系統上"
        code=1
        result="error"
    else
        BEFORE_DIGEST=$(deployment_field digest)
        record_step "deployment" "ok" "booted digest=${BEFORE_DIGEST} version=$(deployment_field version) pinned=$(deployment_field pinned) deployments=$(deployment_field count)"
    fi
    if [ "${JSON_MODE}" -eq 1 ]; then
        python3 - "${STATE_FILE}" "${STATUS_JSON_FILE}" "${result}" "${code}" <<'PY'
import json
import sys

def load(path):
    try:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    except Exception:
        return None

state = load(sys.argv[1])
status_data = load(sys.argv[2])
deployment = None
if status_data:
    deps = status_data.get("deployments") or []
    if deps:
        booted = deps[0]
        deployment = {
            "digest": (booted.get("base-commit-meta") or {}).get("ostree.manifest-digest", ""),
            "version": booted.get("version", ""),
            "pinned": bool(booted.get("pinned")),
            "origin": booted.get("origin", ""),
            "deployment_count": len(deps),
        }
print(json.dumps({
    "event": "status",
    "command": "status",
    "result": sys.argv[3],
    "exit_code": int(sys.argv[4]),
    "state": state,
    "deployment": deployment,
}, ensure_ascii=False))
PY
    else
        printf 'state_file: %s\n' "${STATE_FILE}"
        if [ -r "${STATE_FILE}" ]; then
            cat "${STATE_FILE}"
        else
            printf '%s\n' "(尚無 apply 紀錄)"
        fi
    fi
    exit "${code}"
}

cmd_last() {
    if [ -r "${STATE_FILE}" ]; then
        record_step "state_file" "ok" "讀到 ${STATE_FILE}"
        if [ "${JSON_MODE}" -eq 1 ]; then
            python3 - "${STATE_FILE}" <<'PY'
import json
import sys
with open(sys.argv[1], encoding="utf-8") as fh:
    state = json.load(fh)
print(json.dumps({"event": "last", "command": "last", "result": "ok", "exit_code": 0, "state": state}, ensure_ascii=False))
PY
        else
            cat "${STATE_FILE}"
        fi
        # --json 時 last 與 status 一樣只回單一物件（dashboard 直接取用）；
        # 人類模式才走 finish_with 的 RESULT 行
        if [ "${JSON_MODE}" -eq 1 ]; then
            exit 0
        fi
        finish_with "ok" 0 "no"
    fi
    record_step "state_file" "info" "尚無更新紀錄（${STATE_FILE} 不存在）"
    if [ "${JSON_MODE}" -eq 1 ]; then
        python3 -c '
import json
print(json.dumps({"event": "last", "command": "last", "result": "none", "exit_code": 0, "state": None}, ensure_ascii=False))
'
    else
        printf '%s\n' "尚無更新紀錄。"
    fi
    if [ "${JSON_MODE}" -eq 1 ]; then
        exit 0
    fi
    finish_with "none" 0 "no"
}

cmd_rollback_info() {
    if load_status_json; then
        BEFORE_DIGEST=$(deployment_field digest)
        record_step "deployment" "ok" "booted digest=${BEFORE_DIGEST} version=$(deployment_field version) pinned=$(deployment_field pinned) deployments=$(deployment_field count)"
    else
        record_step "deployment" "warn" "讀不到 deployment（以下仍印出一般回退指令）"
    fi
    record_step "rollback_after_boot" "info" "已重開機且健康檢查失敗才做：sudo rpm-ostree rollback（標記上一版），再由人決定何時重開機"
    record_step "rollback_before_boot" "info" "尚未重開機（只是 staged）：先 ostree admin status 確認 pending 編號，再 sudo ostree admin undeploy <編號> 移除 staged 新版"
    record_step "rollback_keep" "info" "回退不刪任何 deployment；pin 住的版本請勿手動 undeploy"
    if [ "${JSON_MODE}" -eq 1 ]; then
        finish_with "ok" 0 "no"
    fi
    printf '%s\n' "回退指令（不會自動執行）：" \
        "  已開機後：sudo rpm-ostree rollback，再由人決定重開機" \
        "  未重開機：ostree admin status 確認 pending 編號後 sudo ostree admin undeploy <編號>"
    finish_with "ok" 0 "no"
}

# ---------------------------------------------------------------------------
# apply：預檢 → pin booted → rebase（只 stage，絕不重開機）
# ---------------------------------------------------------------------------
cmd_apply() {
    if [ -z "${TARGET_REF}" ]; then
        record_step "target" "fail" "apply 需要 target（IMAGE@sha256:...）"
        finish_with "usage-error" 5 "no"
    fi
    if [ "${CONFIRM}" -ne 1 ]; then
        record_step "confirm" "fail" "apply 需要顯式 --yes（這支腳本不會自己猜）"
        finish_with "usage-error" 5 "no"
    fi
    if [ "${EUID}" -ne 0 ]; then
        record_step "root" "fail" "apply 需要 root（rpm-ostree rebase / ostree admin pin）"
        finish_with "usage-error" 5 "no"
    fi
    validate_target "${TARGET_REF}" || finish_with "usage-error" 5 "no"

    mkdir -p "${STATE_DIR}"
    exec 9>"${LOCK_FILE}"
    if ! flock -n 9; then
        record_step "lock" "fail" "已有更新在執行（lock: ${LOCK_FILE}），拒絕並行 apply"
        finish_with "already-running" 6 "no"
    fi
    record_step "lock" "ok" "取得 apply lock"

    run_preflight
    if [ "$(count_fail_steps)" -gt 0 ]; then
        record_step "preflight" "fail" "預檢未通過（fail 數見上），未做任何變更"
        finish_with "preflight-failed" 2 "yes"
    fi
    record_step "preflight" "ok" "預檢通過（warn 數：$(count_warn_steps)）"

    if ! command -v ostree >/dev/null 2>&1; then
        record_step "pin_booted" "fail" "找不到 ostree，無法 pin 目前 deployment"
        finish_with "apply-failed" 3 "yes"
    fi
    if ostree admin pin booted >/dev/null 2>&1; then
        record_step "pin_booted" "ok" "已 pin 目前 deployment（ostree admin pin booted）"
    else
        record_step "pin_booted" "fail" "ostree admin pin booted 失敗，停止 apply"
        finish_with "apply-failed" 3 "yes"
    fi

    if rpm-ostree rebase "${TARGET_REF}" >/dev/null 2>&1; then
        record_step "rebase" "ok" "已 stage 新 deployment（尚未開機）：${TARGET_REF}"
    else
        record_step "rebase" "fail" "rpm-ostree rebase 失敗；舊 deployment 已 pin，未開機切換，請看 rpm-ostree rebase 原始輸出再重試"
        finish_with "apply-failed" 3 "yes"
    fi

    record_step "next" "info" "下一步由人決定：何時重開機；開機後執行 system-update.sh health --json 驗證，失敗看 rollback-info"
    finish_with "staged" 0 "yes"
}

cmd_dry_run() {
    if [ -n "${TARGET_REF}" ]; then
        validate_target "${TARGET_REF}" || finish_with "usage-error" 5 "no"
    else
        record_step "target" "info" "未指定 target；dry-run 只示範流程，真 apply 必須給 IMAGE@sha256:..."
    fi
    run_preflight
    record_step "plan_pin" "info" "apply 會執行：ostree admin pin booted"
    if [ -n "${TARGET_REF}" ]; then
        record_step "plan_rebase" "info" "apply 會執行：rpm-ostree rebase ${TARGET_REF}（只 stage，不重開機）"
    else
        record_step "plan_rebase" "info" "apply 會執行：rpm-ostree rebase <IMAGE@sha256:...>（只 stage，不重開機）"
    fi
    record_step "plan_reboot" "skip" "不會重開機（Boss 決定），不會寫 state file，不會 pin/rebase"
    if [ "$(count_fail_steps)" -gt 0 ]; then
        finish_with "preflight-failed" 2 "no"
    fi
    finish_with "dry-run-ok" 0 "no"
}

cmd_check() {
    run_preflight
    if [ "$(count_fail_steps)" -gt 0 ]; then
        finish_with "preflight-failed" 2 "no"
    fi
    finish_with "ok" 0 "no"
}

cmd_health() {
    # health 結果寫入 state（只在 state dir 可寫時；唯讀機器上自動跳過）
    local write_state="no"
    [ -d "${STATE_DIR}" ] && [ -w "${STATE_DIR}" ] && write_state="yes"
    run_health
    if [ "$(count_fail_steps)" -gt 0 ]; then
        record_step "health" "fail" "健康檢查有 fail 項；不自動 rollback，請執行 rollback-info 看回退指令"
        finish_with "health-failed" 4 "${write_state}"
    fi
    record_step "health" "ok" "健康檢查通過（warn 數：$(count_warn_steps)）"
    finish_with "ok" 0 "${write_state}"
}

# ---------------------------------------------------------------------------
# 主程式
# ---------------------------------------------------------------------------
main() {
    STARTED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)

    # 先掃 --json，讓 usage error 也能用 JSON 回（dashboard 好接）
    local arg
    for arg in "$@"; do
        [ "${arg}" = "--json" ] && JSON_MODE=1
    done

    STEPS_FILE=$(mktemp)

    if [ "${JSON_MODE}" -eq 1 ] && ! command -v python3 >/dev/null 2>&1; then
        printf '%s\n' '{"event":"error","command":"","result":"error","exit_code":1,"detail":"--json 需要 python3，但找不到"}' >&2
        exit 1
    fi

    if [ "$#" -lt 1 ]; then
        usage
        exit 5
    fi
    COMMAND_NAME="$1"
    shift

    while [ "$#" -gt 0 ]; do
        case "$1" in
            --json) JSON_MODE=1 ;;
            --yes) CONFIRM=1 ;;
            --allow-floating) ALLOW_FLOATING=1 ;;
            --target)
                shift
                [ "$#" -ge 1 ] || { usage; exit 5; }
                TARGET_REF="$1"
                ;;
            -*)
                record_step "args" "fail" "未知選項：$1"
                finish_with "usage-error" 5 "no"
                ;;
            *)
                if [ -z "${TARGET_REF}" ]; then
                    TARGET_REF="$1"
                else
                    record_step "args" "fail" "多餘的 positional 引數：$1"
                    finish_with "usage-error" 5 "no"
                fi
                ;;
        esac
        shift
    done

    case "${COMMAND_NAME}" in
        status) cmd_status ;;
        last) cmd_last ;;
        check) cmd_check ;;
        dry-run) cmd_dry_run ;;
        apply) cmd_apply ;;
        health) cmd_health ;;
        rollback-info) cmd_rollback_info ;;
        *)
            record_step "command" "fail" "未知子命令：${COMMAND_NAME}"
            usage
            finish_with "usage-error" 5 "no"
            ;;
    esac
}

main "$@"


