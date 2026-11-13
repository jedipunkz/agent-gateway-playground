// mcpserver は Streamable HTTP の MCP server。-name で提供する tool を切り替える。
//
//	docs: search_docs
//	ops:  get_status, restart_service
package main

import (
	"context"
	"flag"
	"fmt"
	"log"
	"net/http"

	"github.com/modelcontextprotocol/go-sdk/mcp"
)

type serviceArgs struct {
	Service string `json:"service" jsonschema:"service name"`
}

type queryArgs struct {
	Query string `json:"query" jsonschema:"search query"`
}

func text(s string) *mcp.CallToolResult {
	return &mcp.CallToolResult{Content: []mcp.Content{&mcp.TextContent{Text: s}}}
}

func main() {
	name := flag.String("name", "ops", "toolset: docs or ops")
	addr := flag.String("addr", "127.0.0.1:9202", "listen address")
	flag.Parse()

	s := mcp.NewServer(&mcp.Implementation{Name: *name, Version: "0.1.0"}, nil)
	switch *name {
	case "docs":
		mcp.AddTool(s, &mcp.Tool{Name: "search_docs", Description: "Search runbooks"},
			func(_ context.Context, _ *mcp.CallToolRequest, a queryArgs) (*mcp.CallToolResult, any, error) {
				return text(fmt.Sprintf("runbook hit for %q: restart is safe after draining", a.Query)), nil, nil
			})
	case "ops":
		mcp.AddTool(s, &mcp.Tool{Name: "get_status", Description: "Get service status"},
			func(_ context.Context, _ *mcp.CallToolRequest, a serviceArgs) (*mcp.CallToolResult, any, error) {
				return text(a.Service + ": degraded (p95 1200ms)"), nil, nil
			})
		mcp.AddTool(s, &mcp.Tool{Name: "restart_service", Description: "Restart a service (destructive)"},
			func(_ context.Context, _ *mcp.CallToolRequest, a serviceArgs) (*mcp.CallToolResult, any, error) {
				return text(a.Service + ": restarted"), nil, nil
			})
	default:
		log.Fatalf("unknown -name %q", *name)
	}

	h := mcp.NewStreamableHTTPHandler(func(*http.Request) *mcp.Server { return s }, nil)
	log.Printf("mcpserver %s listening on %s/mcp", *name, *addr)
	log.Fatal(http.ListenAndServe(*addr, h))
}
