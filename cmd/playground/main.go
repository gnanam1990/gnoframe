// Command playground builds Gnoframe's playground page: the demo realm's
// program and two others streamed a chunk at a time through the real
// openui and gnomd code, beside the gno.land Markdown the realm's Render
// returns after each chunk, and the conformance score.
//
//	go run ./cmd/playground                        # write docs/playground/index.html
//	go run ./cmd/playground -check                 # fail if that file is out of date
//	go run ./cmd/playground -serve 127.0.0.1:8090  # serve it locally instead
package main

import (
	"bytes"
	"errors"
	"flag"
	"fmt"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"time"

	"github.com/gnanam1990/gnoframe/internal/playground"
)

func main() {
	root := flag.String("root", ".", "the repository root")
	out := flag.String("out", "docs/playground", "the folder to write index.html to")
	check := flag.Bool("check", false, "write nothing; fail if index.html is out of date")
	serve := flag.String("serve", "", "serve the page on this loopback address (127.0.0.1:PORT) instead of writing it")
	flag.Parse()
	if err := run(*root, *out, *check, *serve); err != nil {
		fmt.Fprintln(os.Stderr, "playground:", err)
		os.Exit(1)
	}
}

func run(root, out string, check bool, serve string) error {
	page, err := build(root)
	if err != nil {
		return err
	}
	if serve != "" {
		return listen(serve, page)
	}
	path := filepath.Join(out, "index.html")
	if check {
		have, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		if !bytes.Equal(have, page) {
			return errors.New(path + " is out of date, run `go run ./cmd/playground`")
		}
		return nil
	}
	if err := os.MkdirAll(out, 0o755); err != nil {
		return err
	}
	if err := os.WriteFile(path, page, 0o644); err != nil {
		return err
	}
	fmt.Println("wrote", path)
	return nil
}

func build(root string) ([]byte, error) {
	d, err := playground.Build(root)
	if err != nil {
		return nil, err
	}
	return playground.HTML(d)
}

// The page carries its own Content-Security-Policy (a meta tag with its
// script's hash).

// loopback refuses any address but a loopback one: the page is a local
// preview, not a server for the network.
func loopback(addr string) error {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		return err
	}
	ip := net.ParseIP(host)
	if host == "localhost" || (ip != nil && ip.IsLoopback()) {
		return nil
	}
	return errors.New("-serve takes a loopback address such as 127.0.0.1:8090, not " + addr)
}

func listen(addr string, page []byte) error {
	if err := loopback(addr); err != nil {
		return err
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/" {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		_, _ = w.Write(page)
	})
	srv := &http.Server{Addr: addr, Handler: mux, ReadHeaderTimeout: 5 * time.Second}
	fmt.Println("serving the playground on http://" + addr + "/")
	return srv.ListenAndServe()
}
