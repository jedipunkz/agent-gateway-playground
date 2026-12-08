# llm-d without Kubernetes

[llm-d](https://github.com/llm-d/llm-d) v1.1.0 の router (Envoy + Endpoint Picker) を、Kubernetes を使わず docker compose で動かすサンプルです。
model server は GPU 不要の [llm-d-inference-sim](https://github.com/llm-d/llm-d-inference-sim) を 3 台並べます。
EPP は Kubernetes の InferencePool の代わりに、file-discovery plugin で `epp/endpoints.yaml` から endpoint を読みます。

## 構成

```mermaid
flowchart LR
  C[client] -->|:8081| E[Envoy]
  A[agentgateway<br/>シナリオ 07] -->|:8081| E
  E <-->|ext_proc gRPC :9002| P[EPP<br/>file-discovery]
  P -. endpoints.yaml .-> F[(epp/)]
  P -. /metrics .-> S0
  E -->|x-gateway-destination-endpoint| S0[sim-0]
  E --> S1[sim-1]
  E --> S2[sim-2]
```

Envoy はリクエストを ext_proc で EPP に渡します。
EPP は振り分け先を `x-gateway-destination-endpoint` header で返し、Envoy の `ORIGINAL_DST` cluster がその宛先へ転送します。

## フォルダ

| パス | 内容 |
|---|---|
| `compose.yaml` | envoy, epp, sim-0..2。IP を `172.30.89.0/24` に固定する (file-discovery はホスト名を解決しないため) |
| `envoy/envoy.yaml` | ext_proc と ORIGINAL_DST の設定。振り分け先を見るための access log を出す |
| `epp/endpoints.yaml` | file-discovery が読む endpoint 一覧 |
| `epp/objectives.yaml` | `--objectives-file`。objective 名と priority の対応 |
| `epp/config.yaml` | 既定の EPP 設定 (prefix-cache-affinity-filter + token-load-scorer) |
| `epp/config-random.yaml` | 比較用。random-picker だけ |
| `epp/config-session.yaml` | session-affinity-filter を足したもの |
| `epp/config-flowcontrol.yaml` | flow control (priority band と tenant ごとの round robin) を足したもの |
| `scenarios/` | シナリオごとの実行スクリプト |

## 使い方

前提: Docker (compose v2)、curl、openssl、jq。シナリオ 07 だけ `../scripts/setup.sh` で取得する agentgateway も使います。

```sh
./scenarios/01-basic/run.sh
./scenarios/02-prefix-cache/run.sh
./scenarios/03-load/run.sh
./scenarios/04-session/run.sh
./scenarios/05-endpoints/run.sh
./scenarios/06-priority/run.sh
./scenarios/07-agentgateway/run.sh
```

各スクリプトは compose を起動し、終了時に `docker compose down` します。

| シナリオ | 内容 |
|---|---|
| `01-basic` | Envoy -> EPP -> sim の経路を通し、EPP が振り分け先を選ぶことを見る |
| `02-prefix-cache` | 同じ文書 (長い共通 prefix) を持つリクエストが同じ sim に寄るか。random-picker と比べる |
| `03-load` | sim-0 だけ遅くし (TTFT 3s)、EPP が負荷の溜まった sim-0 を避けるか。random-picker と比べる |
| `04-session` | `x-session-token` を送り返すと、multi-turn の会話が同じ sim に固定されるか |
| `05-endpoints` | `endpoints.yaml` の書き換えで replica を増減する。sim を止めたときに EPP が外すか |
| `06-priority` | batch tenant の大量リクエスト中に、interactive tenant が priority で先に処理されるか |
| `07-agentgateway` | agentgateway が API key から tenant と priority の header を付け、06 と同じことを client の変更なしで行う |

## 注意

- 検証用です。host 側には Envoy (`:8081`)、Envoy admin (`:19000`)、EPP metrics (`:9090`) を `127.0.0.1` にだけ公開します。
- EPP は `--secure-serving=false` と `--metrics-endpoint-auth=false` で起動します。Envoy と EPP が閉じた compose network 内で通信するためと、metrics 認証が Kubernetes の TokenReview を前提にしているためです。
- `x-session-token` は endpoint 名を base64 にしただけの値で、署名されていません。client が任意の endpoint を指定できます。
- この構成の sim は time-to-first-token を固定値にしているため、prefix cache が当たっても応答は速くなりません。02 で確かめているのは振り分け先だけです。
