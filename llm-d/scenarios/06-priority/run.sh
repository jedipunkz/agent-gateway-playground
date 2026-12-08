#!/usr/bin/env bash
# 06: batch 用 tenant が大量に投げている最中に、interactive 用 tenant のリクエストが待たされるかを確かめる。
# flow control なし (config.yaml) と、objective で priority を付けた flow control あり (config-flowcontrol.yaml) を比べる。
source "$(dirname "$0")/../lib.sh"

# flood <phase>: tenant team-batch が objective=batch で 60 並列に送り、0.5 秒後に
# tenant team-chat が objective=interactive で 5 回送る。それぞれの latency をファイルに残す
flood() {
  local i
  for i in $(seq 60); do
    req "$1-batch-$i" "batch job $i: $(openssl rand -hex 8)" 50 \
      -H 'x-llm-d-inference-objective: batch' -H 'x-llm-d-inference-fairness-id: team-batch' >"$OUT/$1-batch-$i" &
  done
  sleep 0.5
  for i in $(seq 5); do
    req "$1-chat-$i" "chat $i: $(openssl rand -hex 8)" 50 \
      -H 'x-llm-d-inference-objective: interactive' -H 'x-llm-d-inference-fairness-id: team-chat' >"$OUT/$1-chat-$i" &
  done
  wait
  cat "$OUT/$1"-batch-* >"$OUT/$1-batch"
  cat "$OUT/$1"-chat-* >"$OUT/$1-chat"
}

step "compose 起動 (sim は max-num-seqs=5 の 3 台。同時に 15 件まで処理できる)"
up

step "flow control なし (config.yaml)"
flood plain
echo "team-batch: $(latency "$OUT/plain-batch")"
echo "team-chat : $(latency "$OUT/plain-chat")"

step "flow control あり (config-flowcontrol.yaml、interactive=100 / batch=0)"
epp_config config-flowcontrol.yaml
flood fc
echo "team-batch: $(latency "$OUT/fc-batch")"
echo "team-chat : $(latency "$OUT/fc-chat")"

step "EPP の queue で待った時間 (tenant / priority ごと)"
curl -s http://127.0.0.1:9090/metrics | grep -E '^llm_d_epp_flow_control_request_queue_duration_seconds_(sum|count)' |
  sed -E 's/^llm_d_epp_flow_control_request_queue_duration_seconds_([a-z]+)\{fairness_id="([^"]+)".*priority="([^"]+)".*\} (.*)/\2 \3 \1 \4/' |
  awk '{k=$1" priority="$2; v[k","$3]=$4; keys[k]=1} END {for (k in keys) printf "%-10s %d 件  平均 %.2fs\n", k, v[k",count"], v[k",sum"]/v[k",count"]}' | sort
