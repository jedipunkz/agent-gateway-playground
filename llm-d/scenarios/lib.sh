# llm-d の各シナリオの run.sh から source する共通処理。
# compose を起動し、終了時に止める。
set -euo pipefail

LLMD=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$LLMD"

export MODEL=${MODEL:-Qwen/Qwen3-0.6B}
OUT=$LLMD/.work/out # 並列リクエストの結果置き場
mkdir -p "$OUT"
find "$OUT" -type f -delete

cleanup() { docker compose down --timeout 2 >/dev/null 2>&1 || true; }
trap cleanup EXIT

# wait_epp: EPP が ext_proc を listen し、Envoy から healthy に見えるまで待つ。
# EPP は設定エラーだと起動直後に終了するため、container の状態も見る
wait_epp() {
  for _ in $(seq 100); do
    if [ "$(docker compose ps -a epp --format '{{.State}}')" = exited ]; then
      docker compose logs --no-log-prefix epp | grep -m1 '"ERROR"' >&2 || true
      echo "EPP exited, see: docker compose -f $LLMD/compose.yaml logs epp" >&2
      exit 1
    fi
    if docker compose logs --no-log-prefix epp 2>/dev/null | grep -q '"gRPC server listening","service.name":"llm-d-epp","name":"ext-proc"' &&
      curl -s http://127.0.0.1:19000/clusters 2>/dev/null | grep -q 'ext_proc::.*health_flags::healthy'; then
      return
    fi
    sleep 0.2
  done
  echo "EPP did not become healthy, see: docker compose -f $LLMD/compose.yaml logs epp" >&2
  exit 1
}

# up: compose を起動する。環境変数 (EPP_CONFIG, SIM0_TTFT など) は compose.yaml に渡る
up() {
  docker compose up -d --quiet-pull >/dev/null 2>&1
  wait_epp
}

# epp_config <file>: EPP だけを別の設定ファイルで作り直す (prefix の履歴などもリセットされる)
epp_config() {
  EPP_CONFIG=$1 docker compose up -d --force-recreate epp >/dev/null 2>&1
  wait_epp
}

# req <id> <content> [max_tokens] [curl options...]:
# chat completion を 1 回送り、"<id> <status> <秒>" を表示する。id は Envoy の access log と突き合わせる用
req() {
  local id=$1 content=$2 max=${3:-20}
  shift 3 2>/dev/null || shift $#
  curl -s -o /dev/null -w "$id %{http_code} %{time_total}\n" http://127.0.0.1:8081/v1/chat/completions \
    -H 'Content-Type: application/json' -H "x-req-id: $id" "$@" \
    -d "$(jq -nc --arg m "$MODEL" --arg c "$content" --argjson n "$max" \
      '{model:$m,max_tokens:$n,messages:[{role:"user",content:$c}]}')"
}

# routes [id の正規表現]: Envoy の access log から "id status upstream duration_ms" を表示する
routes() {
  sleep 0.5 # Envoy の access log は 200ms 間隔で flush される (compose.yaml)
  docker compose logs --no-log-prefix envoy 2>/dev/null | grep '^access ' |
    sed -E 's/172\.30\.89\.10:8000/sim-0/; s/172\.30\.89\.11:8000/sim-1/; s/172\.30\.89\.12:8000/sim-2/' |
    sed -E 's/^access id=([^ ]+) status=([^ ]+) upstream=([^ ]+) duration_ms=([^ ]+)/\1 \2 \3 \4/' |
    awk -v re="${1:-.}" '$1 ~ re'
}

# per_upstream [id の正規表現]: 振り分け先ごとの件数と平均 duration_ms
per_upstream() {
  routes "${1:-.}" | awk '{n[$3]++; d[$3]+=$4} END {for (u in n) printf "%-6s %3d 件  平均 %5d ms\n", u, n[u], d[u]/n[u]}' | sort
}

# latency <file>: req の出力ファイルから件数・平均・最大の秒数を出す
latency() {
  awk '{n++; s+=$3; if ($3>m) m=$3; if ($2!=200) e++} END {printf "%d 件  平均 %.2fs  最大 %.2fs  非200 %d 件\n", n, s/n, m, e}' "$1"
}

step() { printf '\n## %s\n' "$*"; }
