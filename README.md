# mac-disk-cleanup

macOS のストレージ空き容量を安全に確保するための Agent Skill と、読み取り専用の容量診断スクリプトです。
最初にディスク全体を実測して本当のボトルネックを特定し、安全に再生成できる領域（Tier 1）と利用状況に依存する領域（Tier 2）に分けて整理します。

## 特徴

- **実測ファースト**: `df`、`diskutil`、ホーム配下、`~/Library`、`/private/var/folders`、開発ディレクトリのビルド成果物などを一度に計測し、思い込みで個人ファイルを消すのを防ぎます。
- **外科的な削減**: プロジェクトやツールのフォルダを丸ごと消さず、`target/`、`.venv`、`node_modules`、古い世代のスナップショットなど再生成できる部分だけを対象にします。
- **安全な削除手段**: Tier 1 は各ツールの公式コマンドや明示パスで削除し、判断が利用状況に依存する Tier 2 は既定で macOS の `/usr/bin/trash` を使ってゴミ箱へ移動します。
- **削除前の安全確認**: 稼働中プロセス（`pgrep`）、常駐サービス（`brew services` / `launchctl`）、Git worktree や `.gitignore` の対象有無を確認してから候補を出します。
- **履歴と増減の記録**: スキャン結果のスナップショットと掃除の記録を `~/.local/state/mac-disk-cleanup/` に保存し、次回実行時に 500 MB 以上増減した場所を特定できます。

## 動作要件

- macOS
- Bash および標準コマンド（`df`、`du`、`diskutil`、`stat`、`/usr/bin/trash`）
- 開発ディレクトリの判定を行う場合は `git`（任意）
- Homebrew サービスの一覧を取得する場合は `brew`（任意）

`~/.Trash` のサイズをターミナルから計測するには、macOS の「フルディスクアクセス」権限が必要です。権限がない場合は計測できない旨を表示してスキップします。

## インストール

### skills CLI を使う場合

```bash
npx skills add armaniacs/mac-disk-cleanup
```

### 手動で配置する場合

```bash
git clone https://github.com/armaniacs/mac-disk-cleanup.git ~/.agents/skills/mac-disk-cleanup
```

利用している AI エージェントが別のスキルディレクトリを参照する場合は、そのディレクトリへクローンまたはシンボリックリンクを作成してください。

## 使い方

### AI エージェントから使う

スキルを導入した状態で、次のような依頼を投げると起動します。

```text
Mac のストレージ空き容量が足りない。どこが容量を食っているか調べて安全に掃除したい。
```

```text
~/Documents と ~/Downloads を Google Drive に逃がせば容量が空くか見てほしい。
```

```text
Rust のビルドでディスクがいっぱいになった。~/Playground 配下の成果物を安全に整理したい。
```

```text
~/Playground/my-project だけ見て、不要なビルド成果物を整理したい。
```

### 診断スクリプトを単体で使う

同梱の `scripts/scan_disk.sh` は読み取り専用の診断スクリプトです（スナップショット保存を除き、ユーザーファイルは変更・削除しません）。

```bash
# 全体診断（通常 30〜90 秒）
./scripts/scan_disk.sh

# 開発ディレクトリのビルド成果物探索を省いて高速に確認
./scripts/scan_disk.sh --quick

# 既定以外の開発ディレクトリを指定（~ の代わりに $HOME を使用）
./scripts/scan_disk.sh --roots "$HOME/work:$HOME/oss"

# 特定フォルダだけを対象に df と成果物一覧を数秒で表示
./scripts/scan_disk.sh --only-roots --roots "$HOME/Playground/foo"

# スナップショットを保存せずに実行
./scripts/scan_disk.sh --no-save
```

スナップショットは `~/.local/state/mac-disk-cleanup/` に最新 12 件まで保持され、掃除記録は同ディレクトリの `cleanup-log.md` に追記されます。

## ワークフロー概要

1. **Phase 0（全体診断）**: `scripts/scan_disk.sh` でディスク全体の使用状況とボトルネックを把握します。
2. **Phase 1（分類と安全確認）**: 候補を Tier 1（再生成できる）と Tier 2（利用状況に依存する）に分け、稼働中プロセス・常駐サービス・Git worktree・`.gitignore` 状態を確認します。
3. **Phase 2（Tier 1 の実行・検証）**: 承認を得たうえで公式コマンドを優先して削除し、`df` の前後差を検証します。
4. **Phase 3（Tier 2 の対話仕分け）**: 影響（Cons）や部分削除の選択肢を示して対象を選び、既定で `trash` によりゴミ箱へ移動します。
5. **Phase 4（完了検証・記録）**: 保護対象の残存を確認し、`cleanup-log.md` に記録して再発防止策を提案します。

## リポジトリ構成

- `SKILL.md` - スキル定義と診断・整理ワークフロー手順
- `references/targets-macos.md` - macOS 開発環境で容量を圧迫しやすい対象領域と安全な削除レシピ
- `scripts/scan_disk.sh` - 読み取り専用の macOS ディスク容量診断スクリプト
- `evals/evals.json` - スキルの挙動を検証するための評価ケース定義
- `LICENSE` - Apache License 2.0 本文
- `README.md` - 本ドキュメント

## ライセンス

[Apache License 2.0](LICENSE) のもとで公開しています。

Copyright 2026 Yasuhiro ARAKI
