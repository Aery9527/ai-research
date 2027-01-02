# ai-research

用 Git submodule 追蹤上游的 skills、plugins 與 MCP servers。[上游清單與安裝指南](upstream/UPSTREAM.md) 收錄各專案的用途、安裝及更新方式。

| 上游 | 用途 |
| --- | --- |
| [anthropic-skills](upstream/UPSTREAM.md#anthropic-skills) | Anthropic 的 skills 與範例 |
| [webwright](upstream/UPSTREAM.md#webwright) | 瀏覽器操作與自動化 |
| [codex-plugin-cc](upstream/UPSTREAM.md#codex-plugin-cc) | 在 Claude Code 內呼叫 Codex 審查程式碼或處理任務 |
| [playwright-mcp](upstream/UPSTREAM.md#playwright-mcp) | 透過 MCP 操作瀏覽器 |

CLI 設定、提示詞、安裝工具、PowerShell 與 IDE 筆記由 [agent-of-initial](https://github.com/Aery9527/agent-of-initial) 維護。

## 取得上游內容

在新 clone 的根目錄執行以下命令，取出本庫指定的版本並啟用[本機 Git hooks](scripts/SCRIPTS.md#git-branch-hooks)。安裝 hooks 需要 Git 2.24 以上及 Node.js 18 以上。

```sh
git submodule update --init
git submodule status
node scripts/install-git-hooks.mjs
```

## 維護

- [Dependabot](.github/dependabot.yml) 每日檢查 submodule 更新。[sync-all](.agents/skills/sync-all/SKILL.md) 只處理已有對應同步流程的上游。其他更新請依[上游指南](upstream/UPSTREAM.md#同步上游更新)另行處理。
- 在 `main` 審查並提交父庫的版本指標與說明。請保留上游原始內容，遵守 [LORE](LORE_ch.md)。
- 使用 Claude Code 時，可用 [Link Agent Skills](scripts/SCRIPTS.md#link-agent-skills) 讓它讀取本庫的專案 skills。
