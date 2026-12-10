#!/usr/bin/env bash
# ~/.claude/statusline-command.sh
#
# 設計約束：呼叫端每次畫面刷新都重新啟動本腳本，並會強殺仍在執行的前一次。
# 而 MSYS2 建立子行程的方式是「先 CreateProcess(SUSPENDED) 再喚醒」，
# 父行程若被殺在這個視窗內，子行程就永遠停在 suspended 且無人能喚醒（實測每次強殺約 4% 機率）。
# 因此本腳本的兩個目標是：
#   1. 絕大多數呼叫走完全不建立任何子行程的快取路徑 —— 此路徑被殺也不可能殘留。
#   2. 需要重算時盡快結束，讓下一次刷新到達前就跑完，根本不會被殺。
# 註：曾實測「bash exec node，全部工作交給單一 Node 行程」的寫法，
#     它把唯一的 spawn 視窗集中在啟動後 150~400ms，正好落在呼叫端的取消時點，
#     同樣條件下強殺 50 次殘留 46 個（92%），遠差於此版，故不採用。

CACHE_TTL=3
# git diff 掃全庫在大型 monorepo 要近 1 秒，是冷路徑最大的成本；
# 增刪行數本來就是慢變量，獨立用較長 TTL 快取，讓冷路徑短到能在下一次刷新抵達前結束
GIT_DIFF_TTL=30
CLEANUP_INTERVAL=600
CLEANUP_MIN_AGE=30   # 秒；只清超過這個年齡的，避免殺到剛 fork、尚未 ResumeThread 的合法子行程
# 本腳本每一個 fork 出去的子行程（powershell.exe/node.exe/git.exe）都在命令列帶上這個
# 字串——它只用來限縮清理範圍、宣告歸屬，不是碰撞免疫（任何行程都能在命令列帶任意文字，
# 這點已被實測驗證過），真正的安全性來自下面「年齡 + 單執行緒 + Suspended」那組判斷。
# 用同一個字串取代各自為政的命名，是因為這支腳本每次重構都會換一批 sed/git 子命令/JSON
# 欄位名，讓清理器的識別條件耦合實作細節，重構一次就會靜默漏掉一種殭屍型態（已實測發現
# 4 代不同型態的歷史殭屍）；統一成一個跟實作無關的常數，新增子行程型態只需要把
# executable 名稱加進下面的白名單，不必再開一輪審查。換值需視為長期協定，遷移期間要
# 同時辨識舊值並做一次性清除，否則就是在製造下一代清理器認不得的殭屍。
CHILD_SENTINEL='claude-statusline-child-v1'
CLEANUP_FILE_MAX_AGE_DAYS=30  # per-session 快取/狀態檔的實際有效期只有秒級，此為單純的無界成長防呆

