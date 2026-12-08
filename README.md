# Agent Gateway Playground

[agentgateway](https://github.com/agentgateway/agentgateway) v1.7.0 で A2A / MCP / LLM のトラフィックを 1 つの gateway に通し、認可・rate limit・trace を確かめるサンプル集です。
エージェント、MCP server、LLM はすべて Go で書いた小さな偽物で、API key も Docker も不要です。

agentgateway の先で推論サーバ群へ振り分ける [llm-d](https://github.com/llm-d/llm-d) の router を、Kubernetes なしの docker compose で動かすサンプルを [`llm-d/`](llm-d/) に置いています。こちらだけ Docker が必要です。

## 構成

```mermaid
flowchart LR
  C[client] -->|A2A :3000| GW
  subgraph GW[agentgateway]
    A2A[routes<br/>a2a policy]
    MCP[mcp<br/>jwtAuth / mcpAuthorization / mcpGuardrails]
    LLM[llm<br/>apiKey / localRateLimit]
  end
  A2A --> P[planner agent]
  P -->|A2A :3000| A2A
  A2A --> W[worker agent]
  W -->|MCP :3001| MCP
  W -->|OpenAI API :4000| LLM
  MCP --> D[mcpserver docs]
  MCP --> O[mcpserver ops]
  LLM --> F[fakellm]
  GW -. OTLP/HTTP .-> T[traceview :4318]
```

## フォルダ

| パス | 内容 |
|---|---|
| `cmd/agent` | A2A v1.0 (JSON-RPC) エージェント。`-peer` で転送役、`-mcp` / `-llm` で tool と LLM を呼ぶ役になる。`-send` で client として動く |
| `cmd/mcpserver` | Streamable HTTP の MCP server。`-name docs` は `search_docs`、`-name ops` は `get_status` / `restart_service` |
| `cmd/fakellm` | OpenAI 互換の `/v1/chat/completions` を返す偽 LLM |
| `cmd/jwt` | シナリオ用の ES256 鍵 (`jwt/`) と JWT を作る |
| `cmd/mcpcall` | MCP の tools/list と tools/call を行う client |
| `cmd/traceview` | OTLP/HTTP で受けた span をツリー表示する簡易 backend |
| `scenarios/` | シナリオごとの gateway 設定と実行スクリプト |

## 使い方

前提: Go 1.26 以上、curl、openssl、jq。

```sh
./scripts/setup.sh                  # agentgateway の取得 (sha256 検証) と Go のビルド
./scenarios/01-a2a/run.sh
./scenarios/02-mcp/run.sh
./scenarios/03-llm/run.sh
./scenarios/04-unified/run.sh
```

各プロセスのログは `.logs/` に出ます。

| シナリオ | 内容 |
|---|---|
| `01-a2a` | planner -> worker を gateway 経由でつなぐ。agent card の URL 書き換えと `a2a.*` のアクセスログ |
| `02-mcp` | 2 つの MCP server を 1 endpoint に束ね、JWT の claim で tool を絞る。引数を見た拒否は guardrail で行う |
| `03-llm` | fake LLM に API key 認証と team ごとの token rate limit をかける |
| `04-unified` | 01-03 を 1 プロセスにまとめ、client -> planner -> worker -> MCP / LLM を 1 本の trace で見る |

## 注意

- 検証用です。gateway と各コンポーネントは `127.0.0.1` だけで listen します。
- session key、API key は実行のたびに生成し、設定ファイルには環境変数名だけを書いています。agentgateway は `config.session.key` が無いと鍵を生成して設定ファイルに書き戻すためです。
- `jwt/key.pem` は初回実行時に生成されます。git には含めません。
