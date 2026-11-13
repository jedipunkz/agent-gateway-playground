#!/usr/bin/env bash
# 01: A2A エージェント 2 体を gateway 経由でつなぐ
source "$(dirname "$0")/../lib.sh"

gateway scenarios/01-a2a/config.yaml
bg worker "$BIN/agent" -name worker -addr 127.0.0.1:9301
bg planner "$BIN/agent" -name planner -addr 127.0.0.1:9302 -peer http://127.0.0.1:3000/worker
sleep 1

step "agent card (backend から直接)"
curl -s http://127.0.0.1:9302/.well-known/agent-card.json | jq '.supportedInterfaces'

step "agent card (gateway 経由)"
curl -s http://127.0.0.1:3000/planner/.well-known/agent-card.json | jq '.supportedInterfaces'

step "client -> gateway -> planner -> gateway -> worker"
"$BIN/agent" -name client -send http://127.0.0.1:3000/planner "checkout"

sleep 1
step "gateway access log"
gwlog 'protocol=a2a'
