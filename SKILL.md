---
name: mac-disk-cleanup
license: Apache-2.0
description: macOS のストレージ空き容量を安全に確保するための診断・整理スキル。最初にディスク全体（df / ホーム / ~/Library / /private/var/folders / 開発リポジトリのビルド成果物 / Xcode・Docker・ローカルモデル等）を実測して本当のボトルネックを特定し、安全に再生成できるゴミ（Tier 1）と利用状況依存の候補（Tier 2）に分類したうえで、稼働中プロセス・Git worktree・常駐サービスを確認してから削除・前後検証・記録まで行う。「ストレージが足りない」「空き容量を増やしたい」「ディスクを掃除したい」「ディスクがいっぱいと警告が出た」「キャッシュやビルド成果物（target / node_modules / DerivedData）を消したい」「Docker Desktop・OrbStack や Ollama・LM Studio のモデルが容量を食っている」「iCloud・Google Drive・外付け SSD に逃がせば空くか知りたい」「~/Documents や ~/Downloads を整理して容量を空けたい」といった依頼では、特定フォルダ名しか挙がっていなくても必ずこのスキルを使うこと。CPU やメモリ起因の「Mac が重い」だけの相談で、容量に触れていない場合は対象外。
---

# mac-disk-cleanup

macOS で空き容量を安全に確保するための、診断 → 分類 → 承認 → 実行 → 検証 → 記録のワークフロー。

## 基本思想

- **思い込みで動かず、まず全体を測る**
  「`~/Documents` をクラウドへ逃がしたい」という相談でも、個人ファイルは 1〜2 GB で、本当の圧迫要因はキャッシュ・`/private/var/folders`・`~/Library/Application Support`・ビルド成果物（合計 40〜100 GB）にあることが多い。先に実測値を示し、効果の高い方針を合意してから手を動かす。
- **外科的に消す**
  プロジェクトやツールのディレクトリを丸ごと消すのではなく、`target/`・`.venv`・`node_modules`・古い世代のスナップショットなど「再生成できる部分」だけを切り出す。ソースコード、Git 履歴、個人文書、会話 DB、認証情報は、明示的な合意なしに消さない。
- **戻せる消し方を選ぶ**
  再生成できるもの（Tier 1）は公式コマンドか `rm -rf` で消してよい。再取得に手間がかかるもの・判断が利用状況に依存するもの（Tier 2）は、既定で `trash`（ゴミ箱へ移動。macOS 標準の `/usr/bin/trash`）を使い、動作確認後にゴミ箱から消す。ゴミ箱に入れただけでは容量は空かないので、報告ではこの 2 つを区別する。
- **推測ではなくコマンド出力で語る**
  見かけの `du` と APFS の実解放量（`df`）はずれることがある。削除前後の実測値をそのまま報告する。

---

## Phase 0: 読み取り専用の全体診断

ファイル変更は一切せず、このスキルに同梱されたスキャナ `scripts/scan_disk.sh`（この SKILL.md があるディレクトリからの相対パス）を絶対パスで実行する。以下の `<skill-dir>` はこのスキルのディレクトリに置き換える。

```bash
# 全体診断（通常 30〜90 秒。ホームを 1 回だけ走査し、重い走査は並列で回す）
<skill-dir>/scripts/scan_disk.sh
# ビルド成果物の探索を省く場合
<skill-dir>/scripts/scan_disk.sh --quick
# 開発ディレクトリが既定（~/Playground ~/src ~/dev ~/code ~/Projects ~/Developer ~/work ~/repos ~/ghq）以外にある場合。
# 「:」の後ろの ~ はシェルが展開しないので $HOME で書く
<skill-dir>/scripts/scan_disk.sh --roots "$HOME/work:$HOME/oss"
# ユーザーが特定フォルダに範囲を絞った場合は、全体走査を省いて df と成果物表だけ出す（数秒）
<skill-dir>/scripts/scan_disk.sh --only-roots --roots "$HOME/Playground/foo"
```

ユーザーが「このフォルダだけ」と範囲を絞ったときに全体走査を回すと、1 分近く待たせたうえに範囲外の話で報告が膨らむ。範囲指定があれば `--only-roots` を使う。

スキャナが出すもの:

