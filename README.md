# claude-remote-bg

`claude remote-control` をバックグラウンド (nohup) で起動・管理するスクリプトです。

## クイックスタート

GitHub から clone して起動するまでのサンプルです。

```bash
git clone https://github.com/toshi0907/claude-remote-bg.git
cd claude-remote-bg
chmod +x claude-remote.sh

# 作業ディレクトリを作成し、指定して起動
mkdir -p "$HOME/projects"

# 初回のみ: 作業ディレクトリを trust する (詳細は「フォルダの trust」を参照)
WORK_DIR="$HOME/projects" ./claude-remote.sh trust
# 確認ダイアログで「Yes」を選び、/exit で終了

WORK_DIR="$HOME/projects" ./claude-remote.sh start

# 状態確認・ログ表示
./claude-remote.sh status
./claude-remote.sh log
```

※ 事前に Claude Code (`claude` コマンド) をインストールし、PATH を通しておいてください。

## フォルダの trust (初回のみ)

Claude Code は、初めて起動するディレクトリで「このフォルダのファイルを信頼するか」を確認するダイアログを表示します。
本スクリプトは `nohup` でバックグラウンド起動するためダイアログに応答できず、trust されていないディレクトリでは `claude remote-control` が起動に失敗します。
そのため、**`WORK_DIR` に指定するディレクトリは、事前に一度対話モードで trust しておいてください。**

```bash
WORK_DIR="$HOME/projects" ./claude-remote.sh trust
# 確認ダイアログで「Yes, I trust this folder」を選択
# Claude Code が起動したら /exit (または Ctrl+C 2回) で終了
```

※ ホームディレクトリ (`$HOME`) の trust は Claude Code に保存されず、そのセッション限りです。`WORK_DIR` の既定値は `$HOME` のため、`trust` / `start` / `restart` ではプロジェクト用ディレクトリを `WORK_DIR` に指定してください (`$HOME` のまま `trust` を実行するとエラーになります)。

trust の状態はディレクトリごとに `~/.claude.json` の `projects["<ディレクトリの絶対パス>"].hasTrustDialogAccepted` に保存されます。
一度 trust すれば次回以降は不要です。`WORK_DIR` を別のディレクトリに変更した場合は、そのディレクトリでも同じ手順を行ってください。

trust されているかは次のコマンドで確認できます (`jq` が必要です)。

```bash
jq --arg d "$HOME/projects" '.projects[$d].hasTrustDialogAccepted' ~/.claude.json
# true なら trust 済み
```

起動に失敗した場合は `./claude-remote.sh log` でログを確認し、trust に関するエラーが出ていないか確認してください。

## 使い方

```bash
export WORK_DIR="$HOME/projects"   # 作業ディレクトリを指定 ($HOME 以外)

./claude-remote.sh trust    # 対話モードで作業ディレクトリを trust
./claude-remote.sh start    # 起動
./claude-remote.sh stop     # 停止
./claude-remote.sh restart  # 再起動
./claude-remote.sh status   # 状態確認
./claude-remote.sh log      # ログ表示 (tail -f)
./claude-remote.sh install-bashrc    # シェル起動時の自動起動を設定
./claude-remote.sh uninstall-bashrc  # 自動起動の設定を削除
```

## シェル起動時の自動起動 (.bashrc)

`~/.bashrc` に、対話シェルを開いたときに `start` を実行する設定を追加できます。
先に作業ディレクトリの trust を済ませ、手動で `start` できることを確認してから設定してください。

```bash
WORK_DIR="$HOME/projects" ./claude-remote.sh install-bashrc    # 設定を追加
./claude-remote.sh uninstall-bashrc                            # 設定を削除
```

- 既に起動中の場合は何もしません。複数のターミナルを同時に開いても、`flock` による排他で二重起動を防ぎます (`flock` が無い環境では排他は行われません)。
- `install-bashrc` を再実行しても設定は重複せず、新しい内容に置き換わります。`WORK_DIR` / `STATE_DIR` の変更時や、このスクリプトを移動したときは再実行してください。
- `STATE_DIR` を変えて手動起動したものは別インスタンスとして扱われます。
- `stop` で停止しても、次にシェルを開くと再び起動します。止めたままにするには `uninstall-bashrc` を実行してください。
- 起動はバックグラウンドで行われ、結果は表示されません。`status` で停止中の場合は、手動で `start` を実行するとエラーを確認できます。

## 環境変数

| 変数 | 説明 | 既定値 |
| --- | --- | --- |
| `WORK_DIR` | claude を起動する作業ディレクトリ | `$HOME` |
| `STATE_DIR` | PID ファイルとログの保存先 | `$HOME/.claude-remote` |
