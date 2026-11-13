# 各シナリオの run.sh から source する共通処理。
# プロセスはすべて 127.0.0.1 で起動し、終了時にまとめて止める。
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BIN=$ROOT/bin
LOGS=$ROOT/.logs
mkdir -p "$LOGS"
cd "$ROOT"

# 鍵類は毎回生成する。設定ファイルには環境変数名だけを書く
export SESSION_KEY=${SESSION_KEY:-$(openssl rand -hex 32)}
export TEAM_A_KEY=${TEAM_A_KEY:-$(openssl rand -hex 16)}
export TEAM_B_KEY=${TEAM_B_KEY:-$(openssl rand -hex 16)}
[ -f jwt/key.pem ] || "$BIN/jwt" keygen

PIDS=()
cleanup() { [ ${#PIDS[@]} -gt 0 ] && kill "${PIDS[@]}" 2>/dev/null; wait 2>/dev/null || true; }
trap cleanup EXIT

# bg <name> <cmd...>: バックグラウンドで起動し、ログを .logs/<name>.log に出す
bg() {
  local name=$1
  shift
  "$@" >"$LOGS/$name.log" 2>&1 &
  PIDS+=($!)
}

# gateway <config>: agentgateway を起動し、readiness (:15021) を待つ
gateway() {
  bg gateway "$BIN/agentgateway" -f "$1"
  for _ in $(seq 50); do
    curl -sf -o /dev/null http://127.0.0.1:15021/healthz/ready && return
    sleep 0.1
  done
  echo "gateway did not become ready, see $LOGS/gateway.log" >&2
  exit 1
}

# gwlog <pattern>: gateway のアクセスログから pattern に合う行を、読みやすい部分だけ表示する
gwlog() {
  grep -E "$1" "$LOGS/gateway.log" | grep -v drain |
    sed -E 's/^[^ ]+\s+[a-z]+\s+request //; s/gateway=[^ ]+ listener=[^ ]+ //; s/src.addr=[^ ]+ //; s/http.host=[^ ]+ //; s/http.version=[^ ]+ //; s/mcp.session.id=[^ ]+ //'
}

step() { printf '\n## %s\n' "$*"; }
