# macOS Disk Cleanup Targets Reference

macOS の開発環境で容量を圧迫しやすい代表領域と、安全な確認・削減レシピ集。

## 目次

1. [macOS システム・一時ファイル](#1-macos-システム一時ファイル)
2. [パッケージマネージャ・言語キャッシュ](#2-パッケージマネージャ言語キャッシュ)
3. [開発リポジトリ・ビルド成果物・調査履歴](#3-開発リポジトリビルド成果物調査履歴)
4. [AI ツール・ローカルモデル・VM・コンテナ](#4-ai-ツールローカルモデルvmコンテナ)
5. [エディタ・ブラウザ](#5-エディタブラウザ)
6. [Xcode・iOS・Docker・メール・ゴミ箱](#6-xcodeiosdockerメールゴミ箱)
7. [再発防止の習慣](#7-再発防止の習慣)

具体的なツール名（kilo、Zed の agent 名、graphify-out 等）は実例であり、同種のツールにも同じ考え方（稼働中は保護、DB・認証は残して再生成できる部分だけ消す）を当てはめる。

---

## 1. macOS システム・一時ファイル

| 対象 | Tier | 確認・対処・注意点 |
|---|---:|---|
| `/private/var/folders/.../X/com.google.Chrome.code_sign_clone` | 1 | Chrome の署名検証用クローン残骸。`code_sign_clone.*` を削除（親ディレクトリ `X` 自体は消さない）。**APFS Copy-on-Write クローンを共有しているため、見かけの `du` より `df` の実回収量が大幅に少ないことがある**。 |
| `/private/var/folders/.../T/<tool>` | 1 | エージェントやテストランナーの一時作業ディレクトリ。**丸ごと消さず**、`ls -lhT` と `du -h -d 2` で中身を見て、中の `target/`・`node_modules/`・古い一時ビルドのみを削除する。当日付の再現ログや成果物が残っていないか注意。 |
| `~/Library/Application Support/com.apple.wallpaper/aerials/videos` | 2 | macOS 空撮ライブ壁紙の動画データ（4〜5 GB になりやすい）。**先に「システム設定 → 壁紙」を静止画または単色に変えてから削除する**こと。そうしないと macOS が自動で再ダウンロードする。 |
| Time Machine ローカルスナップショット | 1/2 | `tmutil listlocalsnapshots /` で存在確認。通常は空き容量不足時に自動解放されるが、大量に残っている場合は `tmutil deletelocalsnapshots <date>` 等を検討。 |

---

## 2. パッケージマネージャ・言語キャッシュ

原則として各ツールの公式コマンドを使い、`mise` 経由などで PATH が通っていない場合は `~/.local/share/mise/shims` 等を確認する。

- **npm**（`~/.npm`）
  ```bash
  npm cache clean --force
  rm -rf ~/.npm/_npx
  ```
- **bun**（`~/.bun/install/cache`）
  ```bash
  bun pm cache rm
  ```
- **uv**（`~/.cache/uv`）
  - **重要**: 先に不要な `.venv` を削除してから実行するとハードリンク参照が外れて回収できる。残存 `.venv` からハードリンク参照中のエントリは残る。
  ```bash
  uv cache prune --force
  ```
- **Homebrew**（`~/Library/Caches/Homebrew/downloads` 等）
  - `brew cleanup` 単体ではダウンロードキャッシュが残るため `-s` を付ける。
  ```bash
  brew cleanup -s --prune=all --dry-run
  brew cleanup -s --prune=all
  ```
- **mise 旧ランタイム**（`~/.local/share/mise/installs`）
  - プロジェクトの `.mise.toml` 参照有無を `mise ls` で確認してから削除。macOS の `uchg`（immutable）フラグで消えないことがある。
  ```bash
  mise ls
  mise uninstall <tool>@<version>
  # 消えない場合のみフラグ解除
  chflags -R nouchg ~/.local/share/mise/installs/<tool>/<version>
  ```
- **Go / pip / sccache / Playwright / Puppeteer**
  ```bash
  go clean -cache
  pip cache purge
  rm -rf ~/Library/Caches/Mozilla.sccache
  ```
  - Playwright（`~/Library/Caches/ms-playwright/`）や Puppeteer（`~/.cache/puppeteer/chrome/`）は旧リビジョンだけを `ls` で確認して削除。

---

## 3. 開発リポジトリ・ビルド成果物・調査履歴

削除前に `git worktree list` や `git status --ignored -s` で `.gitignore` 対象かを確認し、リポジトリ本体や成果物を消さない。

- **Rust `target/`（worktree 内を含む）**
  - worktree フォルダ自体は残し、マニフェスト指定で `target/` だけを消す。
  ```bash
  cargo clean --manifest-path /path/to/repo/Cargo.toml
  ```
- **評価用・サンドボックス内の `.venv`**
  - テスト対象ソースと `.git` は保持し、`.venv` のみ削除する。先に列挙し、出てきた絶対パスを 1 つずつ消す。
  ```bash
  find /path/to/sandbox -mindepth 2 -maxdepth 2 -type d -name .venv
  rm -rf /path/to/sandbox/project-a/.venv
  ```
- **PR 動画・Remotion・Playwright 撮影プロジェクト**
  - 完成動画（`output/`）、動画ソース（`remotion/src/`、`remotion/public/`）、静止画（`stills/`）、記事 Markdown は絶対に保持する。
  - 再生成可能な `.browsers/`、`.npm-cache/`、`.work/`、`node_modules/`、`tmp-profile*` のみを対象にする。
- **日付付きスナップショット（例: `graphify-out/YYYY-MM-DD/`）**
  - ルートの最新ファイル（`graph.json`、`graph.html`、`GRAPH_REPORT.md`、`manifest.json`、`cache/`、`.graphify_*`）と**最新の日付フォルダ 1 世代**だけを残し、それより古い `YYYY-MM-DD` フォルダを削除する。
  - 日付フォルダを列挙し、最新以外を 1 つずつ消す（パターンは年に依存しない）。
  ```bash
  find /path/to/repo/graphify-out -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]' | sort
  rm -rf /path/to/repo/graphify-out/YYYY-MM-DD
  ```
- **テスト・カバレッジ・ミューテーションレポート**
  - `.gitignore` 対象の `reports/mutation` や `coverage/` などは確認のうえ削除可能。

---

## 4. AI ツール・ローカルモデル・VM・コンテナ

- **Claude Desktop VM**（`~/Library/Application Support/Claude/vm_bundles`）
  - Cowork / Code VM 用イメージ（約 10 GB 規模になる）。通常のチャット履歴や CLI 版 Claude Code には影響しないが、VM 内の未保存作業ファイルと初期化イメージが消える点を説明する。
- **LM Studio**（`~/.lmstudio`）
  - `extensions/`、`models/`、`.internal/` が肥大化しやすい。会話履歴（`conversations/`）や `settings.json` を残す「部分削除」と「丸ごと削除」の選択肢を示す。
- **ローカル ONNX / GGUF モデル**（`~/.local/share/<tool>/model.onnx_data`, `~/.ollama` 等）
  - 最終更新日時を示し、最近使っているかと再取得コスト（数 GB の再ダウンロード）を伝える。
- **AI コーディングツールの状態・履歴（例: `kilo`）**
  - **部分削除（推奨）**: 会話 DB（`kilo.db`）・`storage/`・認証（`auth.json`, `account.json`）を残し、`~/.local/state/kilo/indexing`、`~/.local/share/kilo/snapshot`、`~/.local/share/kilo/log` だけを消す。
  - **全削除**: セッション履歴ごと消える Cons を必ず明示する。
- **Colima / Lima（Docker VM）の完全削除**
  - LaunchAgent で常駐している場合は先にサービスを止めないと `~/.colima` を消しても再生成される。また `lima` を他で使っていないか確認してから削除する。
  ```bash
  brew services list
  brew uses --installed lima
  brew services stop colima
  colima delete --force
  brew uninstall colima
  # lima が自動削除されない場合は brew uninstall lima
  ```
  残骸は 1 つずつ単独で消す。
  ```bash
  rm -rf ~/.colima
  rm -rf ~/.lima
  rm -f ~/Library/LaunchAgents/homebrew.mxcl.colima.plist
  ```

---

## 5. エディタ・ブラウザ

- **Zed `external_agents`**（`~/Library/Application Support/Zed/external_agents`）。ACP 系エージェントを抱える他のエディタも同様
  - **必ず事前に `pgrep -fl "Zed/external_agents"` で稼働中プロセスを確認する**。現在稼働中のエージェント（例: `antigravity-acp`, `claude-acp`, `kilo`, `opencode`, `opencode-v2`）を消すと実行中セッションが壊れるため、稼働中は保護し、未使用のディレクトリ（`gemini`, `claude-code-acp`, `claude-agent-acp`, `registry/npx` 等）だけを安全に削除する。
- **VS Code**（`~/Library/Application Support/Code`）
  - `CachedExtensionVSIXs`: 拡張インストーラーの残骸（安全に削除可）。
  - `WebStorage`: Webview 系拡張のキャッシュ（設定・拡張本体 `User/` は残るが、Webview 拡張内のローカル状態やサインインがリセットされる場合がある点を Cons として伝える）。
- **複数ブラウザの共存**（Chrome Canary / Edge / Brave / Firefox Developer Edition 等）
  - リポジトリのビルドターゲット（`edge-mv3`, `firefox-mv3` 等）やユーザーの説明を確認し、**クロスブラウザテスト用途で使われているブラウザは安易に削除しない**。
  - `~/Library/Application Support/Google/GoogleUpdater` が肥大化している場合があるが、Chrome 系が稼働中なら自動修復されることがある。

---

## 6. Xcode・iOS・Docker・メール・ゴミ箱

| 対象 | Tier | 確認・対処・注意点 |
|---|---:|---|
| `~/Library/Developer/Xcode/DerivedData` | 1 | ビルド成果物とインデックス。Xcode を閉じてから中身を削除。次回ビルドとインデックス作成が遅くなる。 |
| `~/Library/Developer/Xcode/iOS DeviceSupport` | 1 | 接続した実機の OS ごとのシンボル。古い OS バージョンのフォルダだけ消す（再接続時に再生成）。 |
| `~/Library/Developer/CoreSimulator` | 1/2 | `xcrun simctl delete unavailable` で、今の Xcode で使えないシミュレータを消す（Tier 1）。個別のシミュレータのデータは Tier 2。`xcrun simctl runtime list` で古いランタイムを確認し、`xcrun simctl runtime delete <id>`。 |
| `~/Library/Developer/Xcode/Archives` | 2 | 配布したビルドの dSYM を含む。クラッシュ解析で必要になることがあるので、古いものだけを相談のうえ消す。 |
| `~/Library/Application Support/MobileSync/Backup` | 2 | iPhone／iPad のローカルバックアップ。**iCloud バックアップの有無を確認してから**、Finder（デバイス → バックアップを管理）で消すのが安全。直接消すなら `trash`。 |
| Docker Desktop（`~/Library/Containers/com.docker.docker`） | 1/2 | まず `docker system df` で内訳を見る。`docker builder prune` と `docker image prune` が Tier 1。`docker system prune -a --volumes` はボリュームのデータも消すので Tier 2。仮想ディスクは prune 後もすぐには縮まないことがある。 |
| OrbStack（`~/.orbstack`） | 1/2 | Docker と同じく `docker system df` → prune。Linux マシンは `orb list` で確認し、使っていないものを `orb delete`。 |
| `~/Library/Mail`、`~/Library/Messages/Attachments` | 2 | ファイルを直接消さない。メール本体はサーバ側の設定、メッセージは「設定 → メッセージを残す期間」や「システム設定 → 一般 → ストレージ」から整理してもらう。 |
| `~/.Trash` | 1 | すでにゴミ箱にある分。中身は**ユーザーが自分で入れたもの**なので、サイズを伝えて「Finder でゴミ箱を空にしてよいか」を聞く。ターミナルに Full Disk Access がないとサイズを測れない。 |
| `~/.rustup/toolchains` | 2 | `rustup toolchain list` で確認し、使っていない nightly や古い版を `rustup toolchain uninstall <name>`。各リポジトリの `rust-toolchain.toml` を先に確認する。 |
| `~/.cargo/registry`、`~/go/pkg/mod`、`~/.gradle/caches`、`~/.m2/repository` | 1 | ダウンロード済みの依存。消すと次回ビルドで再取得になる。`go clean -modcache`、Gradle／Maven はディレクトリを削除。 |

---

## 7. 再発防止の習慣

- **月 1 回のスキャナ実行**
  - `scan_disk.sh` を実行すると、前回スナップショットからの増減と前回の掃除記録が出る。同じ場所が毎回太るなら、その場所に合わせた対策を入れる。
- **Rust `target/` の重複防止**
  - 複数プロジェクトや worktree を扱う場合、必要に応じて `CARGO_TARGET_DIR` の共有や作業完了後の `cargo clean` を検討する。
- **重い固定データの退避**
  - 数 GB 超のローカルモデルや完了済み VM・動画素材は、Google Drive 同期よりも外付け SSD への退避が相性がよい。
