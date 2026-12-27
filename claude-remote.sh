#!/usr/bin/env bash
# claude remote-control をバックグラウンド(nohup または systemd ユーザーサービス)で起動・管理するスクリプト
# 使い方: ./claude-remote.sh {trust|start|stop|restart|status|log|install-systemd|uninstall-systemd|uninstall-bashrc}
#
# 環境変数で上書き可能:
#   WORK_DIR  claude を起動する作業ディレクトリ (既定: $HOME)
#   STATE_DIR PIDファイルとログの保存先 (既定: $HOME/.claude-remote)

set -euo pipefail

WORK_DIR="${WORK_DIR:-$HOME}"
STATE_DIR="${STATE_DIR:-$HOME/.claude-remote}"
PID_FILE="$STATE_DIR/claude-remote.pid"
LOG_FILE="$STATE_DIR/claude-remote.log"
LOCK_FILE="$STATE_DIR/claude-remote.lock"

BASHRC="$HOME/.bashrc"
BASHRC_BEGIN="# >>> claude-remote-bg >>>"
BASHRC_END="# <<< claude-remote-bg <<<"

UNIT_NAME="claude-remote.service"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
UNIT_FILE="$UNIT_DIR/$UNIT_NAME"

mkdir -p "$STATE_DIR"

# systemd ユーザーサービスとして登録済みか (登録済みなら start/stop 等は systemctl に委譲する)
unit_installed() {
  [[ -f "$UNIT_FILE" ]]
}

# cron や su 経由など XDG_RUNTIME_DIR が未設定のシェルでもユーザーマネージャーに接続できるようにする
user_systemctl() {
  XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" systemctl --user "$@"
}

require_user_systemd() {
  if ! command -v systemctl >/dev/null 2>&1 || ! user_systemctl show-environment >/dev/null 2>&1; then
    echo "エラー: systemd のユーザーマネージャーに接続できません (systemctl --user が使えません)。" >&2
    echo "systemd が有効な環境で、対象ユーザーとして直接ログインして実行してください。" >&2
    exit 1
  fi
}

is_running() {
  [[ -f "$PID_FILE" ]] || return 1
  local pid args
  pid="$(cat "$PID_FILE")"
  kill -0 "$pid" 2>/dev/null || return 1
  # OS 再起動後などに、同じ PID が無関係なプロセスに再利用されている場合を除外する
  # (ps が無い・-p 非対応で確認できない場合は、二重起動を避けるため起動中とみなす)
  args="$(ps -o args= -p "$pid" 2>/dev/null)" || return 0
  [[ "$args" == *claude* ]]
}

start_unit() {
  require_user_systemd
  if user_systemctl is-active --quiet "$UNIT_NAME"; then
    echo "既に起動中です (systemd: $UNIT_NAME)"
    return 0
  fi
  # 失敗を繰り返して起動回数の上限に達していても、手動の起動は受け付ける
  user_systemctl reset-failed "$UNIT_NAME" 2>/dev/null || true
  user_systemctl start "$UNIT_NAME"
  sleep 2
  if user_systemctl is-active --quiet "$UNIT_NAME"; then
    echo "起動しました (systemd: $UNIT_NAME)"
  else
    echo "起動に失敗しました。ログを確認してください: $0 log" >&2
    exit 1
  fi
}

start() {
  if unit_installed; then
    start_unit
    return
  fi
  # 複数のシェルから同時に実行されても二重起動しないよう、確認から起動までを排他する
  if command -v flock >/dev/null 2>&1; then
    exec 9>"$LOCK_FILE"
    if ! flock -w 30 9; then
      echo "エラー: 別の起動処理が完了しないため中断しました: $LOCK_FILE" >&2
      exit 1
    fi
  fi
  if is_running; then
    echo "既に起動中です (PID: $(cat "$PID_FILE"))"
    return 0
  fi
  if ! command -v claude >/dev/null 2>&1; then
    echo "エラー: claude コマンドが見つかりません。Claude Code をインストールしてPATHを通してください。" >&2
    exit 1
  fi
  cd "$WORK_DIR"
  nohup claude remote-control </dev/null >>"$LOG_FILE" 2>&1 9>&- &  # ロックを引き継がない
  echo $! >"$PID_FILE"
  sleep 2
  if is_running; then
    echo "起動しました (PID: $(cat "$PID_FILE"))"
    echo "ログ: $LOG_FILE"
  else
    echo "起動に失敗しました。ログを確認してください: $LOG_FILE" >&2
    rm -f "$PID_FILE"
    exit 1
  fi
}

