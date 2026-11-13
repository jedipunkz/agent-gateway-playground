#!/usr/bin/env bash
# 03: fake LLM に API key 認証と token rate limit をかける
source "$(dirname "$0")/../lib.sh"

gateway scenarios/03-llm/config.yaml
bg fakellm "$BIN/fakellm"
sleep 1

chat() {
  curl -s -o "$LOGS/body" -w '%{http_code} ' http://127.0.0.1:4000/v1/chat/completions \
    -H "Authorization: Bearer $1" -H 'Content-Type: application/json' \
    -d '{"model":"fake","messages":[{"role":"user","content":"why is checkout slow today"}]}'
  jq -c '.usage' "$LOGS/body" 2>/dev/null || { cat "$LOGS/body"; echo; }
}

step "key なし"
chat ""
step "team-a を 5 回 (上限 40 token/分)"
for _ in 1 2 3 4 5; do chat "$TEAM_A_KEY"; done
step "team-b (別 bucket)"
chat "$TEAM_B_KEY"

step "token usage metrics"
curl -s http://127.0.0.1:15020/metrics | grep -E '^agentgateway_gen_ai_client_token_usage_sum' | sed -E 's/,(bind|gateway|listener|route|route_rule)="[^"]*"//g'

sleep 1
step "gateway access log"
gwlog 'protocol=(llm|http)'
