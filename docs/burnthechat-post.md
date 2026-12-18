# Gnoframe: OpenUI Lang, drawn by a gno.land realm

**Track:** Renderer

**In one line:** stream OpenUI Lang into a Gno realm a chunk at a time, and
its `Render` draws it as gno.land Markdown, with forms that call the realm and
a separate `$state` for every caller.

## What it is

- A port of the OpenUI Lang parser, evaluator and runtime to Gno (the Go-like
  language of gno.land smart contracts), from the MIT Rust crate
  `openui-lang`.
- A renderer from the element tree to gno.land Markdown: rows become
  `<gno-columns>`, cards become `<gno-frame>`, tables become Markdown tables,
  charts become SVG images, and buttons and inputs become `<gno-form>`s.
- A demo realm, `gno.land/r/gnoframe/frame`, with `Append(chunk)`, `End()`,
  `Click(id)`, `Type(id, text)` and `Render(path)`.

## Conformance

- Level 1: **59/59**
- Level 2: **12/12**

The same code scores the same in Go (`go run ./cmd/conformance`) and inside
the Gno VM (`gno test ./p/gnoframe/conformance`).

## Install

```sh
git clone https://github.com/gnanam1990/gnoframe
cd gnoframe
go test ./...
go run ./cmd/conformance
```

For the realm, build `gno`, `gnodev` and `gnokey` from gnolang/gno, then:

```sh
cd gno
gnodev local
# open http://127.0.0.1:8888/r/gnoframe/frame
```

The README has the full steps, the `gnokey` commands to stream a program,
and the limits.

## Honest limits

No data tools on chain (queries show their defaults), each control is its own
form, every click is a transaction, and it has only run in `gno test` and a
local gnodev, never on a public chain.

## Video script (about 1 minute)

| Time | On screen | Voice |
| --- | --- | --- |
| 0:00 | Title card: "Gnoframe" | "Gnoframe renders OpenUI Lang inside a gno.land realm." |
| 0:05 | Terminal: `go run ./cmd/conformance` prints `Level 1: 59/59, Level 2: 12/12` | "It passes all 59 level-one and all 12 level-two conformance cases." |
| 0:12 | Terminal: `gno test ./p/gnoframe/conformance` passes | "And the same code passes them again inside the Gno VM." |
| 0:20 | Browser: the demo page in local gnodev, scrolling past the frame, the metrics row and the tabs | "Render turns the element tree into gno.land Markdown: columns, frames, tables, alerts." |
| 0:28 | Click the Chart tab, then the Map tab | "Charts are SVG images; tabs are plain links." |
| 0:33 | Terminal: `gnokey ... Clear`, then `Append` with half a program | "The owner streams a program in, a chunk at a time." |
| 0:38 | Browser reload: "Streaming" note and "part one" | "The page draws what has arrived so far." |
| 0:43 | Terminal: the second `Append` and `End`; browser reload shows the full card | "When the stream ends, the page is complete." |
| 0:48 | Terminal: `Click -args add` twice; browser at `:u/<address>` shows "Your clicks 2" | "Buttons and inputs are transactions. Your state is kept under your address." |
| 0:56 | README "Limits" section | "No tools on chain yet, and each click is a transaction. It's all in the README." |
| 1:00 | End card: repository link | "Gnoframe. Built on gno.land." |