# --- 週期性自清除殘留殭屍與過期 per-session 檔案（非阻塞，絕大多數呼叫零額外成本）---
# 被強殺卡在 suspended 的 MSYS2 fork child 從未完成向 msys 行程表註冊，bash 自己的
# ps/kill 完全看不到它們（只存在於 Win32 層級），純 bash 無法偵測，只能偶爾背景丟一次
# PowerShell 去查、用跟人工驗證過同一組安全條件比對後清除。用時間戳記檔案節流，只有
# 超過 CLEANUP_INTERVAL 才會觸發，其餘呼叫只多一次檔案讀取比較。背景呼叫不等待其結果：
# 清理本身要 fork 出 powershell.exe，這一步跟本腳本其他子行程一樣仍走 MSYS2 的
# CreateProcess(SUSPENDED) 路徑，被下一次刷新連坐強殺時一樣可能留下 suspended
# powershell.exe（並非「原生行程就不會殘留」），所以掃描條件同時比對這個型態，
# 靠 CHILD_SENTINEL 認出來，讓這個機制對自己造成的殘留也能收斂，而不僅是清別人的。
# 同一次呼叫順手清掉超過 CLEANUP_FILE_MAX_AGE_DAYS 的 per-session 快取/狀態檔——
# 這些檔案只覆寫從不刪除，會隨 session 數無界累積；搭這班便車是零額外 fork 的做法。
# claude_* 這個 glob 同時會吃到自己這個節流用的 marker 檔，必須明確排除，
# 否則哪天門檻調緊，marker 被自己清掉會讓節流失效、變成每次呼叫都 fork 一次。
_cleanup_marker="${TMPDIR:-/tmp}/claude_sl_cleanup_marker"
_last_cleanup=0
[ -r "$_cleanup_marker" ] && IFS= read -r _last_cleanup < "$_cleanup_marker" 2>/dev/null
[[ $_last_cleanup =~ ^[0-9]+$ ]] && _last_cleanup=$((10#$_last_cleanup)) 2>/dev/null || _last_cleanup=0
if (( EPOCHSECONDS - _last_cleanup >= CLEANUP_INTERVAL )) \
    && printf '%s\n' "$EPOCHSECONDS" > "$_cleanup_marker" 2>/dev/null; then
    # marker 寫入失敗（例如 TMPDIR 不可寫）就不啟動 PowerShell：否則 _last_cleanup 永遠停在
    # 0，會變成每次呼叫都多 fork 一次，違背「絕大多數呼叫零額外成本」的設計目標。
    powershell.exe -NoProfile -WindowStyle Hidden -Command "
        \$cutoff = (Get-Date).AddSeconds(-${CLEANUP_MIN_AGE})
        Get-CimInstance Win32_Process | Where-Object {
            \$_.ProcessId -ne \$PID -and \$_.CreationDate -lt \$cutoff -and (
                (\$_.Name -eq 'bash.exe' -and \$_.CommandLine -like '*statusline-command*') -or
                (\$_.Name -in @('powershell.exe','node.exe','git.exe') -and \$_.CommandLine -like '*${CHILD_SENTINEL}*')
            )
        } | ForEach-Object {
            # PID 可能在「用舊 CIM 快照認出殭屍」到「這裡重新查」之間被回收給別的行程，
            # 所以年齡與執行緒條件都要對這裡實際查到的物件重驗一次，並直接砍這個已驗證過的
            # 物件（-InputObject），不要再用 PID 二次查找，縮小 TOCTOU 窗口。
            \$p = Get-Process -Id \$_.ProcessId -ErrorAction SilentlyContinue
            if (\$p -and \$p.StartTime -lt \$cutoff -and \$p.Threads.Count -eq 1 -and \$p.Threads[0].ThreadState -eq 'Wait' -and \$p.Threads[0].WaitReason -eq 'Suspended') {
                Stop-Process -InputObject \$p -Force -ErrorAction SilentlyContinue
            }
        }
        \$fileCutoff = (Get-Date).AddDays(-${CLEANUP_FILE_MAX_AGE_DAYS})
        Get-ChildItem -LiteralPath \$env:TEMP -File -Filter 'claude_*' -ErrorAction SilentlyContinue | Where-Object {
            \$_.Name -ne 'claude_sl_cleanup_marker' -and \$_.LastWriteTime -lt \$fileCutoff
        } | Remove-Item -Force -ErrorAction SilentlyContinue
    " >/dev/null 2>&1 &
    disown
fi

# 讀 stdin：EOF 立即返回；呼叫端未關閉寫入端時最多等 5 秒（純 builtin，零 fork）
input=''
[ -t 0 ] || IFS= read -r -d '' -t 5 input

# --- 快取快路徑（零 fork，唯一能保證「被殺也不殘留」的路徑）-----------------
sid=''
[[ $input =~ \"session_id\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9._-]+)\" ]] && sid="${BASH_REMATCH[1]}"
cache="${TMPDIR:-/tmp}/claude_sl_${sid:-default}"

_cached=()
[ -n "$sid" ] && [ -r "$cache" ] && mapfile -t _cached < "$cache"

# 尾端哨符：寫入非原子，讀到被截斷的半份內容時視同未命中而不是拿去顯示
_n=${#_cached[@]}
_valid=0
(( _n >= 4 )) && [ "${_cached[_n-1]}" = "END" ] && _valid=1

emit_cached() {
    local out='' i
    # 以索引判斷分隔位置，不能用「out 是否為空」—— 第一行本身可能就是空字串
    for ((i = 1; i < _n - 1; i++)); do
        (( i > 1 )) && out+=$'\n'
        out+="${_cached[i]}"
    done
    printf '%s' "$out"
}

if (( _valid )) && (( EPOCHSECONDS - ${_cached[0]:-0} < CACHE_TTL )); then
    emit_cached
    exit 0
fi

# 先把時間戳推進再開始重算：同時湧入的其他刷新會改走快路徑，避免併發重算的 fork 風暴。
# 這裡刻意不用 noclobber 之類的真鎖 —— 持鎖者隨時可能被強殺，
# 留下的孤兒鎖會讓畫面凍結到鎖過期為止，比偶爾多算一次更糟。
if (( _valid )); then
    { printf '%s\n' "$EPOCHSECONDS"
      for ((i = 1; i < _n; i++)); do printf '%s\n' "${_cached[i]}"; done
    } > "$cache"
fi

# --- 單次 node 呼叫：JSON 解析 -----------------
_raw=$(node -e '
const fs = require("fs");
const out = [];
const push = v => out.push(v == null ? "" : String(v).replace(/[\r\n]/g, " "));
let j = {};
try { j = JSON.parse(fs.readFileSync(0, "utf8")) || {}; } catch (e) {}
const cw = j.context_window || {}, u = cw.current_usage || {}, rl = j.rate_limits || {};
push(cw.used_percentage);
// used_percentage 的分母是 auto-compact 視窗（v2.1.336 起），不是 context_window_size，
// 不能用兩者相乘反推 token 數（1M 模型會被放大 2.5 倍）；token 數取三個輸入欄位之和
const inTok = [u.input_tokens, u.cache_creation_input_tokens, u.cache_read_input_tokens];
push(rl.five_hour?.used_percentage);
push(rl.five_hour?.resets_at);
push(rl.seven_day?.used_percentage);
push(rl.seven_day?.resets_at);
push(j.model?.display_name);
push(j.model?.id);
push(j.effort?.level);
push(j.workspace?.current_dir);
push(j.turn_count);
push(j.session_state);
push(j.session_id);
push(u.cache_read_input_tokens);
push(u.cache_creation_input_tokens);
push(u.input_tokens);

push(cw.context_window_size);
// 壓縮視窗沒有直接欄位，只能由 token 數 ÷ 百分比反推；百分比低時誤差大，
// 所以 20% 以下不反推，並收斂到 50k 的倍數（預設 400k、1M 與常見的自訂值 600k 都是；
// 自訂成非 50k 倍數的視窗會顯示成最近的 50k 倍數）。
// 反推值超過模型上限或低於文件規定的視窗下限 100000，代表輸入彼此不一致，此時不顯示。
const _used = Number(inTok.some(v => v != null) ? inTok.reduce((a, v) => a + (Number(v) || 0), 0) : cw.total_input_tokens);
const _pct = Number(cw.used_percentage);
const _size = Number(cw.context_window_size);
let _win = _pct >= 20 && _used > 0 ? Math.round(_used * 100 / _pct / 50000) * 50000 : 0;
if (_size > 0 && _win > _size) _win = _size;   // 取整誤差造成的超出，視同等於模型上限（顯示時為 @~）
push(_win >= 100000 ? _win : "");
out.push("END");
process.stdout.write(out.join("\n"));
' "$CHILD_SENTINEL" <<< "$input")
_node_rc=$?

mapfile -t F <<< "$_raw"

# node 若啟動失敗、中途例外或輸出被截斷，欄位會錯位；此時一律退回安全的預設畫面，
# 且絕不把損壞結果寫進快取
_ok=0
[ "$_node_rc" -eq 0 ] && [ "${#F[@]}" -eq 18 ] && [ "${F[17]}" = "END" ] && _ok=1
if (( ! _ok )); then
    F=()
    for ((i = 0; i < 18; i++)); do F[i]=''; done
fi

used_pct="${F[0]}"
five_pct="${F[1]}"
five_resets="${F[2]}"
week_pct="${F[3]}"
week_resets="${F[4]}"
model_name="${F[5]}"
model_id="${F[6]}"
effort_level="${F[7]}"
cwd_path="${F[8]}"
turn_count="${F[9]}"
session_state="${F[10]}"
session_id="${F[11]}"
cache_read_tokens="${F[12]}"
cache_creation_tokens="${F[13]}"
input_tokens="${F[14]}"
ctx_total="${F[15]}"
ctx_window="${F[16]}"

# 進入 $(( )) 前一律確認是純數字，避免任何非預期字串被當成算式求值
isnum() { [[ $1 =~ ^-?[0-9]+$ ]]; }
# 取數值但絕不使用 $( )：command substitution 會 fork，正是本腳本要避免的
num() { isnum "$1" && REPLY="$1" || REPLY=0; }

ESC=$'\033'
DIM="${ESC}[37m"
RESET="${ESC}[0m"

# 以下輔助函式一律以 REPLY 回傳，避免 $( ) 產生 subshell fork
format_k() {
    local n="$1"
    REPLY=''
    [ -z "$n" ] && return
    if isnum "$n" && [ "$n" -ge 1000 ]; then
        local k=$(( n / 1000 ))
        local r=$(( (n % 1000 + 50) / 100 ))
        [ "$r" -ge 10 ] && k=$(( k + 1 )) && r=0
        if [ "$r" -eq 0 ]; then REPLY="${k}k"; else REPLY="${k}.${r}k"; fi
    else
        REPLY="${n}"
    fi
}

BAR_W=6   # 進度條寬度（欄）；render_seg 也用它算區段的顯示寬度

make_bar() {
    local pct="$1" width=$BAR_W i
    local filled=$(( (pct * width * 10 / 100 + 5) / 10 ))
    REPLY=''
    for ((i = 0; i < width; i++)); do
        if [ "$i" -lt "$filled" ]; then REPLY+="█"; else REPLY+="░"; fi
    done
}

color_for_pct() {
    if   [ "$1" -lt 50 ]; then REPLY="${ESC}[38;5;114m"
    elif [ "$1" -lt 80 ]; then REPLY="${ESC}[38;5;226m"
    else                       REPLY="${ESC}[38;5;203m"
    fi
}

color_for_ctx_pct() {
    if   [ "$1" -lt 40 ]; then REPLY="${ESC}[38;5;114m"
    elif [ "$1" -lt 60 ]; then REPLY="${ESC}[38;5;226m"
    else                       REPLY="${ESC}[38;5;203m"
    fi
}

color_for_cache_pct() {
    if   [ "$1" -ge 60 ]; then REPLY="${ESC}[38;5;114m"
    elif [ "$1" -ge 30 ]; then REPLY="${ESC}[38;5;226m"
    else                       REPLY="${ESC}[38;5;203m"
    fi
}

model_label=''
if [ -n "$model_name" ]; then
    short="${model_name/Claude /}"
    short="${short/ Sonnet/S}"
    short="${short/ Haiku/H}"
    short="${short/ Opus/O}"
    short="${short/ (Extended Thinking)/}"
    [[ ${model_id,,} == *thinking* ]] && short="${short/ 🧠/}"
    [ -n "$effort_level" ] && short="${short} (${effort_level})"
    model_label="$short"
fi

normalize_path() {
    local p="${1//\\//}"
    if [[ "$p" =~ ^([A-Za-z]):(/.*)$ ]]; then
        p="/${BASH_REMATCH[1],,}${BASH_REMATCH[2]}"
    fi
    REPLY="$p"
}

git_branch=""
git_root=""
git_display_path=""
if [ -n "$cwd_path" ] && command -v git >/dev/null 2>&1; then
    _git_info=$(git -c "statusline.marker=$CHILD_SENTINEL" -C "$cwd_path" --no-optional-locks rev-parse --abbrev-ref HEAD --show-toplevel 2>/dev/null)
    if [ -n "$_git_info" ]; then
        mapfile -t _gi <<< "$_git_info"
        git_branch="${_gi[0]}"
        [ "$git_branch" = "HEAD" ] && git_branch=""   # detached HEAD 對齊 --show-current 的空值語意
        git_root="${_gi[1]}"
    fi
    if [ -n "$git_root" ]; then
        normalize_path "${HOME:-$USERPROFILE}"; home_norm="$REPLY"
        normalize_path "$git_root"; git_root_norm="$REPLY"
        # 需比到路徑分界，否則 home=/c/users/foo 會把 /c/users/foobar/x 誤縮成 ~bar/x
        if [ -n "$home_norm" ] && { [ "$git_root_norm" = "$home_norm" ] || [[ "$git_root_norm" == "$home_norm"/* ]]; }; then
            git_display_path="~${git_root_norm#$home_norm}"
        else
            git_display_path="$git_root_norm"
        fi
    fi
fi

diff_ins=""
diff_del=""
if [ -n "$git_root" ]; then
    # 快取鍵改用 repo 路徑而非 session_id：這個值本質上屬於 repo，同一 repo 開多個
    # session 不該各自重算。純 bash 字元替換轉檔名（零 fork）；這是多對一的有損映射，
    # 下面的 git_root 全字串比對因此從「防禦性檢查」升級成「必要的碰撞偵測」，不可拿掉。
    _grk="${git_root//[^A-Za-z0-9._-]/_}"
    _gc="${TMPDIR:-/tmp}/claude_sl_git_${_grk:-default}"
    _gcached=()
    [ -r "$_gc" ] && mapfile -t _gcached < "$_gc"
    # 哨符確認完整性，並靠 git_root 全字串比對排除檔名碰撞 —— 換專案或碰撞時視同未命中
    if (( ${#_gcached[@]} == 5 )) && [ "${_gcached[4]}" = "END" ] \
       && [ "${_gcached[1]}" = "$git_root" ] \
       && (( EPOCHSECONDS - ${_gcached[0]:-0} < GIT_DIFF_TTL )); then
        diff_ins="${_gcached[2]}"
        diff_del="${_gcached[3]}"
    else
        # --ignore-submodules=dirty：全庫 diff 的耗時多數來自逐一掃描每個 submodule
        # worktree 是否 dirty，但這個資訊對 numstat 加總沒有貢獻；=dirty 只忽略這個，
        # gitlink 本身的變更（真正該顯示的）仍會照常回報，不可誤用 =all（那會連
        # gitlink 變更都一併藏起來）。無 submodule 的 repo 上此旗標為 no-op。
        _numstat=$(git -c "statusline.marker=$CHILD_SENTINEL" -C "$git_root" --no-optional-locks diff --ignore-submodules=dirty HEAD --numstat 2>/dev/null)
        if [ -n "$_numstat" ]; then
            _ins=0; _del=0
            while read -r _a _b _; do
                isnum "$_a" && (( _ins += _a ))
                isnum "$_b" && (( _del += _b ))
            done <<< "$_numstat"
            diff_ins="$_ins"
            diff_del="$_del"
        fi
        printf '%s\n%s\n%s\n%s\nEND\n' "$EPOCHSECONDS" "$git_root" "$diff_ins" "$diff_del" > "$_gc"
    fi
fi

# 已過的重置時間顯示 Zz...（額度已重置，目前沒有計時中的視窗，像在休息；列出過去的時間會誤導）。
# 用純 ASCII：旋轉箭頭等「重置」符號在 Cascadia Mono 都沒有字形（原因見下方分支符號的說明），
# 且 ${#reset} 直接就是欄寬，render_seg 不需要為它特別處理寬度
RESET_MARK='Zz...'
format_reset() {
    num "${1%%.*}"   # resets_at 若帶小數，截掉小數部分，否則會被當成非數字而誤顯示重置符號
    if [ "$REPLY" -le "$EPOCHSECONDS" ]; then REPLY="$RESET_MARK"; return; fi
    printf -v REPLY '%(%y-%m-%d %H:%M:%S)T' "$REPLY"
}

render_seg() {
    local label="$1" pct_raw="$2" resets_at="$3" color_fn="${4:-color_for_pct}"
    local pct pct_s bar col reset
    printf -v pct "%.0f" "$pct_raw" 2>/dev/null || pct=0
    isnum "$pct" || pct=0
    make_bar "$pct"; bar="$REPLY"
    "$color_fn" "$pct"; col="$REPLY"
    printf -v pct_s '%3d' "$pct"   # 百分比固定 3 欄寬（100% 也不會錯位），不足補空格靠右，讓各列百分比後面的文字對齊
    SEG_W=$(( ${#label} + BAR_W + 1 + ${#pct_s} + 1 ))
    if [ -n "$resets_at" ]; then
        format_reset "$resets_at"; reset="$REPLY"
        SEG_W=$(( SEG_W + ${#reset} + 1 ))
        printf -v REPLY "${DIM}${label}${RESET}${col}${bar}${RESET} ${DIM}${pct_s}%% ${reset}${RESET}"
    else
        printf -v REPLY "${DIM}${label}${RESET}${col}${bar}${RESET} ${DIM}${pct_s}%%${RESET}"
    fi
}

SEP="${DIM} | ${RESET}"

# ctx、5H、7D 三列的標籤都固定 4 個字元，進度條才會在畫面上垂直對齊
ctx_w=0; five_w=0; week_w=0   # 各區段的顯示寬度，供第一段對齊分隔線用
ctx_right=""                  # ≤<模型上限>：先不接進 ctx_part，組版時向右靠齊到分隔線前
if [ -n "$used_pct" ]; then
    render_seg "ctx " "$used_pct" "" "color_for_ctx_pct"; ctx_part="$REPLY"; ctx_w=$SEG_W
    # 百分比的分母是 auto-compact 視窗，不是模型上限，所以兩個數字分開列：
    # @<壓縮視窗> 接在百分比後，≤<模型上限> 再接在後面（≤ 表示「最多到」）。
    # 視窗與模型上限相同時顯示 @~（分母就是模型上限）；無法反推時顯示 @?（分母不明）。
    if [ -z "$ctx_window" ]; then
        ctx_part+=" ${DIM}@?${RESET}"; ctx_w=$(( ctx_w + 3 ))
    elif [ "$ctx_window" = "$ctx_total" ]; then
        ctx_part+=" ${DIM}@~${RESET}"; ctx_w=$(( ctx_w + 3 ))
    else
        format_k "$ctx_window"; ctx_part+=" ${DIM}@${REPLY}${RESET}"; ctx_w=$(( ctx_w + 2 + ${#REPLY} ))
    fi
    if [ -n "$ctx_total" ]; then
        format_k "$ctx_total"; ctx_right="≤${REPLY}"; ctx_w=$(( ctx_w + 2 + ${#REPLY} ))
    fi
else
    ctx_part="${DIM}ctx ░░░░░░ --%${RESET}"; ctx_w=14
fi

# 5H / 7D 沒資料時（Claude Code 在視窗重置後會拿掉該視窗，第一次 API 回應前也沒有）畫佔位，
# 讓各列位置固定、看得出是「沒資料」；佔位寬度 = 標籤 4 + 進度條 BAR_W + 空格 + 百分比 3 + %
RL_EMPTY="${DIM}%s░░░░░░  --%%${RESET}"
if [ -n "$five_pct" ] && [ -n "$five_resets" ]; then
    render_seg "5H  " "$five_pct" "$five_resets"; five_part="$REPLY"; five_w=$SEG_W
else
    printf -v five_part "$RL_EMPTY" "5H  "; five_w=$(( 4 + BAR_W + 1 + 3 + 1 ))
fi

if [ -n "$week_pct" ] && [ -n "$week_resets" ]; then
    render_seg "7D  " "$week_pct" "$week_resets"; week_part="$REPLY"; week_w=$SEG_W
else
    printf -v week_part "$RL_EMPTY" "7D  "; week_w=$(( 4 + BAR_W + 1 + 3 + 1 ))
fi

model_part=""
[ -n "$model_label" ] && model_part="${ESC}[38;5;111m${model_label}${RESET}"

# ├ 是分支符號（U+251C）。符號必須選終端機預設字型（WT 的 Cascadia Mono）內有字形的字元：
# 沒有字形的符號（例如 ⎇ U+2387）會交給後備字型繪製，寬度與格子對不上，後面的文字會被推開一格
_branch_inner="${ESC}[38;5;215m├ ${git_branch}${RESET}"
num "${diff_ins:-0}"; _di=$REPLY
num "${diff_del:-0}"; _dd=$REPLY
if [ "$_di" -gt 0 ] || [ "$_dd" -gt 0 ]; then
    [ "$_di" -gt 0 ] && _branch_inner+=" ${ESC}[38;5;114m+${diff_ins}${RESET}"
    [ "$_dd" -gt 0 ] && _branch_inner+=" ${ESC}[38;5;203m-${diff_del}${RESET}"
fi

git_part=""
branch_part=""
[ -n "$git_display_path" ] && git_part="${ESC}[38;5;183m${git_display_path}${RESET}"
[ -n "$git_display_path" ] && [ -n "$git_branch" ] && branch_part="$_branch_inner"

cache_part=""
if isnum "$cache_read_tokens" && [ "$cache_read_tokens" -gt 0 ]; then
    format_k "$cache_read_tokens"; _cache="$REPLY"
    num "$cache_creation_tokens"; _cc=$REPLY
    num "$input_tokens"; _in=$REPLY
    # 三者都取自 current_usage；不可改用 total_input_tokens，它已是三者之和，再相加會重複計算，命中率永遠低於 50%
    _total_in=$(( cache_read_tokens + _cc + _in ))
    if [ "$_total_in" -gt 0 ]; then
        _hit_pct=$(( cache_read_tokens * 100 / _total_in ))
        color_for_cache_pct "$_hit_pct"; _col="$REPLY"
        format_k "$_total_in"
        cache_part="${_col}●${RESET} ${DIM}${_hit_pct}% ${_cache}/${REPLY}${RESET}"
    else
        cache_part="${DIM}● ${_cache}${RESET}"
    fi
fi

turn_part=""
isnum "$turn_count" && [ "$turn_count" -gt 0 ] && turn_part="${DIM}turn ${turn_count}${RESET}"

# 讀整份檔案但不 fork：read -d '' 讀到 EOF 為止
slurp() {
    REPLY=''
    [ -r "$1" ] || return
    IFS= read -r -d '' REPLY < "$1"
    while [[ $REPLY == *$'\n' ]]; do REPLY="${REPLY%$'\n'}"; done
}

# hook 狀態檔不受本腳本控制，可能含換行與連續空白；
# 一律壓成單行，否則會撐爛 status line 版面，也會破壞以行為單位的快取格式
flatten() {
    local s="${1//$'\n'/ }"
    s="${s//$'\r'/ }"
    while [[ $s == *"  "* ]]; do s="${s//  / }"; done
    REPLY="$s"
}

# session_id 會拼進檔名，只接受安全字元
_sid_safe=''
[[ $session_id =~ ^[A-Za-z0-9._-]+$ ]] && _sid_safe="$session_id"

state_part=""
hook_state=""
if [ -n "$_sid_safe" ]; then
    _sf="${TMPDIR:-/tmp}/claude_state_${_sid_safe}"
    [ -f "$_sf" ] && { slurp "$_sf"; flatten "$REPLY"; hook_state="$REPLY"; }
fi

if [ -n "$hook_state" ]; then
    case "$hook_state" in
        running) state_part="${ESC}[38;5;114m▶ 執行中${RESET}" ;;
        idle)    state_part="${ESC}[38;5;226m■ 等待指示${RESET}" ;;
        *)       state_part="${DIM}◉ ${hook_state}${RESET}" ;;
    esac
elif [ -n "$session_state" ]; then
    case "$session_state" in
        idle)                                  state_part="${ESC}[38;5;226m■ 等待指示${RESET}" ;;
        awaiting_selection|awaiting-selection) state_part="${ESC}[38;5;226m◉ 等待選擇${RESET}" ;;
        active|running)                        state_part="${ESC}[38;5;114m▶ 執行中${RESET}" ;;
        *)                                     state_part="${DIM}◉ ${session_state}${RESET}" ;;
    esac
else
    state_part="${ESC}[38;5;226m■ 等待指示${RESET}"
fi

line1=""
[ -n "$model_part"  ] && line1+="${model_part}"
[ -n "$git_part"    ] && line1+="${line1:+ }${git_part}"

# 以 SEP 串接非空參數
join_sep() {
    local p
    REPLY=''
    for p in "$@"; do
        [ -n "$p" ] && REPLY+="${REPLY:+$SEP}${p}"
    done
    return 0
}

# 第一段補空白到同一欄寬，讓第 2~4 列的分隔線垂直對齊；只在後面還有區段時才補，避免行尾多餘空白
col_w=$ctx_w
(( five_w > col_w )) && col_w=$five_w
(( week_w > col_w )) && col_w=$week_w
# ≤<模型上限> 向右靠齊到欄寬（貼在分隔線前），空白補在它與前一段之間；ctx_w 已含它與前一段之間的一個空格
if [ -n "$ctx_right" ]; then
    printf -v ctx_part '%s%*s%s' "$ctx_part" $(( col_w - ctx_w + 1 )) '' "${DIM}${ctx_right}${RESET}"
    ctx_w=$col_w
fi
join_aligned() {   # join_aligned <第一段> <第一段寬度> <其餘區段...>
    local first="$1" w="$2" rest
    shift 2
    join_sep "$@"; rest="$REPLY"
    if [ -n "$first" ] && [ -n "$rest" ]; then
        printf -v REPLY '%s%*s%s%s' "$first" $(( col_w - w )) '' "$SEP" "$rest"
    else
        join_sep "$first" "$rest"
    fi
}

join_aligned "$ctx_part" "$ctx_w" "$cache_part" "$turn_part"; line2="$REPLY"
join_aligned "$five_part" "$five_w" "$branch_part"; line3="$REPLY"
join_aligned "$week_part" "$week_w" "$state_part"; line4="$REPLY"

out="$line1"$'\n'"$line2"
[ -n "$line3" ] && out+=$'\n'"$line3"
[ -n "$line4" ] && out+=$'\n'"$line4"

printf '%s' "$out"
# node 結果不完整時不寫快取，避免把損壞畫面留到下一次
(( _ok )) && [ -n "$sid" ] && printf '%s\n%s\nEND\n' "$EPOCHSECONDS" "$out" > "$cache"
exit 0
