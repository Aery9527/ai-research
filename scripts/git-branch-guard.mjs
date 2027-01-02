#!/usr/bin/env node
// 驗證本機 Git 的 分支、歷史與推送方向；不修改 refs 或工作區。
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const mainRef = 'refs/remotes/origin/main';

// 執行 Git；非預期的結束碼不可當成安全狀態。
function git(args, allowed = [0]) {
    const result = spawnSync('git', args, { encoding: 'utf8', maxBuffer: 32 * 1024 * 1024 });
    if (result.error || !allowed.includes(result.status)) {
        throw new Error(`Git 檢查失敗，請先確認狀態：${result.error?.message ?? result.stderr.trim()}`);
    }
    return result;
}

// 讀取 Git 的換行分隔輸出；不適用於檔案路徑。
function lines(text) {
    return text.trim().split(/\r?\n/).filter(Boolean);
}

// 回傳祖先關係；1 是已確認非祖先，其餘錯誤必須停止。
function ancestor(older, newer) {
    return git(['merge-base', '--is-ancestor', older, newer], [0, 1]).status === 0;
}

// 只接受可解析的 commit，缺少 fetch 物件時拒絕操作。
function commit(ref) {
    const result = git(['rev-parse', '--verify', `${ref}^{commit}`], [0, 128]);
    if (result.status !== 0) {
        throw new Error(`缺少 commit ${ref}；請先 fetch origin 並確認狀態。`);
    }
    return result.stdout.trim();
}

// 只在具名的 main 上操作。
function requireMain() {
    if (git(['symbolic-ref', '--quiet', 'HEAD'], [0, 1]).stdout.trim() !== 'refs/heads/main') {
        throw new Error('請在 main 操作，不接受其他分支或 detached HEAD。');
    }
}

// 回傳 merge 狀態；自動 merge hook 執行時尚無 MERGE_HEAD。
function mergeHeads() {
    const file = resolve(git(['rev-parse', '--git-path', 'MERGE_HEAD']).stdout.trim());
    return existsSync(file) ? lines(readFileSync(file, 'utf8')) : [];
}

// main 不可引入可從已知 env refs 追溯、且尚未存在 remote main 的 commits。
function noEnvironmentHistory(tips) {
    const refs = lines(git(['for-each-ref', '--format=%(refname) %(objectname)',
        'refs/heads/env/', 'refs/remotes/origin/env/']).stdout);
    if (!refs.length) return;
    const introduced = new Set(lines(git(['rev-list', ...tips, '--not', mainRef]).stdout));
    for (const entry of refs) {
        const [ref, tip] = entry.split(' ');
        const found = lines(git(['rev-list', tip, '--not', mainRef]).stdout)
            .find(sha => introduced.has(sha));
        if (found) {
            throw new Error(`main 不可引入 ${ref} 的未發布歷史 ${found}；若 env 從未推送的 main 建立而造成來源歧義，請停下詢問使用者。`);
        }
    }
}

function checkCommit() {
    requireMain();
    commit(mainRef);
    noEnvironmentHistory([commit('HEAD'), ...mergeHeads()]);
}

// 逐筆檢查 Git 提供的實際來源和目的 ref。
function checkPush(remote) {
    if (remote !== 'origin') throw new Error('只允許推送至 origin。');
    commit(mainRef);
    for (const update of lines(readFileSync(0, 'utf8'))) {
        const fields = update.split(/\s+/);
        if (fields.length !== 4) throw new Error('無法解析 pre-push ref 更新。');
        const [localRef, localOid, remoteRef, remoteOid] = fields;
        if (!remoteRef.startsWith('refs/heads/')) continue;
        requireMain();
        if (remoteRef !== 'refs/heads/main' || (localRef !== remoteRef && localRef !== 'HEAD') ||
            /^0+$/.test(localOid) || /^0+$/.test(remoteOid)) {
            throw new Error('只允許以 main 或 HEAD 更新既有的 origin/main。');
        }
        const tip = commit(localOid);
        if (tip !== commit('HEAD') || !ancestor(commit(remoteOid), tip)) {
            throw new Error('只允許以目前 main 快轉遠端 main。');
        }
        noEnvironmentHistory([tip]);
    }
}

try {
    if (Number(process.versions.node.split('.')[0]) < 18) throw new Error('需要 Node.js 18 以上。');
    const mode = process.argv[2];
    if (mode === 'pre-commit') checkCommit();
    else if (mode === 'pre-push') checkPush(process.argv[3]);
    else if (mode === 'pre-merge-commit') {
        throw new Error('自動 merge 無法可靠確認來源；請使用 git merge --no-commit <ref>，再執行 git commit 進行檢查。');
    } else throw new Error(`不支援的 hook：${mode}。`);
} catch (error) {
    process.stderr.write(`[拒絕] ${error.message}\n`);
    process.exitCode = 1;
}
