# 維護腳本

- [Link Agent Skills](#link-agent-skills) 管理本機專案 skills 連結。
- [Git Branch Hooks](#git-branch-hooks) 啟用並驗證本機分支規則。

## Link Agent Skills

### 目的

- [link-agent-skills.ps1](link-agent-skills.ps1) 與 [link-agent-skills.sh](link-agent-skills.sh) 將本機 `.claude/skills` 連到實體 [.agents/skills](../.agents/skills/)，讓 Claude Code 與其他 agent 使用同一批專案 skills。
- PowerShell 版使用 Windows junction；Bash 版使用 Unix symlink。

### 參數與選單

- 兩支腳本都沒有命令列參數，執行後選擇模式：

| 選項 | 行為 |
|------|------|
| `0` | 取消，不做任何修改 |
| `1` | 建立或修復整個 skills 目錄的連結 |
| `3` | 移除指向此專案 [.agents/skills](../.agents/skills/) 的連結，保留來源內容 |

- 其他選項均回傳非零結束碼；不提供逐一 skill 連結模式。

### 行為與限制

- [.agents/skills](../.agents/skills/) 必須是存在的實體目錄；腳本不負責搬移 skills。
- 建立時會建立缺少的 `.claude` 父目錄；若已有連結，僅移除連結本身，再指向目前專案的 skills。
- 若 `.claude/skills` 是實體目錄或檔案，腳本會中止並保留內容，必須先完成內容遷移。
- 取消連結時，若連結指向其他位置，腳本會中止並保留該連結；連結不存在時不做修改。
- 兩支腳本只管理本機連結，不修改 [.gitignore](../.gitignore)；該檔固定忽略 `.claude/skills`。
- PowerShell 版支援 Windows PowerShell 5.1 以上；Bash 版需要原生 symlink 支援，使用 `nativestrict` 防止 Git Bash 複製成實體目錄，缺少 symlink 權限時會直接失敗。
- 修復會先移除既有連結；若建立新連結失敗，來源內容保留，Windows 使用者可用 PowerShell 版重建連結。
- 連結建立或修復後，使用專案 skills 前必須依目前 agent 環境支援的方式重新載入 skills。

### 範例

- Windows PowerShell：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\link-agent-skills.ps1
```

- macOS / Linux：

```bash
bash ./scripts/link-agent-skills.sh
```

- 選擇 `1` 後的成功輸出包含：

```text
[OK] .claude/skills -> .agents/skills
```

---

## Git Branch Hooks

- [安裝入口](install-git-hooks.mjs) 需要 Git 2.24 以上與 Node.js 18 以上。兩者必須可從 Git 使用的 shell PATH 執行；clone 前不會自動安裝 hooks，每個 clone 取得後都必須執行一次：

```sh
node scripts/install-git-hooks.mjs
```

- 安裝只設定本 repo 的 `core.hooksPath=.githooks`，不修改全域設定，不自動 fetch、commit 或 push；重複執行可沿用相同設定。先確認本機已有 fetch 後的 origin/main。若 hooksPath 指向其他位置，或未設定 hooksPath 且預設 hooks 目錄有自訂內容，安裝停止，不覆蓋或串接。
- [pre-commit](../.githooks/pre-commit)、[pre-merge-commit](../.githooks/pre-merge-commit)、[pre-push](../.githooks/pre-push) 共用 [檢查器](git-branch-guard.mjs)。hook 入口必須以 LF、Git mode 100755 版本化，Unix checkout 也必須可執行；缺少 Node 時操作會失敗，不放行。
- 在 `main` 可選擇部分檔案提交。合併需要建立提交時，請以 `git merge --no-commit <ref>` 保留審查機會，再明確提交。自動建立合併提交會被拒絕。
- 推送至 origin 的分支只接受目前 `main` 或其 `HEAD` 快轉更新既有的 `origin/main`。其他分支、建立或刪除分支及非快轉更新都會被拒絕。標籤與其他非分支 refs 不受分支規則限制。
- [防護範圍與限制](sd-git-branch-guard.md) 說明如何比對已知的環境分支歷史。可在根目錄以 Python 3 執行[隔離測試](tests/test_git_branch_guard.py)。

```sh
python -B -X utf8 -m unittest discover -s scripts/tests -v
```
