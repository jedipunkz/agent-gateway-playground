#!/usr/bin/env bash
# 04: 01-03 を 1 つの gateway にまとめ、client -> planner -> worker -> MCP / LLM を 1 本の trace で見る
source "$(dirname "$0")/../lib.sh"

bg traceview "$BIN/traceview" -attrs a2a.method,gen_ai.tool.name,gen_ai.operation.name,gen_ai.usage.input_tokens,gen_ai.usage.output_tokens
TRACEVIEW=${PIDS[-1]}
gateway scenarios/04-unified/config.yaml
bg fakellm "$BIN/fakellm"
bg docs "$BIN/mcpserver" -name docs -addr 127.0.0.1:9201
bg ops "$BIN/mcpserver" -name ops -addr 127.0.0.1:9202

export OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318
bg worker "$BIN/agent" -name worker -addr 127.0.0.1:9301 \
  -mcp http://127.0.0.1:3001/mcp -token "$("$BIN/jwt" mint -sub worker -role viewer)" \
  -llm http://127.0.0.1:4000 -llm-key "$TEAM_A_KEY"
bg planner "$BIN/agent" -name planner -addr 127.0.0.1:9302 -peer http://127.0.0.1:3000/worker
sleep 1

step "client -> planner -> worker -> (MCP, LLM)"
"$BIN/agent" -name client -send http://127.0.0.1:3000/planner "checkout"

# span の batch export (既定 5 秒) と gateway の flush を待ってから表示する
sleep 6
kill -INT "$TRACEVIEW"
sleep 1
step "trace"
cat "$LOGS/traceview.log"
