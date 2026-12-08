#!/usr/bin/env bash
# 02: 長い共通 prefix (文書) を持つリクエストが、同じ sim に寄るか (prefix-cache-aware routing) を確かめる。
# 比較として random-picker の設定でも同じリクエストを流す。
source "$(dirname "$0")/../lib.sh"

# doc <name>: 約 3,000 文字の文書。同じ name なら毎回同じ文字列になる
doc() {
  local i
  for i in $(seq 40); do printf 'Document %s, section %02d: the checkout service writes orders to the primary database. ' "$1" "$i"; done
}

# run_docs <phase>: 文書 A-D それぞれに 4 回ずつ、別の質問を付けて送る。
# 同じ文書を続けて送るため、単純な round robin なら 1 文書が 3 台に散る
run_docs() {
  local r d
  for d in A B C D; do
    for r in 1 2 3 4; do
      req "$1-$d-$r" "$(doc "$d")
Question $r about document $d: $(openssl rand -hex 6)" 10 >/dev/null
    done
  done
}

# by_doc <phase>: 文書ごとに、どの sim に何件行ったか
by_doc() {
  routes "^$1-" | awk '{split($1, a, "-"); k=a[2]; c[k" "$3]++} END {for (x in c) print x, c[x]}' | sort |
    awk '{line[$1]=line[$1] sprintf("%s=%d ", $2, $3)} END {for (d in line) printf "文書 %s: %s\n", d, line[d]}' | sort
}

step "compose 起動 (EPP は既定の config.yaml: prefix-cache-affinity-filter + token-load-scorer)"
up

step "文書 A-D x 4 回 (既定の設定)"
run_docs prefix
routes '^prefix-'
step "文書ごとの振り分け先 (既定の設定)"
by_doc prefix

step "EPP を random-picker の設定に切り替えて同じリクエストを流す"
epp_config config-random.yaml
run_docs random
step "文書ごとの振り分け先 (random-picker)"
by_doc random
