// traceview は OTLP/HTTP (protobuf) の trace を受け取り、Ctrl-C で trace ごとの span ツリーを表示する。
// Jaeger などの backend を立てずに、gateway とエージェントの span がつながるかを確認するためのもの。
package main

import (
	"encoding/hex"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"os/signal"
	"sort"
	"strings"
	"sync"

	coltrace "go.opentelemetry.io/proto/otlp/collector/trace/v1"
	commonpb "go.opentelemetry.io/proto/otlp/common/v1"
	tracepb "go.opentelemetry.io/proto/otlp/trace/v1"
	"google.golang.org/protobuf/proto"
)

type span struct {
	service string
	s       *tracepb.Span
}

var (
	mu    sync.Mutex
	spans []span
)

func main() {
	addr := flag.String("addr", "127.0.0.1:4318", "listen address")
	attrs := flag.String("attrs", "", "comma separated attribute keys to print")
	flag.Parse()

	http.HandleFunc("POST /v1/traces", func(w http.ResponseWriter, r *http.Request) {
		body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 16<<20))
		if err != nil {
			http.Error(w, "read error", http.StatusBadRequest)
			return
		}
		var req coltrace.ExportTraceServiceRequest
		if err := proto.Unmarshal(body, &req); err != nil {
			http.Error(w, "only application/x-protobuf is supported", http.StatusUnsupportedMediaType)
			return
		}
		mu.Lock()
		for _, rs := range req.ResourceSpans {
			svc := attr(rs.GetResource().GetAttributes(), "service.name")
			for _, ss := range rs.ScopeSpans {
				for _, s := range ss.Spans {
					spans = append(spans, span{svc, s})
				}
			}
		}
		mu.Unlock()
		w.Header().Set("Content-Type", "application/x-protobuf")
		out, _ := proto.Marshal(&coltrace.ExportTraceServiceResponse{})
		w.Write(out)
	})

	go func() { log.Fatal(http.ListenAndServe(*addr, nil)) }()
	log.Printf("traceview listening on %s/v1/traces", *addr)
	sig := make(chan os.Signal, 1)
	signal.Notify(sig, os.Interrupt)
	<-sig
	dump(strings.Split(*attrs, ","))
}

func dump(keys []string) {
	mu.Lock()
	defer mu.Unlock()
	byTrace := map[string][]span{}
	for _, s := range spans {
		id := hex.EncodeToString(s.s.TraceId)
		byTrace[id] = append(byTrace[id], s)
	}
	for id, ss := range byTrace {
		sort.Slice(ss, func(i, j int) bool { return ss[i].s.StartTimeUnixNano < ss[j].s.StartTimeUnixNano })
		known := map[string]bool{}
		for _, s := range ss {
			known[hex.EncodeToString(s.s.SpanId)] = true
		}
		fmt.Printf("trace %s (%d spans)\n", id, len(ss))
		var walk func(parent string, depth int)
		walk = func(parent string, depth int) {
			for _, s := range ss {
				p := hex.EncodeToString(s.s.ParentSpanId)
				// 親が受信できていない span はルート扱いにする
				if p == parent || (parent == "" && !known[p]) {
					fmt.Printf("%s- [%s] %s%s\n", strings.Repeat("  ", depth), s.service, s.s.Name, extra(s.s, keys))
					walk(hex.EncodeToString(s.s.SpanId), depth+1)
				}
			}
		}
		walk("", 1)
	}
}

func extra(s *tracepb.Span, keys []string) string {
	var b strings.Builder
	for _, k := range keys {
		if v := attr(s.Attributes, k); k != "" && v != "" {
			fmt.Fprintf(&b, " %s=%s", k, v)
		}
	}
	return b.String()
}

func attr(kvs []*commonpb.KeyValue, key string) string {
	for _, kv := range kvs {
		if kv.Key != key {
			continue
		}
		switch v := kv.Value.Value.(type) {
		case *commonpb.AnyValue_StringValue:
			return v.StringValue
		case *commonpb.AnyValue_IntValue:
			return fmt.Sprint(v.IntValue)
		default:
			return kv.Value.String()
		}
	}
	return ""
}
