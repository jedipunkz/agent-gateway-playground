// agent は A2A (JSON-RPC, v1.0) エージェント。受けたメッセージに対して次の順で処理する。
//
//  1. -peer があれば、その A2A エージェントにそのまま転送して返事を返す (planner 役)
//  2. -mcp があれば MCP tool (-tool) を呼ぶ
//  3. -llm があれば tool 結果を添えて LLM に問い合わせる
//
// 外向きの通信はすべて gateway を経由させる前提で、URL は gateway のものを渡す。
package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"iter"
	"log"
	"net/http"
	"strings"

	"github.com/a2aproject/a2a-go/v2/a2a"
	"github.com/a2aproject/a2a-go/v2/a2aclient"
	"github.com/a2aproject/a2a-go/v2/a2aclient/agentcard"
	"github.com/a2aproject/a2a-go/v2/a2asrv"
	"github.com/modelcontextprotocol/go-sdk/mcp"
	"go.opentelemetry.io/contrib/instrumentation/net/http/otelhttp"
	"go.opentelemetry.io/otel"

	"github.com/jedipunkz/agent-gateway-playground/internal/tel"
)

var (
	name   = flag.String("name", "worker", "agent name")
	addr   = flag.String("addr", "127.0.0.1:9301", "listen address")
	peer   = flag.String("peer", "", "A2A agent card base URL to forward to")
	mcpURL = flag.String("mcp", "", "MCP endpoint")
	tool   = flag.String("tool", "ops_get_status", "MCP tool name to call (gateway multiplexes as <target>_<tool>)")
	token  = flag.String("token", "", "bearer token for MCP and A2A calls")
	llmURL = flag.String("llm", "", "OpenAI compatible base URL")
	llmKey = flag.String("llm-key", "", "API key for the LLM endpoint")
	model  = flag.String("model", "fake", "model name")
	send   = flag.String("send", "", "client mode: send the first arg to this agent card base URL and exit")
)

func main() {
	flag.Parse()
	shutdown := tel.Init(context.Background(), *name)
	defer shutdown()

	if *send != "" {
		// card の取得と SendMessage を 1 つの trace にまとめるための root span
		ctx, span := otel.Tracer(*name).Start(context.Background(), "send "+*send)
		reply, err := CallA2A(ctx, tel.Client("Authorization", bearer(*token)), *send, flag.Arg(0))
		span.End()
		if err != nil {
			shutdown()
			log.Fatal(err)
		}
		fmt.Println(reply)
		return
	}

	card := &a2a.AgentCard{
		Name:        *name,
		Description: *name + " agent",
		// gateway はこの URL を自分の URL に書き換えて返す (agent card rewrite)
		SupportedInterfaces: []*a2a.AgentInterface{
			a2a.NewAgentInterface("http://"+*addr+"/invoke", a2a.TransportProtocolJSONRPC),
		},
		DefaultInputModes:  []string{"text/plain"},
		DefaultOutputModes: []string{"text/plain"},
		Skills:             []a2a.AgentSkill{{ID: *name, Name: *name, Description: *name, Tags: []string{*name}}},
	}

	exec := a2asrv.AgentExecutorFunc(func(ctx context.Context, ec *a2asrv.ExecutorContext) iter.Seq2[a2a.Event, error] {
		return func(yield func(a2a.Event, error) bool) {
			out, err := handle(ctx, textOf(ec.Message))
			if err != nil {
				yield(nil, err)
				return
			}
			m := a2a.NewMessage(a2a.MessageRoleAgent, a2a.NewTextPart(out))
			m.ContextID = ec.ContextID // gateway のログに a2a.context.id として出る
			yield(m, nil)
		}
	})

	mux := http.NewServeMux()
	mux.Handle("/invoke", a2asrv.NewJSONRPCHandler(a2asrv.NewHandler(exec)))
	mux.Handle(a2asrv.WellKnownAgentCardPath, a2asrv.NewStaticAgentCardHandler(card))
	log.Printf("agent %s listening on %s", *name, *addr)
	log.Fatal(http.ListenAndServe(*addr, otelhttp.NewHandler(mux, *name)))
}

