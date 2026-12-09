#!/usr/bin/env bash
# Hook: UserPromptSubmit / PreToolUse
#   標記 session 狀態為 running，供 statusline 顯示「執行中」；由 Stop hook（state-idle.sh）改回 idle。
#
# 設計約束：本腳本掛在 PreToolUse，每一次工具呼叫都會執行且為阻塞呼叫。settings.json
# 用 exec form（從 Path 找到的 bash.exe + args）直接啟動 bash.exe，跳過外層 shell 包裝，
# 避免巢狀 bash.exe；本腳本內容維持 builtin-only（不用 cat/node/head/sed），
# 兩者合起來讓整條呼叫鏈不 fork 出任何會被 MSYS2 CreateProcess(SUSPENDED) 卡死的子行程。

# stdin：-N 是有緩衝的批次讀取，-d '' 在 MSYS2 上是逐位元組讀取、大 payload 下慢一個
# 數量級（hook 的 payload 可能內嵌使用者貼上的大段 prompt 或 Write/Edit 的完整檔案內容）。
# 只需要開頭的 session_id，4096 已足夠。0.5 秒是本腳本唯一的等待點：這是純粹的狀態顯示用途，
# 寧可偶爾漏一次更新（fail-open）也不要讓工具呼叫被拖住。
# -N 的數量單位是 bytes 或字元，取決於 LANG/LC_ALL/LC_CTYPE：這台機器三者皆未設定，
# bash 退回 C locale，是 byte 語意；session_id 在開頭且為 ASCII，不受影響。
input=''
[ -t 0 ] || IFS= read -r -N 4096 -t 0.5 input

# session_id 會直接拼進檔名，字元集限制同時擔任路徑安全驗證
_re_sid='"session_id"[[:space:]]*:[[:space:]]*"([A-Za-z0-9._-]+)"'
[[ $input =~ $_re_sid ]] || exit 0
sid="${BASH_REMATCH[1]}"

printf 'running' > "${TMPDIR:-/tmp}/claude_state_${sid}"

# hook 的離開碼有語意：PreToolUse 回傳非零（尤其是 2）會擋掉或干擾工具呼叫。
# 上面的 read／[[ ]]／printf 都可能回傳非零，必須明確歸零。
exit 0
