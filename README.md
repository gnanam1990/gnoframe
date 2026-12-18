# Gnoframe

![The Gnoframe playground: OpenUI Lang streaming in on the left, the realm's gno.land Markdown on the right](docs/ui/after/hero.jpg)

*The playground, mid-stream: chunk 10 of 14 of the demo realm's program has landed, and the right pane shows what the realm's `Render` draws at that point.*

Gnoframe is an [OpenUI Lang](https://github.com/thesysdev/openui) renderer
for [gno.land](https://gno.land) realms. A model (or a person) streams OpenUI
Lang into a realm a chunk at a time. The realm's `Render(path)` draws it as
gno.land Markdown: columns, frames, tables, alerts, SVG charts, and forms that
call the realm. Each visitor's `$state` lives in realm storage under their
address.

It is a Renderer-track entry for the OpenUI "Burn The Chat" buildathon.

## Try the playground

```sh
go run ./cmd/playground                        # writes docs/playground/index.html
go run ./cmd/playground -serve 127.0.0.1:8090  # or serve it locally
```

Open `docs/playground/index.html` in a browser (it is one self-contained
file: no network). Press Play or Step to stream a program a chunk at a time.
Each chunk is one `Append`. The source pane marks the chunk that just landed.
The output pane shows the exact string the realm's `Render("")` returns at
that point, and an approximate preview of it; gnoweb draws the real page.
The coverage table and the Level 1 and Level 2 scores are computed when the
page is built, by the same conformance runner as below.

The page streams three programs: the demo realm's own chunks (read from
`demo.gno`), OpenUI's streaming worked example, and a component tour. Its
Markdown is the Go copy of the realm's code. The demo's finished page is
checked byte for byte against the realm's `Render` from a local gnodev. The
browser checks live in `e2e/` (`pnpm install && pnpm test:e2e`, after
building the page).

## Conformance

OpenUI's conformance fixtures (`spec/fixtures/1.0`), run in full:

| Level | What it checks | Score |
| --- | --- | --- |
| 1 | Parsing, streaming, errors, state, editing, validation | **59/59** |
| 2 | Clicks and typing replayed on a running page | **12/12** |

The same code gets the same score in two runtimes:

- **Go**: `go run ./cmd/conformance` prints `Level 1: 59/59, Level 2: 12/12`.
- **The Gno VM**: `gno test ./p/gnoframe/conformance` runs all 71 checks inside
  the VM (about 1.56 billion gas in total).

A second Go test cuts every fixture program at every character, and feeds it a
character at a time, and checks that the stream always ends equal to a whole
parse (spec section 4).

## How it works

```
OpenUI Lang chunks ──Append──▶ realm r/gnoframe/frame
                                 │  replays the chunks through a Stream
                                 ▼
                       p/gnoframe/openui   parse, evaluate, run actions
                                 │  element tree + the caller's $state
                                 ▼
                       p/gnoframe/gnomd    tree → gno.land Markdown
                                 │
                                 ▼
                        Render(path) string
```

- `gno/p/gnoframe/openui`: the OpenUI Lang parser, evaluator and runtime. It is
  a port of the MIT Rust crate `openui-lang` 0.1.1, written in the subset of Go
  that Gno runs (no `fmt`, no generics, no goroutines).
- `gno/p/gnoframe/gnomd`: draws an element tree as gno.land Markdown.
- `gno/p/gnoframe/conformance`: the conformance runner. It reads no files; the
  Go command and the Gno test hand it the fixtures.
- `gno/r/gnoframe/frame`: the demo realm.

The `.gno` files are the source of truth. `tools/gnosync` copies them into
`internal/` as `.go` files, so plain Go can build and test the same code.

### From OpenUI to gno.land Markdown

| OpenUI | gno.land Markdown |
| --- | --- |
| `Stack(..., "row")` | `<gno-columns>`, 4 columns at most per row |
| `Stack(...)` | blocks one under another |
| `Card(title, children)` | `<gno-frame>` |
| `Text(text, "heading")` | `### heading` |
| `Tag(text, color)` | inline code with a colour dot |
| `Metric(label, value)` | label and a bold number |
| `Table([Col(...)])` | a Markdown table |
| `Callout(text, kind)` | `> [!NOTE]`, `[!TIP]`, `[!WARNING]`... |
| `BarChart(title, labels, values)` | an SVG image as `data:image/svg+xml` |
| `Tabs([Tab(...)])` | `?tab=N` links, one tab shown |
| `Button(label, @OpenUrl(url))` | a link |
| `Button(label, action)` | `<gno-form exec="Click">` |
| `Input(...)`, `Select(...)` | `<gno-form exec="Type">` |

All text is escaped, so a program cannot inject links, images or HTML.
Only `http(s)://` and same-site links are drawn.

## The realm

`gno.land/r/gnoframe/frame` starts with a small demo program.

| Function | Who | What |
| --- | --- | --- |
| `Append(cur, chunk)` | owner | adds program text; the page draws it at once |
| `End(cur)` | owner | marks the stream complete |
| `Clear(cur)` | owner | forgets the program and everyone's state |
| `Type(cur, id, text)` | anyone | fills the input or select `id` for the caller |
| `Click(cur, id)` | anyone | runs the button `id`'s action for the caller |
| `Render(path)` | anyone | `""` a visitor's view, `u/<address>` that caller's view, `source` the program |

The owner is the account that deployed the realm. A control's `id` is its
statement name (`add` in `add = Button(...)`), or `#n` for an unnamed one.
Events sent to the host (`@ToAssistant`, custom actions) are kept per caller
and emitted as `OpenUIEvent` chain events, so an off-chain agent can answer
them.

## Install

You need Go 1.25 or newer and git.

```sh
git clone https://github.com/gnanam1990/gnoframe
cd gnoframe
go test ./...
go run ./cmd/conformance
```

To run the Gno side you need `gno`, `gnodev` and `gnokey`, built from the gno
repository. Gnoframe was checked against gno commit `b7190c08ceaa`:

```sh
git clone https://github.com/gnolang/gno
cd gno
git checkout b7190c08ceaa1c055993174bc11a5de78495bf35
go build -o ../bin/gno ./gnovm/cmd/gno
go build -o ../bin/gnokey ./gno.land/cmd/gnokey
cd contribs/gnodev && go build -o ../../../bin/gnodev .
```

Set `GNOROOT` to that gno folder, then run the Gno tests from `gno/`:

```sh
export GNOROOT=/path/to/gno
cd gno
gno test ./p/gnoframe/openui ./p/gnoframe/gnomd ./p/gnoframe/conformance ./r/gnoframe/frame
```

## Local demo with gnodev

`gno/gnowork.toml` makes `gno/` a workspace, so gnodev loads every Gnoframe
package when started there:

```sh
cd gno
gnodev local
```

Open <http://127.0.0.1:8888/r/gnoframe/frame>. Try the `Chart` and `Map`
tabs, and `:source` for the program.

gnodev deploys with its default local account `test1`, so `test1` owns the
realm. Add that account to `gnokey` with the mnemonic gnodev prints at start
(it is a public test key for local use only). Then stream a program of your
own:

```sh
call() { gnokey maketx call -pkgpath gno.land/r/gnoframe/frame -func "$@" \
  -gas-fee 10000000ugnot -gas-wanted 900000000 -broadcast \
  -chainid dev -remote 127.0.0.1:26657 test1; }
call Clear
call Append -args 'root = Stack([t, c])
t = Text("Streamed from gnokey", "heading")
c = Card("Live", [Text("part one'
# Reload the page: it says "Streaming" and already shows "part one".
call Append -args ' and part two")])
'
call End
```

And use the page as a visitor:

```sh
call Click -args add          # the demo's "Count a click" button
call Type -args name -args Ann
```

Then open `:u/<your address>` to see the page as you left it.

## Run the conformance

```sh
go run ./cmd/conformance          # the score and any failing case
go run ./cmd/conformance -v       # every case and every difference
go run ./cmd/conformance -strict  # exit 1 unless every case passes
```

After you change a `.gno` file in `gno/p/`, or the fixtures:

```sh
go run ./tools/gnosync      # refresh internal/ from the .gno files
go run ./tools/fixturegen   # refresh the Gno copy of the fixtures
```

Both take `-check`, which CI uses to fail when a copy is out of date.

## Limits

These are honest limits of this build, not plans.

- **No data tools on chain.** A `Query` or `Mutation` needs a tool to call. The
  realm has none, so a fetch fails as `tool-not-found`, the problem shows on
  the page, and a query shows its defaults.
- **Render cannot know who is looking.** gno.land queries carry no signer. The
  plain page is a visitor's view; each caller's view is at `:u/<address>`.
- **One form per control.** A gno.land exec form must name the function's
  parameters, so every input and button is its own small form. An OpenUI
  `Form` groups its inputs' values, but it is not submitted as one.
- **Every click and keystroke is a transaction.** In local tests a click used
  about 466 million gas, because the realm replays the whole program on each
  call. A page render used about 426 million of the 3 billion query gas.
- **Size caps.** A chunk is at most 8,000 bytes, a program 64,000 bytes, one
  caller's state 16,000 bytes, one kept event 2,000 bytes, at most 2,000
  callers with state until the owner clears the page, and a page about
  900,000 bytes (gno.land refuses
  query answers over 1 MiB).
- **Markdown cannot do everything.** Columns do not nest (an inner row becomes
  a column). Frames do not nest. A `Select` option shows its value, not its
  label. All `Tabs` on a page share the one `?tab=` parameter.
- **Close, not exact.** `@Sort` compares text with a simplified Unicode
  collation, and the `url` validation rule checks a scheme and a host rather
  than the full WHATWG parser. Both pass the fixtures.
- **The playground is a replay.** It runs the Go copy of the code, not the
  Gno VM, and its block heights count its own Appends. Its preview only
  approximates gnoweb, and its forms are drawn, not sent. It mirrors the
  realm's `Render` in Go, so a change to `frame.gno` must be made in
  `internal/playground` too (a test checks the strings still match).
- **Not on a public chain.** Gnoframe has only run in `gno test` and a local
  gnodev.
- **Windows.** `gno test` and gnodev work on Windows. But on Windows,
  `gno test` could not load `gno.land/p/nt/testutils/v0` from the examples:
  it tried to download it with a backslash path. So Gnoframe's tests import
  only Gno's standard library and Gnoframe's own packages.

## Licence

MIT, see `LICENSE`. Third-party notices, including the `openui-lang` crate
this ports and OpenUI's fixtures, are in `NOTICE.md`.

Built on [gno.land](https://gno.land).
