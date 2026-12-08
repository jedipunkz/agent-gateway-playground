#!/usr/bin/env bash
# 01: Envoy -> EPP -> inference-sim x3 の経路を通し、EPP が振り分け先を選んでいることを確かめる
source "$(dirname "$0")/../lib.sh"

step "compose 起動 (envoy, epp, sim-0..2)"
up
docker compose ps --format '{{.Service}}\t{{.State}}'

step "EPP が endpoints.yaml から読んだ endpoint"
curl -s http://127.0.0.1:9090/metrics | grep -E '^llm_d_epp_per_endpoint_queue_size' | sed -E 's/.*model_server_endpoint="([^"]+)".*/\1/'

step "内容の違う 6 リクエスト (id status 秒)"
for i in 1 2 3 4 5 6; do req "q$i" "question $i: $(openssl rand -hex 8)"; done

step "Envoy の access log (id status upstream duration_ms)。upstream が EPP の選んだ宛先"
routes

step "振り分け先ごとの件数"
per_upstream
