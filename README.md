# claude-remote-bg

`claude remote-control` をバックグラウンド (nohup または systemd ユーザーサービス) で起動・管理するスクリプトです。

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
本スクリプトはバックグラウンドで起動するためダイアログに応答できず、trust されていないディレクトリでは `claude remote-control` が起動に失敗します。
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
./claude-remote.sh install-systemd    # systemd サービスとして登録 (自動起動)
./claude-remote.sh uninstall-systemd  # systemd サービスの登録を削除
./claude-remote.sh uninstall-bashrc   # 旧方式 (.bashrc) の自動起動設定を削除
```

## 自動起動 (systemd)

systemd のユーザーサービス (`claude-remote.service`) として登録し、OS 起動時に自動で起動できます。
先に作業ディレクトリの trust を済ませ、手動で `start` できることを確認してから登録してください。

```bash
WORK_DIR="$HOME/projects" ./claude-remote.sh install-systemd    # 登録して起動
./claude-remote.sh uninstall-systemd                            # 停止して登録を削除
```

- `systemctl --user` が使える環境が必要です (systemd 240 以降)。`sudo` は付けずに、対象ユーザーで実行してください。
- ログイン前から起動し、ログアウト後も動作を続けるには linger が必要です。登録時に有効化を試み、権限が無い場合は警告を表示するので、案内される `sudo loginctl enable-linger <ユーザー名>` を実行してください。`uninstall-systemd` では linger は元に戻しません。
- 異常終了した場合は 30 秒後に自動で再起動します (10 分間に 10 回まで)。正常終了した場合や `stop` で停止した場合は再起動しません。
- 登録後は `start` / `stop` / `restart` / `status` / `log` が systemd のサービスを操作します。このとき `WORK_DIR` / `STATE_DIR` の指定は無視され、登録時の値が使われます。
- `stop` で停止しても、次の OS 起動時には再び起動します。止めたままにするには `uninstall-systemd` を実行してください。
- 登録時の `WORK_DIR` / `STATE_DIR` / `PATH` がサービスに保存されます。変更するときは `install-systemd` を再実行してください (サービスは再起動されます)。
- `PATH` 以外のシェルの環境変数は引き継がれません。必要な場合は `systemctl --user edit claude-remote.service` で追加してください。

### .bashrc の自動起動からの移行

以前の `install-bashrc` は廃止しました。`install-systemd` を実行すると、`~/.bashrc` に追加された設定を自動で削除し、`nohup` で起動中のものを停止してからサービスを起動します (接続中のセッションは切断されます)。
`install-bashrc` で `STATE_DIR` を指定していた場合は、同じ値を指定して `install-systemd` を実行してください。
systemd を使わず `.bashrc` の設定だけを削除する場合は `uninstall-bashrc` を実行してください。

## 環境変数

| 変数 | 説明 | 既定値 |
| --- | --- | --- |
| `WORK_DIR` | claude を起動する作業ディレクトリ | `$HOME` |
| `STATE_DIR` | PID ファイルとログの保存先 | `$HOME/.claude-remote` |
