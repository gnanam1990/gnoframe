# Feasibility notes

Checked on 17 December 2026, on Windows 11 with Go 1.27.5, against gno commit
`b7190c08ceaa1c055993174bc11a5de78495bf35` (gnolang/gno, 17 December 2026).

## Do gno and gnodev run on this Windows PC?

Yes.

- `go build ./gnovm/cmd/gno` built `gno` in about 5 minutes. The gno module
  asks for Go 1.25.9 or newer.
- `contribs/gnodev` built in about 3 minutes, and `gno.land/cmd/gnokey` too.
- `gno test` needs `GNOROOT` set to the gno folder. With it, the gno example
  `r/demo/counter` passed, and so do all of Gnoframe's Gno tests.
- `gnodev local`, started in `gno/` (which has a `gnowork.toml`), loads the
  Gnoframe packages and serves the realm at
  `http://127.0.0.1:8888/r/gnoframe/frame`.
- Real transactions against gnodev worked with `gnokey maketx call`: `Click`,
  `Type`, `Clear`, `Append` and `End`. A page drawn between two `Append`s
  showed the first part of the program and a "Streaming" note.
- One Windows problem: `gno test` could not load
  `gno.land/p/nt/testutils/v0` from the examples folder. It tried to download
  it with a backslash path ("bad pkg path"). Gnoframe's tests avoid it.

So the plan B ("same code, two runtimes" under plain Go only) was not needed.
Gnoframe still keeps it: `tools/gnosync` copies the `.gno` files to `internal/`
so plain Go can test them fast, and CI checks the copy is current.

## Render gas and size limits

From `gno.land/pkg/sdk/vm` (`keeper.go`, `handler.go`) and gnoweb:

| Limit | Value |
| --- | --- |
| Query answer size (`MaxQueryOutputBytes`) | 1 MiB; a larger `Render` answer is refused |
| Query gas (`DefaultQueryMaxGas`) | 3,000,000,000 |
| Query allocation (`DefaultQueryMaxAlloc`) | 1,500,000,000 bytes |
| Query time | an optional wall-clock timeout (`SetQueryTimeout`) |
| gnoweb page size | 8 MiB of HTML, then it falls back to plain text |
| Transaction allocation (`maxAllocTx`) | 500,000,000 bytes |

Measured with Gnoframe:

| What | Gas |
| --- | --- |
| `Render("")` of the demo page (`gno test`) | about 426 million |
| One `Click` or `Type` transaction (gnodev) | about 466 million |
| One `Append` of a short chunk (gnodev) | about 10 million |
| All 71 conformance checks in one `gno test` | about 1.56 billion |

Gnoframe caps a chunk at 8,000 bytes, a program at 64,000 bytes, a caller's
state at 16,000 bytes and a page at about 900,000 bytes, to stay inside these.

## Which licence applies to the Gno code used?

- The gnolang/gno repository is under the **GNO Network General Public
  License** (a fork of the AGPL v3, "version 4", Copyright NewTendermint, LLC).
  It adds a "Strong Attribution" term: interfaces and promotional material
  built on it must show a link to gno.land. Its `tm2` folder has a different
  licence.
- Gnoframe copies no code from gnolang/gno and imports only Gno's standard
  library, so Gnoframe itself is under the **MIT** licence. The README and the
  realm page still link to gno.land, in the spirit of the attribution term.
- The parser and runtime port the Rust crate `openui-lang` 0.1.1 (MIT,
  Copyright 2026 Vinod Ponmanadiyil), which ports OpenUI's `lang-core` (MIT,
  Thesys Inc.). Both licences are in `licenses/`.
- The conformance fixtures are OpenUI's (MIT, Thesys Inc.), with their licence
  in `testdata/openui-1.0/LICENSE`.

This is not legal advice.