- `df` と `diskutil` の Container Free（Finder の「利用可能」は purgeable 込みなので数 GB ずれる）
- ホーム・`~/Library`・Application Support・Caches・`~/.cache`・`~/.local/share` の上位
- `/private/var/folders` の 1 GB 超の項目
- **Well-known Heavy Spots**: Xcode DerivedData／CoreSimulator、iOS バックアップ、`~/.Trash`、Docker/OrbStack/Colima、Ollama/LM Studio、Claude Desktop VM、Mail/Messages 添付、mise/rustup/cargo/go/npm/bun/uv のキャッシュなど
- **Regenerable Build Artifacts**: 開発ディレクトリ配下の `target/`・`node_modules`・`.venv`・`.next`・`dist`・`build` 等を、サイズ・種別・`.gitignore` 対象か（IGNORED）・linked worktree か・最終更新日付きで一覧
- **Unaccounted Usage**: df 使用量から実測分を引いた残り。大きければ権限外のディレクトリ（`~/.Trash` 等。Full Disk Access がないと測れない）や APFS クローン共有を疑う
- **Change Since Previous Scan**: 前回のスキャンから 500 MB 以上増減した場所と、前回の掃除記録

スナップショットは `~/.local/state/mac-disk-cleanup/` に最新 12 件だけ残る。保存したくない場合は `--no-save` を付ける。

結果を見て、**上位 3〜5 個の肥大ディレクトリだけ**をさらに 1〜2 階層掘る。すべてを掘ると時間を浪費する。

### ユーザーへの初回報告

- 現在の容量（総容量・使用量・空き・使用率）
- ユーザーが言及したフォルダの実サイズと、上位ボトルネックとの対比（言及先が小さいなら率直に言う）
- 前回スキャンからの増加箇所（あれば。「何が太ったか」は再発防止の材料になる）
- 次に提案する **Tier 1 / Tier 2 の候補一覧と、概算の回収見込み**

---

## Phase 1: 分類と削除前の安全チェック

具体的な対象パスとコマンドは [references/targets-macos.md](references/targets-macos.md) を参照する。候補は 2 段階に分ける。

- **Tier 1（再生成できる）**: パッケージ・コンパイラのキャッシュ、古い一時ディレクトリ、`.gitignore` 対象のビルド成果物（スキャナで IGNORED=yes のもの）、Xcode DerivedData など。個人データや作業履歴を失わずに回収できるので、最初に提案・実施する。
- **Tier 2（利用状況に依存する）**: VM イメージ、ローカル LLM・モデル、AI ツールの DB・インデックス、古い世代のスナップショット、エディタの拡張ストレージ、使っていないブラウザ、iOS バックアップ、空撮壁紙、旧ツールチェーンなど。消すと再取得や再設定のコストがかかる。

スキャナで IGNORED=NO と出た成果物は、Git で追跡されているか `.gitignore` 漏れなので、Tier 1 に入れず中身を確認する。

### 削除リストを確定する前の安全確認

1. **稼働中プロセス（`pgrep -fl <名前>`）**
   実行中のツールのバイナリやキャッシュを消すと、そのプロセスや、このエージェントセッション自身が落ちる。エディタやエージェント系ツールのディレクトリは、稼働中のものを保護対象に分け、使っていないものだけを提案する。
2. **常駐サービス（`brew services list` / `launchctl list`）**
   LaunchAgent で動くサービスのデータを直接消すと、launchd がすぐ再起動して作り直す。サービス停止 → データ削除 → アンインストール → 孤立した依存の確認 → plist 削除、の順に組む。
3. **Git と worktree（`git worktree list`、`git status --ignored -s`）**
   linked worktree には作業中のブランチが残っていることが多い。worktree 自体は消さず、`cargo clean --manifest-path ...` のように成果物だけを掃除する。
4. **最終更新日と部分削除の余地（`ls -lhT`、`du -h -d 1`）**
   最終更新日は「使っているツールか」の判断材料になる。使っているツールなら、丸ごとではなく「DB・認証・設定は残して、インデックス・スナップショット・ログだけ消す」部分削除案を用意する。
5. **APFS クローン・purgeable の注記**
   `com.google.Chrome.code_sign_clone` のように APFS の Copy-on-Write クローンを共有している領域は、`du` で 20 GB と出ても実際に空くのは数百 MB〜数 GB ということがある。期待値を誤らせないよう事前に伝える。
6. **機密ファイルに気づいたとき**
   平文の API キーやパスワードのエクスポートらしいファイルを見つけたら、中身は絶対に出力せず、「クラウド移行や共有の前に確認・退避すべき機密ファイルがある」とだけ伝える。

---