func handle(ctx context.Context, in string) (string, error) {
	if *peer != "" {
		reply, err := CallA2A(ctx, tel.Client("Authorization", bearer(*token)), *peer, in)
		return fmt.Sprintf("[%s] %s", *name, reply), err
	}
	parts := []string{fmt.Sprintf("[%s] received %q", *name, in)}
	if *mcpURL != "" {
		res, err := callTool(ctx, in)
		if err != nil {
			return "", fmt.Errorf("mcp: %w", err)
		}
		parts = append(parts, "tool: "+res)
	}
	if *llmURL != "" {
		ans, err := chat(ctx, strings.Join(parts, "\n"))
		if err != nil {
			return "", fmt.Errorf("llm: %w", err)
		}
		parts = append(parts, "llm: "+ans)
	}
	return strings.Join(parts, "\n"), nil
}

func callTool(ctx context.Context, service string) (string, error) {
	c := mcp.NewClient(&mcp.Implementation{Name: *name}, nil)
	s, err := c.Connect(ctx, &mcp.StreamableClientTransport{
		Endpoint: *mcpURL, HTTPClient: tel.Client("Authorization", bearer(*token)), DisableStandaloneSSE: true,
	}, nil)
	if err != nil {
		return "", err
	}
	defer s.Close()
	res, err := s.CallTool(ctx, &mcp.CallToolParams{Name: *tool, Arguments: map[string]any{"service": service}})
	if err != nil {
		return "", err
	}
	if res.IsError {
		return "", errors.New(contentText(res.Content))
	}
	return contentText(res.Content), nil
}

func chat(ctx context.Context, prompt string) (string, error) {
	body, _ := json.Marshal(map[string]any{
		"model":    *model,
		"messages": []map[string]string{{"role": "user", "content": prompt}},
	})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, *llmURL+"/v1/chat/completions", bytes.NewReader(body))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := tel.Client("Authorization", bearer(*llmKey)).Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("status %s", resp.Status)
	}
	var out struct {
		Choices []struct {
			Message struct{ Content string } `json:"message"`
		} `json:"choices"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		return "", err
	}
	if len(out.Choices) == 0 {
		return "", errors.New("no choices")
	}
	return out.Choices[0].Message.Content, nil
}

// CallA2A は agent card を解決して 1 メッセージ送り、返事のテキストを返す。
func CallA2A(ctx context.Context, hc *http.Client, cardURL, text string) (string, error) {
	// path 付きの base URL (gateway の /planner など) でも well-known を付けるため WithPath を明示する
	card, err := agentcard.NewResolver(hc).Resolve(ctx, cardURL, agentcard.WithPath(a2asrv.WellKnownAgentCardPath))
	if err != nil {
		return "", err
	}
	c, err := a2aclient.NewFromCard(ctx, card, a2aclient.WithJSONRPCTransport(hc))
	if err != nil {
		return "", err
	}
	res, err := c.SendMessage(ctx, &a2a.SendMessageRequest{Message: a2a.NewMessage(a2a.MessageRoleUser, a2a.NewTextPart(text))})
	if err != nil {
		return "", err
	}
	if m, ok := res.(*a2a.Message); ok {
		return textOf(m), nil
	}
	return fmt.Sprintf("%+v", res), nil
}

func textOf(m *a2a.Message) string {
	if m == nil {
		return ""
	}
	var b strings.Builder
	for _, p := range m.Parts {
		if t, ok := p.Content.(a2a.Text); ok {
			b.WriteString(string(t))
		}
	}
	return b.String()
}

func contentText(cs []mcp.Content) string {
	var b strings.Builder
	for _, c := range cs {
		if t, ok := c.(*mcp.TextContent); ok {
			b.WriteString(t.Text)
		}
	}
	return b.String()
}

func bearer(t string) string {
	if t == "" {
		return ""
	}
	return "Bearer " + t
}
