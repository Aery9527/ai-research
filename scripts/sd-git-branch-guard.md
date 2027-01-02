# Git branch guard

## Table of Contents

- [責任與邊界](#責任與邊界)
- [介面](#介面)
- [限制](#限制)

## 責任與邊界

- 本機 Git hooks 檢查 main 提交與推送方向；拒絕操作時保留狀態，由使用者決定後續處理。

```mermaid
flowchart LR
    Install["安裝入口"] -->|設定本機 hooksPath| Hooks["Git hooks"]
    Hooks -->|操作與 ref 更新| Guard["共用 branch 檢查器"]
    Guard -->|讀取| Git["本機 refs、提交與合併父本"]
    Guard --> Result["允許或拒絕操作"]
```

[Back to top](#table-of-contents)

---

## 介面

- [安裝入口](install-git-hooks.mjs) 設定本 clone 的 hooksPath，保留既有自訂 hook 設定。
- [Git hook 入口](../.githooks/) 共用 [branch 檢查器](git-branch-guard.mjs)；[隔離測試](tests/test_git_branch_guard.py) 定義具體驗收情境。
- 安裝與操作方式見 [Scripts 說明](SCRIPTS.md#git-branch-hooks)；上層流程見 [branch 保護](../docs/bd-branch-protection.md)。

[Back to top](#table-of-contents)

---

## 限制

- Git 2.24 以上與 Node.js 18 以上必須可從 Git 呼叫的 shell PATH 執行；每個 clone 必須另行啟用 hooks。
- 提交時必須位在 `main` 並能解析 HEAD 和 `origin/main`。自動合併提交會被拒絕。手動提交時會一併檢查 `MERGE_HEAD`。
- 只允許推送至 origin。標籤與其他非分支 refs 略過分支檢查。推送分支時逐筆檢查來源、目標與提交。只接受目前 `main` 或 `HEAD` 更新已存在的 `origin/main`，且遠端原提交必須是本機版本的祖先。檢查器只核對 remote 名稱，不驗證 URL。
- 檢查器比對本機 `env/*` 和 `origin/env/*` 的歷史。若本次引入的提交同時存在於已知環境分支且尚未出現在 `origin/main`，即拒絕操作。
- Hooks 使用本機 refs，不主動 fetch。維護者須先更新 refs 並確認 submodule 狀態。Hooks 可以略過，無法攔截 GitHub 網頁或 API 操作，也無法判斷複製、squash 或 cherry-pick 的內容來源。

[Back to top](#table-of-contents)