## Phase 2: Tier 1 の承認・実行・検証

1. Tier 1 の一覧と概算回収量を示し、着手してよいか確認する。
2. 承認後、**実行直前の `df -h /System/Volumes/Data`** を記録する。
3. 各ツールの公式コマンド（`npm cache clean --force`、`bun pm cache rm`、`uv cache prune --force`、`brew cleanup -s --prune=all`、`cargo clean --manifest-path ...`）を優先し、公式コマンドで消えない残骸だけを明示パスで消す。
   - `rm -rf` は **1 コマンドにつき 1 つ、絶対パスで単独実行する**。`;` や `&&` でつなぐと、権限設定で全体が拒否されたり、途中の失敗が埋もれたりする。
   - PATH が通っていないツール（mise 経由など）はフルパスを確認する。
   - `.venv` を消した**あと**に `uv cache prune --force` を実行すると、参照の外れたキャッシュまで回収できる。
4. 実行後に `df -h /System/Volumes/Data`、対象ディレクトリの `du -sh`、`git worktree list` で検証し、前後比較表（対象・変化・`df` の差分）を報告する。

---

## Phase 3: Tier 2 の対話による仕分けと実行

Tier 2 はユーザーの使い方次第なので、推測で決めない。

1. **番号付きの一覧を提示する**
   各項目について、パス・サイズ・最終更新日・消したときの影響（Cons）・部分削除の選択肢を簡潔に並べる。
2. **AskUserQuestion で選んでもらう**
   使えるなら `multiSelect: true` で「削除する項目」を選んでもらう（1 問 4 択までなので、項目が多ければ領域ごとに分ける）。部分削除の選択肢がある項目は、「全削除 / 部分削除 / 残す」の単一選択で個別に聞く。ツールがない環境では、番号でまとめて答えてもらう。
3. **実行直前に再確認する**
   対話の間に別プロセスが容量を使ったり、新しいプロセスが起動していることがある。実行直前にもう一度 `df -h /System/Volumes/Data` と `pgrep` を実行し、基準値と保護対象を更新する。
4. **実行は `trash` を既定にする**
   `trash <絶対パス>` でゴミ箱へ移す（大量にあるときは `trash -v`）。サービス停止やアンインストールの手順がある項目は、手順どおりに公式コマンドで消す。ゴミ箱へ移した分はまだ容量が空いていないので、関連アプリが正常に動くことを確かめたあと、ユーザーの了承を得て `~/.Trash/<項目名>` を単独の `rm -rf` で消すか、Finder でゴミ箱を空にしてもらう。ゴミ箱全体を勝手に空にしない（ユーザーが前から入れていたものがある）。

---

## Phase 4: 完了検証・記録・再発防止

1. **検証**
   - `df -h /System/Volumes/Data` で、初回の基準値・Tier 1 後・Tier 2 後を比べる。
   - 保護対象（最新のスナップショット、会話 DB、worktree、残すと決めたツール）が残っていることを確認する。
   - 完全に削除したツールが `which <cmd>` や `brew services list` から消えていることを確認する。
2. **正直に報告する**
   キャッシュが参照中で減らなかった、作業中に別プロセスで容量が変わった、ゴミ箱に入れただけでまだ空いていない、といった事実を隠さない。保護のために残したディレクトリは、理由とサイズを書く。
3. **掃除の記録を追記する**
   `~/.local/state/mac-disk-cleanup/cleanup-log.md` の末尾に、次の形で追記する（ファイルがなければ作る）。次回のスキャナがこの最後の記録を表示し、同じ場所が再び太っていれば再発防止策を提案する材料になる。

   ```markdown
   ## YYYY-MM-DD
   - df: 空き 12G → 58G（使用率 95% → 74%）
   - 削除: ~/Playground/foo/target 7.8G（cargo clean）, ~/Library/Caches/Mozilla.sccache 6.5G（rm）
   - ゴミ箱へ: ~/.lmstudio/models 9.1G（未解放 / 解放済み）
   - 残した: ~/.local/share/kilo（稼働中）
   ```
4. **フォローアップ（必要なものだけ）**
   - 空撮壁紙を消した場合は「システム設定 → 壁紙」を静止画か単色に変えないと再ダウンロードされることを案内する。
   - 再発防止策は、実際に太っていた場所に合わせて 1〜3 個だけ示す（例: `CARGO_TARGET_DIR` の共有、モデルやアーカイブの外付け SSD 退避、月 1 回のスキャナ実行）。
