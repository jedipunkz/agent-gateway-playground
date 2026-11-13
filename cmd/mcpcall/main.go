// mcpcall は MCP endpoint に接続し、tool 一覧を表示する。-tool を付けるとその tool を呼ぶ。
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"net/http"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

type bearerRT struct{ token string }

func (b bearerRT) RoundTrip(r *http.Request) (*http.Response, error) {
	r = r.Clone(r.Context())
	r.Header.Set("Authorization", "Bearer "+b.token)
	return http.DefaultTransport.RoundTrip(r)
}

func main() {
	url := flag.String("url", "http://127.0.0.1:3001/mcp", "MCP endpoint")
	token := flag.String("token", "", "bearer token")
	tool := flag.String("tool", "", "tool to call (list only when empty)")
	args := flag.String("args", "{}", "tool arguments as JSON")
	flag.Parse()

	hc := http.DefaultClient
	if *token != "" {
		hc = &http.Client{Transport: bearerRT{*token}}
	}
	ctx := context.Background()
	s, err := mcp.NewClient(&mcp.Implementation{Name: "mcpcall"}, nil).Connect(ctx,
		&mcp.StreamableClientTransport{Endpoint: *url, HTTPClient: hc, DisableStandaloneSSE: true, MaxRetries: -1}, nil)
	if err != nil {
		log.Fatalf("connect: %v", err)
	}
	defer s.Close()

	tools, err := s.ListTools(ctx, nil)
	if err != nil {
		log.Fatalf("list: %v", err)
	}
	for _, t := range tools.Tools {
		fmt.Println("tool:", t.Name)
	}
	if *tool == "" {
		return
	}
	var a map[string]any
	if err := json.Unmarshal([]byte(*args), &a); err != nil {
		log.Fatalf("-args: %v", err)
	}
	res, err := s.CallTool(ctx, &mcp.CallToolParams{Name: *tool, Arguments: a})
	if err != nil {
		log.Fatalf("call: %v", err)
	}
	for _, c := range res.Content {
		if t, ok := c.(*mcp.TextContent); ok {
			fmt.Printf("result (isError=%v): %s\n", res.IsError, t.Text)
		}
	}
}
