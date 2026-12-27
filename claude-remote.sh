#!/usr/bin/env bash
# claude remote-control をバックグラウンド(nohup)で起動・管理するスクリプト
# 使い方: ./claude-remote.sh {trust|start|stop|restart|status|log|install-bashrc|uninstall-bashrc}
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

mkdir -p "$STATE_DIR"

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

start() {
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

# 既存の自動起動ブロックを除き、引数のブロック (空なら無し) を末尾に加えて .bashrc を更新する
# (上書きなのでシンボリックリンクと権限は保たれる)
update_bashrc() {
  local content
  if ! content="$(bashrc_without_block)"; then
    echo "エラー: $BASHRC の自動起動ブロックが壊れています。次の行の対応を確認してください: $BASHRC_BEGIN / $BASHRC_END" >&2
    exit 1
  fi
  {
    if [[ -n "$content" ]]; then printf '%s\n' "$content"; fi
    if [[ -n "$1" ]]; then printf '%s\n' "$1"; fi
  } >"$BASHRC"
}

install_bashrc() {
  local claude_path script work state block
  if ! claude_path="$(type -P claude)"; then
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
  script="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/$(basename -- "${BASH_SOURCE[0]}")"
  work="$(CDPATH='' cd -- "$WORK_DIR" && pwd)"
  state="$(CDPATH='' cd -- "$STATE_DIR" && pwd)"
  claude_path="$(CDPATH='' cd -- "$(dirname -- "$claude_path")" && pwd)"

  # .bashrc の後に PATH が設定される環境があるため、claude の場所も PATH に加える
  block="$(
    echo "$BASHRC_BEGIN"
    echo "# claude-remote.sh install-bashrc が生成 (削除: claude-remote.sh uninstall-bashrc)"
    printf 'if [[ $- == *i* && -f %q ]]; then\n' "$script"
    printf '  (PATH="$PATH":%q WORK_DIR=%q STATE_DIR=%q bash %q start </dev/null >/dev/null 2>&1 &)\n' \
      "$claude_path" "$work" "$state" "$script"
    echo "fi"
    echo "$BASHRC_END"
  )"
  update_bashrc "$block"
  echo "$BASHRC に自動起動を設定しました (作業ディレクトリ: $work)"
  echo "次に開くシェルから有効になります。"
}

uninstall_bashrc() {
  if [[ ! -f "$BASHRC" ]] || ! grep -qxF -e "$BASHRC_BEGIN" -e "$BASHRC_END" "$BASHRC"; then
    echo "自動起動は設定されていません"
    return 0
  fi
  update_bashrc ""
  echo "$BASHRC から自動起動の設定を削除しました"
}

case "${1:-}" in
  trust)   trust ;;
  start)   start ;;
  stop)    stop ;;
  restart) stop; start ;;
  status)  status ;;
  log)     tail -n 50 -f "$LOG_FILE" ;;
  install-bashrc)   install_bashrc ;;
  uninstall-bashrc) uninstall_bashrc ;;
  *)
    echo "使い方: $0 {trust|start|stop|restart|status|log|install-bashrc|uninstall-bashrc}" >&2
    exit 1
    ;;
esac