trust() {
  if ! command -v claude >/dev/null 2>&1; then
    echo "エラー: claude コマンドが見つかりません。Claude Code をインストールしてPATHを通してください。" >&2
    exit 1
  fi
  if [[ ! -d "$WORK_DIR" ]]; then
    echo "エラー: 作業ディレクトリが存在しません: $WORK_DIR" >&2
    exit 1
  fi
  # Claude Code はホームディレクトリの trust を保存しない (そのセッション限り)
  if [[ "$WORK_DIR" -ef "$HOME" ]]; then
    echo "エラー: ホームディレクトリの trust は保存されません。WORK_DIR にプロジェクト用ディレクトリを指定してください。" >&2
    exit 1
  fi
  echo "作業ディレクトリを trust します: $WORK_DIR"
  echo "確認ダイアログで「Yes, I trust this folder」を選択し、Claude Code が起動したら /exit (または Ctrl+C 2回) で終了してください。"
  cd "$WORK_DIR"
  exec claude
}

stop() {
  if unit_installed; then
    require_user_systemd
    user_systemctl stop "$UNIT_NAME"
    echo "停止しました (systemd: $UNIT_NAME)"
    return
  fi
  stop_nohup
}

stop_nohup() {
  if ! is_running; then
    echo "起動していません"
    rm -f "$PID_FILE"
    return 0
  fi
  local pid
  pid="$(cat "$PID_FILE")"
  kill "$pid"
  for _ in $(seq 1 10); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
  done
  if kill -0 "$pid" 2>/dev/null; then
    kill -9 "$pid"
  fi
  rm -f "$PID_FILE"
  echo "停止しました"
}

status() {
  if unit_installed; then
    require_user_systemd
    # 停止中は終了コードが 0 以外になるが、エラーではない
    user_systemctl --no-pager --lines=0 status "$UNIT_NAME" || true
    return
  fi
  if is_running; then
    echo "起動中 (PID: $(cat "$PID_FILE"))"
  else
    echo "停止中"
  fi
}

# .bashrc から自動起動ブロックを除いた内容を出力する
bashrc_without_block() {
  [[ -f "$BASHRC" ]] || return 0
  awk -v b="$BASHRC_BEGIN" -v e="$BASHRC_END" '
    $0 == b { if (skip) exit 1; skip = 1; next }
    $0 == e { if (!skip) exit 1; skip = 0; next }
    !skip
    END { if (skip) exit 1 }
  ' "$BASHRC"
}

# .bashrc に自動起動ブロックがあるか
bashrc_has_block() {
  [[ -f "$BASHRC" ]] && grep -qxF -e "$BASHRC_BEGIN" -e "$BASHRC_END" "$BASHRC"
}

# 以前の install-bashrc が追加した自動起動ブロックを .bashrc から削除する
# (上書きなのでシンボリックリンクと権限は保たれる)
uninstall_bashrc() {
  local content
  if ! bashrc_has_block; then
    echo "$BASHRC に自動起動は設定されていません"
    return 0
  fi
  if ! content="$(bashrc_without_block)"; then
    echo "エラー: $BASHRC の自動起動ブロックが壊れています。次の行の対応を確認してください: $BASHRC_BEGIN / $BASHRC_END" >&2
    exit 1
  fi
  if [[ -n "$content" ]]; then content+=$'\n'; fi
  printf '%s' "$content" >"$BASHRC"
  echo "$BASHRC から自動起動の設定を削除しました"
}

# ユニットファイル内で特別な意味を持つ % をエスケープする
unit_escape() {
  printf '%s' "${1//%/%%}"
}

