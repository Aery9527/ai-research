#!/usr/bin/env bash
# Hook: Stop
#   標記 session 狀態為 idle，供 statusline 顯示「等待指示」。
#
# 設計約束同 state-running.sh：settings.json 用 exec form 直接啟動 bash.exe，
# 本腳本內容維持 builtin-only（不用 cat/node），兩者合起來讓整條呼叫鏈不 fork 出
# 會被 MSYS2 CreateProcess(SUSPENDED) 卡死的子行程。

input=''
[ -t 0 ] || IFS= read -r -N 4096 -t 0.5 input

_re_sid='"session_id"[[:space:]]*:[[:space:]]*"([A-Za-z0-9._-]+)"'
[[ $input =~ $_re_sid ]] || exit 0
sid="${BASH_REMATCH[1]}"

printf 'idle' > "${TMPDIR:-/tmp}/claude_state_${sid}"

exit 0
