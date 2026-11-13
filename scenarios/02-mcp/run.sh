#!/usr/bin/env bash
# 02: MCP server 2 つを束ね、JWT + CEL で tool を絞る
source "$(dirname "$0")/../lib.sh"

gateway scenarios/02-mcp/config.yaml
bg docs "$BIN/mcpserver" -name docs -addr 127.0.0.1:9201
bg ops "$BIN/mcpserver" -name ops -addr 127.0.0.1:9202
sleep 1

VIEWER=$("$BIN/jwt" mint -sub alice -role viewer)
OPERATOR=$("$BIN/jwt" mint -sub bob -role operator)
call() { "$BIN/mcpcall" "$@" 2>&1 || true; }
restart='{"service":"checkout"}'

step "token なし"
call
step "viewer: tools/list と restart_service"
call -token "$VIEWER" -tool ops_restart_service -args "$restart"
step "operator: restart_service (checkout)"
call -token "$OPERATOR" -tool ops_restart_service -args "$restart"
step "operator: restart_service (payments) -> guardrail"
call -token "$OPERATOR" -tool ops_restart_service -args '{"service":"payments"}'
step "prefix なしの tool 名"
call -token "$OPERATOR" -tool get_status -args "$restart"

sleep 1
step "gateway access log (401 と tools/call)"
gwlog 'status=401|tools/call'
