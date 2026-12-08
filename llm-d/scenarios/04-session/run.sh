#!/usr/bin/env bash
# 04: session-affinity-filter で、multi-turn の会話が同じ sim に固定されるかを確かめる。
# 各 turn の内容は毎回まったく違う文字列にし、prefix cache では寄らないようにしている。
source "$(dirname "$0")/../lib.sh"

# turn <id> [token]: 1 turn 送り、response header の x-session-token を表示する
turn() {
  local hdr=()
  [ -n "${2:-}" ] && hdr=(-H "x-session-token: $2")
  curl -s -o /dev/null -D - http://127.0.0.1:8081/v1/chat/completions \
    -H 'Content-Type: application/json' -H "x-req-id: $1" "${hdr[@]}" \
    -d "$(jq -nc --arg m "$MODEL" --arg c "$(openssl rand -hex 32)" '{model:$m,max_tokens:10,messages:[{role:"user",content:$c}]}')" |
    tr -d '\r' | awk -F': ' 'tolower($1)=="x-session-token" {print $2}'
}

step "compose 起動 (EPP は config-session.yaml)"
export EPP_CONFIG=config-session.yaml
# session-affinity-filter は v1.1.0 で Alpha のため、--allow-experimental-plugins が要る
export EPP_ALLOW_EXPERIMENTAL=true
up

step "token を送り返さない 6 turn"
for i in 1 2 3 4 5 6; do turn "nosession-$i" >/dev/null; done
routes '^nosession-'

step "1 turn 目の応答の x-session-token を、2 turn 目以降で送り返す"
token=$(turn session-1)
echo "x-session-token: $token (base64 を戻すと: $(echo "$token" | base64 -d))"
for i in 2 3 4 5 6; do turn "session-$i" "$token" >/dev/null; done
routes '^session-'
