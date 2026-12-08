#!/usr/bin/env bash
# 03: sim-0 だけ遅くし (time-to-first-token 3s)、EPP が負荷の溜まった sim-0 を避けるかを確かめる。
# 比較として random-picker の設定でも同じ負荷をかける。
source "$(dirname "$0")/../lib.sh"
export SIM0_TTFT=3s

# load <phase>: 5 並列 x 6 回、内容の違うリクエストを送る
load() {
  local w
  for w in 1 2 3 4 5; do
    (for i in 1 2 3 4 5 6; do req "$1-w$w-$i" "worker $w request $i: $(openssl rand -hex 8)" 10; done >"$OUT/$1-w$w") &
  done
  wait
  cat "$OUT/$1"-w* >"$OUT/$1"
}

step "compose 起動 (sim-0 は time-to-first-token=3s、sim-1/2 は 200ms)"
up

step "既定の設定 (prefix-cache-affinity-filter + token-load-scorer) で 5 並列 x 6 回"
load scored
per_upstream '^scored-'
echo "client から見た latency: $(latency "$OUT/scored")"

step "random-picker の設定で同じ負荷"
epp_config config-random.yaml
load random
per_upstream '^random-'
echo "client から見た latency: $(latency "$OUT/random")"
