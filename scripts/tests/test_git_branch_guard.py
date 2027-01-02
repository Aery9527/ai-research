"""以隔離 Git remote 驗證 branch 防護，不操作使用者的遠端。

code-mereology-leaf: scripts/sd-git-branch-guard.md
"""

import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
HOOKS = ('pre-commit', 'pre-merge-commit', 'pre-push')


class BranchGuardTests(unittest.TestCase):
    """透過真正 commit、merge 與 push 驗證允許及拒絕的情境。"""

    def setUp(self):
        """建立含空白與中文路徑的 clone，並安裝受測 hooks。"""
        self.tmp = tempfile.TemporaryDirectory(prefix='branch-guard-')
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)
        self.repo = self.base / '測試 repo'
        self.remote = self.base / 'remote.git'
        self.repo.mkdir()
        self.git('init', '--bare', str(self.remote))
        self.git('init', '-b', 'main')
        self.git('config', 'user.name', 'Guard Test')
        self.git('config', 'user.email', 'guard@example.invalid')
        for relative in ['scripts/git-branch-guard.mjs', 'scripts/install-git-hooks.mjs',
                         *[f'.githooks/{name}' for name in HOOKS]]:
            target = self.repo / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / relative, target)
            if relative.startswith('.githooks/'):
                target.chmod(0o755)
        self.write('README.md', '共用內容\n')
        self.git('add', '.')
        self.git('update-index', '--chmod=+x', *[f'.githooks/{name}' for name in HOOKS])
        self.git('commit', '-m', 'base')
        self.git('remote', 'add', 'origin', str(self.remote))
        self.git('push', '-u', 'origin', 'main')
        self.install()

    def git(self, *args, ok=True):
        """執行 Git，保留預期拒絕操作的結果供斷言使用。"""
        env = dict(os.environ, GIT_TERMINAL_PROMPT='0', LC_ALL='C', GIT_EDITOR='true')
        result = subprocess.run(['git', *args], cwd=self.repo, env=env,
                                capture_output=True, encoding='utf-8', errors='replace', timeout=30)
        if ok:
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result

    def write(self, relative, content):
        """寫入指定 fixture 檔案。"""
        path = self.repo / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding='utf-8')

    def install(self, ok=True):
        """以 Node 執行安裝入口。"""
        result = subprocess.run(['node', 'scripts/install-git-hooks.mjs'], cwd=self.repo,
                                capture_output=True, encoding='utf-8', errors='replace', timeout=30)
        if ok:
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result

    def commit(self, path='legacy.txt', content='測試資料\n', bypass=False):
        self.write(path, content)
        self.git('add', path)
        return self.git('commit', *(['--no-verify'] if bypass else []), '-m', 'case', ok=False)

    def env_branch(self):
        self.git('switch', '-c', 'env/test')

    def rejected(self, result):
        """確認 hook 明確拒絕操作，而非只列出提示。"""
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('[拒絕]', result.stdout + result.stderr)

    def test_main_selective_staging_and_install_idempotency(self):
        """main 可只提交指定檔案，重複安裝不變更行為。"""
        self.install()
        self.write('unrelated.txt', '保留\n')
        self.assertEqual(self.commit('README.md', 'main 改動\n').returncode, 0)
        self.git('push', 'origin', 'main')

    def test_known_env_history_cannot_return_to_main(self):
        """手動 merge 及略過 merge hook 後的 main push 都會被擋。"""
        self.env_branch()
        self.assertEqual(self.commit(bypass=True).returncode, 0)
        self.git('switch', 'main')
        self.assertEqual(self.commit('README.md', 'main 分岔\n').returncode, 0)
        self.git('merge', '--no-commit', 'env/test')
        self.rejected(self.git('commit', '-m', 'bad return', ok=False))
        self.git('commit', '--no-verify', '-m', 'bypass')
        self.rejected(self.git('push', 'origin', 'main', ok=False))

    def test_fast_forward_env_into_main_is_blocked_on_push(self):
        """fast-forward 不跑 merge hook，仍會在 push 被擋。"""
        self.env_branch()
        self.assertEqual(self.commit(bypass=True).returncode, 0)
        self.git('switch', 'main')
        self.git('merge', '--ff-only', 'env/test')
        self.rejected(self.git('push', 'origin', 'main', ok=False))

    def test_ref_mapping_and_multi_ref_push(self):
        """不能用 HEAD:main 或混合多個 ref 繞過目的地檢查。"""
        self.env_branch()
        self.assertEqual(self.commit(bypass=True).returncode, 0)
        self.rejected(self.git('push', 'origin', 'HEAD:main', ok=False))
        self.rejected(self.git('push', 'origin', 'env/test:main', ok=False))
        self.rejected(self.git('push', 'origin', 'env/test:env/other', ok=False))
        self.git('branch', 'feature/unsupported')
        self.rejected(self.git('push', 'origin', 'env/test', 'feature/unsupported', ok=False))
        self.assertEqual(self.git('ls-remote', 'origin', 'refs/heads/env/test').stdout, '')

    def test_unsupported_commits(self):
        self.git('switch', '--detach')
        self.rejected(self.commit())
        self.git('switch', '-c', 'feature/test')
        self.rejected(self.commit())
        self.env_branch()
        self.rejected(self.commit())
        self.rejected(self.git('push', 'origin', 'env/test', ok=False))

    def test_main_destination_and_remote(self):
        self.assertEqual(self.commit().returncode, 0)
        self.git('tag', 'test-tag')
        self.git('remote', 'add', 'other', str(self.remote))
        self.rejected(self.git('push', 'other', 'main', ok=False))
        self.rejected(self.git('push', 'origin', ':main', ok=False))
        self.git('push', 'origin', 'test-tag')
        self.rejected(self.git('push', 'origin', 'main:env/test', ok=False))
        self.git('branch', 'alias')
        self.rejected(self.git('push', 'origin', 'alias:main', ok=False))
        self.git('push', 'origin', 'HEAD:main')

    def test_rollback_and_creation(self):
        original = self.git('rev-parse', 'HEAD').stdout.strip()
        self.assertEqual(self.commit().returncode, 0)
        self.git('push', 'origin', 'main')
        self.git('switch', '--detach')
        self.git('branch', '-f', 'main', original)
        self.git('switch', 'main')
        self.rejected(self.git('push', '--force', 'origin', 'main', ok=False))
        self.git('--git-dir=' + str(self.remote), 'update-ref', '-d', 'refs/heads/main')
        self.rejected(self.git('push', 'origin', 'main', ok=False))

    def test_manual_merge_on_main(self):
        """分歧歷史不含環境提交時，允許審查後手動提交合併。"""
        self.git('switch', '-c', 'feature')
        self.assertEqual(self.commit(bypass=True).returncode, 0)
        self.git('switch', 'main')
        self.assertEqual(self.commit('README.md', 'main 更新\n').returncode, 0)
        self.git('merge', '--no-commit', 'feature')
        self.assertEqual(self.git('rev-parse', 'MERGE_HEAD').stdout,
                         self.git('rev-parse', 'feature').stdout)
        self.git('commit', '-m', 'reviewed merge')
        self.git('push', 'origin', 'main')

    def test_automatic_merge_is_rejected(self):
        self.git('switch', '-c', 'feature')
        self.assertEqual(self.commit(bypass=True).returncode, 0)
        self.git('switch', 'main')
        self.rejected(self.git('merge', '--no-ff', '--no-edit', 'feature', ok=False))

    def test_origin_main_missing_and_remote_old_object_missing(self):
        """缺少必要 refs 或遠端舊物件時明確拒絕，不能假定安全。"""
        self.git('update-ref', '-d', 'refs/remotes/origin/main')
        self.rejected(self.commit())
        self.git('fetch', 'origin')
        result = subprocess.run(['node', 'scripts/git-branch-guard.mjs', 'pre-push', 'origin'],
                                cwd=self.repo, input='refs/heads/main ' + self.git('rev-parse', 'HEAD').stdout.strip() +
                                ' refs/heads/main ' + '1' * 40 + '\n',
                                capture_output=True, encoding='utf-8', timeout=30)
        self.rejected(result)

    def test_main_with_unpublished_commit_also_on_env_is_conservatively_rejected(self):
        """無法確認來源的共享未發布歷史採保守拒絕並指出 env ref。"""
        self.assertEqual(self.commit('README.md', 'unpublished\n').returncode, 0)
        self.git('branch', 'env/ambiguous')
        result = self.git('push', 'origin', 'main', ok=False)
        self.rejected(result)
        self.assertIn('env/ambiguous', result.stderr)

    def test_installer_preserves_existing_custom_hooks(self):
        """不覆蓋其他 hooksPath 或預設 hooks 內的自訂 hook。"""
        self.git('config', 'core.hooksPath', 'custom-hooks')
        self.assertNotEqual(self.install(ok=False).returncode, 0)
        self.assertEqual(self.git('config', '--get', 'core.hooksPath').stdout.strip(), 'custom-hooks')
        self.git('config', '--unset', 'core.hooksPath')
        self.write('.git/hooks/pre-commit', '#!/bin/sh\nexit 0\n')
        self.assertNotEqual(self.install(ok=False).returncode, 0)

if __name__ == '__main__':
    unittest.main(verbosity=2)
