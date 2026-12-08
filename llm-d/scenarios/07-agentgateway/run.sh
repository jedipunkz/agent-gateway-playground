#!/usr/bin/env bash
# 07: client -> agentgateway -> llm-d (Envoy + EPP) -> sim の経路で、シナリオ 06 と同じ負荷をかける。
# client は llm-d の header を知らず、API key だけで tenant と priority が決まることを確かめる。
source "$(dirname "$0")/../lib.sh"

AGW=$LLMD/../bin/agentgateway
[ -x "$AGW" ] || { echo "bin/agentgateway がありません。先に ./scripts/setup.sh を実行してください" >&2; exit 1; }

# 鍵類は毎回生成する。設定ファイルには環境変数名だけを書く
export SESSION_KEY=${SESSION_KEY:-$(openssl rand -hex 32)}
export CHAT_KEY=${CHAT_KEY:-$(openssl rand -hex 16)}
export BATCH_KEY=${BATCH_KEY:-$(openssl rand -hex 16)}

AGW_LOG=$LLMD/.work/agentgateway.log
"$AGW" -f scenarios/07-agentgateway/config.yaml >"$AGW_LOG" 2>&1 &
AGW_PID=$!
trap 'kill $AGW_PID 2>/dev/null; wait $AGW_PID 2>/dev/null; cleanup' EXIT
for _ in $(seq 50); do
  curl -sf -o /dev/null http://127.0.0.1:15021/healthz/ready && break
  sleep 0.1
done

# gw <id> <key> <content>: agentgateway (:4000) に送り、"<id> <status> <秒>" を表示する
gw() {
  curl -s -o /dev/null -w "$1 %{http_code} %{time_total}\n" http://127.0.0.1:4000/v1/chat/completions \
    -H "Authorization: Bearer $2" -H 'Content-Type: application/json' -H "x-req-id: $1" \
    -d "$(jq -nc --arg m "$MODEL" --arg c "$3" '{model:$m,max_tokens:50,messages:[{role:"user",content:$c}]}')"
}

step "compose 起動 (EPP は config-flowcontrol.yaml) と agentgateway (127.0.0.1:4000) 起動"
export EPP_CONFIG=config-flowcontrol.yaml
up

step "API key なし"
gw nokey "" hello

step "team-batch の key で、header で interactive と別 tenant を名乗る"
curl -s -o /dev/null -w "spoof %{http_code}\n" http://127.0.0.1:4000/v1/chat/completions \
  -H "Authorization: Bearer $BATCH_KEY" -H 'Content-Type: application/json' \
  -H 'x-llm-d-inference-objective: interactive' -H 'x-llm-d-inference-fairness-id: spoofed' \
  -d "$(jq -nc --arg m "$MODEL" '{model:$m,max_tokens:5,messages:[{role:"user",content:"spoof"}]}')"
curl -s http://127.0.0.1:9090/metrics | grep -E '^llm_d_epp_flow_control_request_queue_duration_seconds_count' |
  sed -E 's/.*fairness_id="([^"]+)".*priority="([^"]+)".*\} (.*)/EPP に届いた値: fairness_id=\1 priority=\2 count=\3/'

step "team-batch の key で 60 並列、0.5 秒後に team-chat の key で 5 回"
# 引数なしの wait は agentgateway まで待ってしまうため、リクエストの PID だけを待つ
pids=()
for i in $(seq 60); do
  gw "agw-batch-$i" "$BATCH_KEY" "batch job $i: $(openssl rand -hex 8)" >"$OUT/agw-batch-$i" &
  pids+=($!)
done
sleep 0.5
for i in $(seq 5); do
  gw "agw-chat-$i" "$CHAT_KEY" "chat $i: $(openssl rand -hex 8)" >"$OUT/agw-chat-$i" &
  pids+=($!)
done
wait "${pids[@]}"
cat "$OUT"/agw-batch-* >"$OUT/agw-batch"
cat "$OUT"/agw-chat-* >"$OUT/agw-chat"
echo "team-batch: $(latency "$OUT/agw-batch")"
echo "team-chat : $(latency "$OUT/agw-chat")"

step "EPP が header から受け取った tenant (fairness_id)"
curl -s http://127.0.0.1:9090/metrics | grep -E '^llm_d_epp_fairness_id_resolved_total' |
  sed -E 's/.*fairness_id="([^"]+)".*source="([^"]+)".*\} (.*)/fairness_id=\1 source=\2 count=\3/'

step "EPP の queue で待った時間 (tenant / priority ごと)"
curl -s http://127.0.0.1:9090/metrics | grep -E '^llm_d_epp_flow_control_request_queue_duration_seconds_(sum|count)' |
  sed -E 's/^llm_d_epp_flow_control_request_queue_duration_seconds_([a-z]+)\{fairness_id="([^"]+)".*priority="([^"]+)".*\} (.*)/\2 \3 \1 \4/' |
  awk '{k=$1" priority="$2; v[k","$3]=$4; keys[k]=1} END {for (k in keys) printf "%-10s %d 件  平均 %.2fs\n", k, v[k",count"], v[k",sum"]/v[k",count"]}' | sort

step "agentgateway の access log (最後の 1 件。転送先は llm-d の Envoy)"
grep 'protocol=llm' "$AGW_LOG" | tail -1 | grep -oE '(endpoint|http.status|gen_ai.usage.input_tokens|gen_ai.usage.output_tokens|duration)=[^ ]+' | paste -sd' '
