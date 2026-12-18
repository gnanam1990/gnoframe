// Package playground builds Gnoframe's playground page: it streams OpenUI
// Lang programs through the real openui and gnomd code, a chunk at a time,
// and records the gno.land Markdown the demo realm's Render draws after
// every chunk.
package playground

import (
	"errors"
	"go/ast"
	"go/parser"
	"go/token"
	"strconv"
	"strings"

	"github.com/gnanam1990/gnoframe/internal/gnomd"
	"github.com/gnanam1990/gnoframe/internal/openui"
)

// RealmDir is the demo realm, relative to the repository root.
const RealmDir = "gno/r/gnoframe/frame"

// DemoChunks reads demoChunks from the realm's demo.gno, so the playground
// streams exactly the program the realm starts with. demo.gno is plain Go
// syntax, so go/parser reads it.
func DemoChunks(demoFile string) ([]string, error) {
	f, err := parser.ParseFile(token.NewFileSet(), demoFile, nil, 0)
	if err != nil {
		return nil, err
	}
	for _, decl := range f.Decls {
		gen, ok := decl.(*ast.GenDecl)
		if !ok || gen.Tok != token.VAR {
			continue
		}
		for _, spec := range gen.Specs {
			vs, ok := spec.(*ast.ValueSpec)
			if !ok || len(vs.Names) != 1 || vs.Names[0].Name != "demoChunks" || len(vs.Values) != 1 {
				continue
			}
			return stringList(vs.Values[0])
		}
	}
	return nil, errors.New(demoFile + ": no demoChunks")
}

func stringList(expr ast.Expr) ([]string, error) {
	lit, ok := expr.(*ast.CompositeLit)
	if !ok {
		return nil, errors.New("demoChunks is not a list literal")
	}
	out := []string{}
	for _, el := range lit.Elts {
		b, ok := el.(*ast.BasicLit)
		if !ok || b.Kind != token.STRING {
			return nil, errors.New("demoChunks holds something other than a string")
		}
		s, err := strconv.Unquote(b.Value)
		if err != nil {
			return nil, err
		}
		out = append(out, s)
	}
	if len(out) == 0 {
		return nil, errors.New("demoChunks is empty")
	}
	return out, nil
}

// page is the realm's page(""): the chunks replayed through a stream, for a
// visitor (state at its defaults).
func page(chunks []string, ended bool) *openui.Runtime {
	lib := gnomd.Library()
	s := openui.NewStream()
	p := openui.Parse("", lib)
	for i, c := range chunks {
		p = s.Push(c, ended && i == len(chunks)-1, lib)
	}
	rt := openui.NewRuntime(lib)
	rt.Functions = functions
	rt.SetProgram(p, !ended)
	return rt
}

// functions are the realm's on-chain functions.
func functions(name string, args *openui.Map) (openui.Value, string) {
	if name == "Upper" {
		return openui.Str(strings.ToUpper(openui.ToString(args.At("text")))), ""
	}
	return openui.Null(), "no function " + name
}

// Render is the realm's Render for a visitor (path "" or "?tab=N"), after
// the given chunks were appended (and End called, when ended). It mirrors
// Render in gno/r/gnoframe/frame/frame.gno line for line;
// TestRenderMirrorsTheRealmSource checks the realm still uses the same
// strings, and the gnodev golden files check the finished page.
func Render(chunks []string, ended bool, query map[string]string) (string, *openui.Runtime) {
	size := 0
	for _, c := range chunks {
		size += len(c)
	}
	rt := page(chunks, ended)
	tree, _ := rt.Tree()
	out := "# Gnoframe\n\n"
	if !ended {
		out += "> [!NOTE]\n> Streaming: " + strconv.Itoa(len(chunks)) + " chunk(s), " +
			strconv.Itoa(size) + " bytes so far.\n\n"
	}
	if tree != nil {
		out += gnomd.Render(tree, gnomd.Options{Runtime: rt, Exec: true, Query: query}) + "\n\n"
	} else if len(chunks) == 0 {
		out += "*No program yet.*\n\n"
	}
	out += problems(rt)
	out += "---\n\n[Source](:source) · To see your own state after a click, open `:u/<your address>`.\n"
	return out, rt
}

func problems(rt *openui.Runtime) string {
	list := rt.Problems()
	if len(list) == 0 {
		return ""
	}
	out := "> [!WARNING]\n> " + strconv.Itoa(len(list)) + " problem(s) in the program:\n"
	for i, p := range list {
		if i == 10 {
			out += "> - ...\n"
			break
		}
		out += "> - `" + p.Code + "` " + gnomd.Escape(p.Message) + "\n"
	}
	return out + "\n"
}
