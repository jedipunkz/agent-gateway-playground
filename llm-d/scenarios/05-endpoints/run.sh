#!/usr/bin/env bash
# 05: endpoints.yaml を書き換えて replica を増減させる。EPP は再起動せずに読み直すかを確かめる。
# また、endpoints.yaml に残したまま sim を止めたときの挙動を見る。
source "$(dirname "$0")/../lib.sh"

# 書き換え用に epp/ の作業コピーを作り、compose にはそちらを mount させる
export EPP_DIR=$LLMD/.work/epp
mkdir -p "$EPP_DIR"
cp "$LLMD"/epp/*.yaml "$EPP_DIR/"
# filter ごとの候補 endpoint を見るため、EPP を DEBUG ログで起動する
export EPP_LOG_LEVEL=4

# set_endpoints <name...>: 指定した sim だけを並べた endpoints.yaml を atomic に書き換える
set_endpoints() {
  local n
  {
    echo "endpoints:"
    for n in "$@"; do
      echo "  - {name: $n, address: 172.30.89.1${n#sim-}, port: \"8000\"}"
    done
  } >"$EPP_DIR/endpoints.yaml.tmp"
  mv "$EPP_DIR/endpoints.yaml.tmp" "$EPP_DIR/endpoints.yaml"
  sleep 1
}

# burst <phase>: 内容の違うリクエストを 6 回送る
burst() {
  local i
  for i in 1 2 3 4 5 6; do req "$1-$i" "$1 request $i: $(openssl rand -hex 8)" 10 >/dev/null; done
}

step "compose 起動 (endpoints は sim-0, sim-1, sim-2)"
up
burst three
per_upstream '^three-'

step "endpoints.yaml から sim-2 を外す (EPP は再起動しない)"
set_endpoints sim-0 sim-1
docker compose logs --no-log-prefix epp | grep -o '"body":"endpoints file changed, reloading"' | tail -1
burst two
per_upstream '^two-'

step "sim-2 を戻す"
set_endpoints sim-0 sim-1 sim-2
burst back
per_upstream '^back-'

step "endpoints.yaml に残したまま sim-1 の container を止める"
docker compose stop -t 1 sim-1 >/dev/null 2>&1
sleep 3
burst stopped
routes '^stopped-'

step "EPP の metrics 取得 (sim-1 は失敗し続ける)"
docker compose logs --no-log-prefix --since 5s epp 2>/dev/null | grep '"dispatch failed"' | tail -1 | jq -r .err

step "最後のリクエストで、各 filter を通った後に残った endpoint"
docker compose logs --no-log-prefix --since 3s epp 2>/dev/null | grep '"Completed running filter plugin successfully"' |
  jq -r '"\(.plugin | sub("/.*"; "")): \([.endpoints[].Name] | sort | join(", "))"' | tail -2

step "sim-1 を起動し直す"
docker compose start sim-1 >/dev/null 2>&1
sleep 3
burst restarted
per_upstream '^restarted-'