# ダブルクォートで囲む値用に、\ と " もエスケープする
unit_escape_quoted() {
  unit_escape "$1" | sed 's/[\\"]/\\&/g'
}

install_systemd() {
  local work state
  require_user_systemd
  if ! type -P claude >/dev/null; then
    echo "エラー: claude コマンドが見つかりません。Claude Code をインストールしてPATHを通してください。" >&2
    exit 1
  fi
  if [[ ! -d "$WORK_DIR" ]]; then
    echo "エラー: 作業ディレクトリが存在しません: $WORK_DIR" >&2
    exit 1
  fi
  if [[ "$WORK_DIR" -ef "$HOME" ]]; then
    echo "エラー: ホームディレクトリでは起動できません。WORK_DIR に trust 済みのプロジェクト用ディレクトリを指定してください。" >&2
    exit 1
  fi
  work="$(CDPATH='' cd -- "$WORK_DIR" && pwd)"
  state="$(CDPATH='' cd -- "$STATE_DIR" && pwd)"

  # ブロックが壊れている場合に登録が中途半端にならないよう、登録より先に行う
  if bashrc_has_block; then uninstall_bashrc; fi

  # systemd はシェルの設定を読まないため、現在の PATH を引き継ぐ (claude の検索にも使う)
  mkdir -p "$UNIT_DIR"
  cat >"$UNIT_FILE" <<EOF
# claude-remote.sh install-systemd が生成 (削除: claude-remote.sh uninstall-systemd)
[Unit]
Description=Claude Code remote-control
StartLimitIntervalSec=600
StartLimitBurst=10

[Service]
WorkingDirectory=$(unit_escape "$work")
Environment="PATH=$(unit_escape_quoted "$PATH")"
ExecStart=/usr/bin/env claude remote-control
StandardOutput=append:$(unit_escape "$state/claude-remote.log")
StandardError=inherit
Restart=on-failure
RestartSec=30
KillMode=mixed
TimeoutStopSec=10
SuccessExitStatus=143

[Install]
WantedBy=default.target
EOF
  user_systemctl daemon-reload
  user_systemctl enable "$UNIT_NAME"
  echo "systemd ユーザーサービスを登録しました: $UNIT_FILE (作業ディレクトリ: $work)"

  # ログアウト後も動作を続け、OS 起動時にログイン無しで起動するために必要
  if ! loginctl --no-ask-password enable-linger >/dev/null 2>&1; then
    echo "警告: linger を有効化できませんでした。このままではログイン中しか動作しません。次を実行してください:" >&2
    echo "  sudo loginctl enable-linger $(id -un)" >&2
  fi

  # nohup で起動中のもの、および古い設定で動作中のサービスを止めてから起動し直す
  if is_running; then stop_nohup; fi
  user_systemctl stop "$UNIT_NAME"
  start_unit
}

uninstall_systemd() {
  if ! unit_installed; then
    echo "systemd サービスは登録されていません"
    return 0
  fi
  require_user_systemd
  user_systemctl disable --now "$UNIT_NAME"
  rm -f "$UNIT_FILE"
  user_systemctl daemon-reload
  user_systemctl reset-failed "$UNIT_NAME" 2>/dev/null || true
  echo "systemd サービスを停止し、登録を削除しました"
}

show_log() {
  local file="$LOG_FILE" unit_log
  if unit_installed; then
    # 登録時の STATE_DIR のログを表示する
    unit_log="$(sed -n 's/^StandardOutput=append://p' "$UNIT_FILE")"
    file="${unit_log//%%/%}"
  fi
  tail -n 50 -f "$file"
}

case "${1:-}" in
  trust)   trust ;;
  start)   start ;;
  stop)    stop ;;
  restart) stop; start ;;
  status)  status ;;
  log)     show_log ;;
  install-systemd)   install_systemd ;;
  uninstall-systemd) uninstall_systemd ;;
  uninstall-bashrc)  uninstall_bashrc ;;
  *)
    echo "使い方: $0 {trust|start|stop|restart|status|log|install-systemd|uninstall-systemd|uninstall-bashrc}" >&2
    exit 1
    ;;
esac
