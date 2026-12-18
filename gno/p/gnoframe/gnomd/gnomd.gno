// Package gnomd draws an OpenUI element tree as gno.land Markdown: rows as
// <gno-columns>, cards as <gno-frame>, tables as Markdown tables, callouts
// as alerts, charts as SVG images, and buttons and inputs as <gno-form>s
// that call the realm's Click and Type functions.
package gnomd

import (
	"strconv"
	"strings"

	"gno.land/p/gnoframe/openui"
)

// MaxColumns is how many columns gno.land draws side by side.
const MaxColumns = 4

// MaxOutput keeps a page under gno.land's 1 MiB query limit, with room to
// spare.
const MaxOutput = 900000

// Options say how to draw.
type Options struct {
	// Runtime gives inputs their current values (nil: empty).
	Runtime *openui.Runtime
	// Exec draws buttons and inputs as <gno-form exec="Click|Type">; without
	// it they are read-only text.
	Exec bool
	// Query is the page's query (?tab=1).
	Query map[string]string
}

type drawer struct {
	opt      Options
	ctl      map[*openui.Element]Control
	inColumn bool
	inFrame  bool
}

// Render draws the tree.
func Render(root *openui.Element, opt Options) string {
	if root == nil {
		return ""
	}
	d := &drawer{opt: opt, ctl: map[*openui.Element]Control{}}
	for _, c := range Controls(root) {
		d.ctl[c.Element] = c
	}
	out := d.element(root)
	if len(out) > MaxOutput {
		cut := MaxOutput
		for cut > 0 && out[cut]&0xC0 == 0x80 {
			cut--
		}
		out = out[:cut] + "\n\n> [!CAUTION]\n> The page is too large for gno.land; the rest is left out.\n"
	}
	return out
}

func prop(el *openui.Element, k string) openui.Value { return el.Props.At(k) }

func text(el *openui.Element, k string) string {
	v := prop(el, k)
	if v.IsNull() {
		return ""
	}
	return openui.ToString(v)
}

func (d *drawer) children(v openui.Value) []string {
	out := []string{}
	switch v.K {
	case openui.KElem:
		if s := d.element(v.E); s != "" {
			out = append(out, s)
		}
	case openui.KList:
		for _, it := range v.L {
			out = append(out, d.children(it)...)
		}
	case openui.KStr, openui.KNum, openui.KBool:
		out = append(out, Escape(openui.ToString(v)))
	}
	return out
}

func (d *drawer) block(v openui.Value) string { return strings.Join(d.children(v), "\n\n") }

func (d *drawer) element(el *openui.Element) string {
	switch el.Name {
	case "Stack":
		return d.stack(el)
	case "Card":
		return d.card(el)
	case "Text":
		if text(el, "variant") == "heading" {
			return "### " + Line(text(el, "text"))
		}
		return Escape(text(el, "text"))
	case "Tag":
		return "`" + tagDot(text(el, "color")) + codeText(text(el, "text")) + "`"
	case "Metric":
		return Line(text(el, "label")) + "  \n**" + Line(text(el, "value")) + "**"
	case "Button":
		return d.button(el)
	case "Form":
		return d.block(prop(el, "children"))
	case "Input":
		return d.input(el)
	case "Select":
		return d.selectBox(el)
	case "SelectItem":
		return "- " + Line(text(el, "label"))
	case "Table":
		return table(el)
	case "Col":
		return column(el)
	case "Callout":
		return callout(el)
	case "BarChart":
		return BarChart(text(el, "title"), prop(el, "labels"), prop(el, "values"))
	case "Tabs":
		return d.tabs(el)
	case "Tab":
		return "#### " + Line(text(el, "label")) + "\n\n" + d.block(prop(el, "children"))
	}
	// A component this renderer does not know: its text props, plainly.
	parts := []string{}
	for _, k := range el.Props.Keys() {
		v := el.Props.At(k)
		if v.K == openui.KStr || v.K == openui.KNum {
			parts = append(parts, Escape(openui.ToString(v)))
		} else {
			parts = append(parts, d.children(v)...)
		}
	}
	return strings.Join(parts, "\n\n")
}

func (d *drawer) stack(el *openui.Element) string {
	kids := prop(el, "children")
	if text(el, "direction") != "row" || d.inColumn {
		return d.block(kids)
	}
	d.inColumn = true
	cells := d.children(kids)
	d.inColumn = false
	if len(cells) == 0 {
		return ""
	}
	groups := []string{}
	for start := 0; start < len(cells); start += MaxColumns {
		end := start + MaxColumns
		if end > len(cells) {
			end = len(cells)
		}
		groups = append(groups, "<gno-columns>\n"+
			strings.Join(cells[start:end], "\n\n<gno-columns-sep />\n\n")+"\n</gno-columns>")
	}
	return strings.Join(groups, "\n\n")
}

func (d *drawer) card(el *openui.Element) string {
	title := "#### " + Line(text(el, "title"))
	if d.inFrame {
		return title + "\n\n" + d.block(prop(el, "children"))
	}
	d.inFrame = true
	body := d.block(prop(el, "children"))
	d.inFrame = false
	out := "<gno-frame>\n" + title
	if body != "" {
		out += "\n\n" + body
	}
	return out + "\n</gno-frame>"
}

func tagDot(color string) string {
	switch color {
	case "green":
		return "🟢 "
	case "red":
		return "🔴 "
	case "gray":
		return "⚪ "
	}
	return ""
}

// attr quotes an attribute value.
func attr(s string) string {
	s = strings.ReplaceAll(s, "&", "&amp;")
	s = strings.ReplaceAll(s, "\"", "&quot;")
	s = strings.ReplaceAll(s, "<", "&lt;")
	s = strings.ReplaceAll(s, ">", "&gt;")
	return noControls(s)
}

func (d *drawer) idInput(el *openui.Element, description string) string {
	return "  <gno-input name=\"id\" value=\"" + attr(d.ctl[el].ID) + "\" readonly=\"true\" description=\"" +
		attr(description) + "\" />\n"
}

func (d *drawer) button(el *openui.Element) string {
	label := text(el, "label")
	action := prop(el, "action")
	if action.K == openui.KPlan && len(action.P.Steps) == 1 && action.P.Steps[0].K == openui.StepOpenUrl {
		if u := action.P.Steps[0].URL; SafeURL(u) {
			return "[" + Line(label) + "](" + u + ")"
		}
	}
	if !d.opt.Exec {
		return "**" + Line(label) + "**"
	}
	return "<gno-form exec=\"Click\">\n" + d.idInput(el, label) + "</gno-form>"
}

// current is an input's value now.
func (d *drawer) current(el *openui.Element) string {
	rt := d.opt.Runtime
	if rt == nil {
		return ""
	}
	v := prop(el, "value")
	if v.K == openui.KBind {
		got, _ := rt.Store().Get(v.S)
		if got.K == openui.KMap && got.M.Has("value") {
			got = got.M.At("value")
		}
		if got.IsNull() {
			return ""
		}
		return openui.ToString(got)
	}
	if v.K == openui.KStr {
		return v.S
	}
	got := rt.Field(d.ctl[el].Form, text(el, "name"))
	if got.IsNull() {
		return ""
	}
	return openui.ToString(got)
}

func (d *drawer) input(el *openui.Element) string {
	name, value := text(el, "name"), d.current(el)
	if !d.opt.Exec {
		return "**" + Escape(name) + ":** " + Escape(value)
	}
	field := "  <gno-input name=\"text\""
	if p := text(el, "placeholder"); p != "" {
		field += " placeholder=\"" + attr(p) + "\""
	}
	if value != "" {
		field += " value=\"" + attr(value) + "\""
	}
	return "<gno-form exec=\"Type\">\n" + d.idInput(el, name) + field + " />\n</gno-form>"
}

func (d *drawer) selectBox(el *openui.Element) string {
	name, value := text(el, "name"), d.current(el)
	items := prop(el, "items")
	if !d.opt.Exec {
		return "**" + Escape(name) + ":** " + Escape(value)
	}
	out := "<gno-form exec=\"Type\">\n" + d.idInput(el, name)
	if items.K == openui.KList {
		for _, it := range items.L {
			if it.K != openui.KElem {
				continue
			}
			v := text(it.E, "value")
			out += "  <gno-select name=\"text\" value=\"" + attr(v) + "\""
			if v == value && value != "" {
				out += " selected=\"true\""
			}
			out += " />\n"
		}
	}
	return out + "</gno-form>"
}

func cell(v openui.Value) string {
	switch v.K {
	case openui.KNull:
		return ""
	case openui.KStr, openui.KNum, openui.KBool:
		return strings.ReplaceAll(Escape(openui.ToString(v)), "\n", " ")
	case openui.KElem:
		return cell(v.E.Props.At("text"))
	}
	return Escape(openui.ToJSON(v))
}

func table(el *openui.Element) string {
	cols := prop(el, "columns")
	if cols.K != openui.KList || len(cols.L) == 0 {
		return ""
	}
	heads, seps := []string{}, []string{}
	data := [][]openui.Value{}
	rows := 0
	for _, c := range cols.L {
		if c.K != openui.KElem {
			continue
		}
		heads = append(heads, Line(text(c.E, "label")))
		seps = append(seps, "---")
		d := prop(c.E, "data")
		list := []openui.Value{}
		if d.K == openui.KList {
			list = d.L
		}
		data = append(data, list)
		if len(list) > rows {
			rows = len(list)
		}
	}
	lines := []string{"| " + strings.Join(heads, " | ") + " |", "| " + strings.Join(seps, " | ") + " |"}
	for r := 0; r < rows; r++ {
		cells := make([]string, len(data))
		for i, list := range data {
			if r < len(list) {
				cells[i] = cell(list[r])
			}
		}
		lines = append(lines, "| "+strings.Join(cells, " | ")+" |")
	}
	return strings.Join(lines, "\n")
}

func column(el *openui.Element) string {
	out := "**" + Line(text(el, "label")) + "**"
	if d := prop(el, "data"); d.K == openui.KList {
		for _, x := range d.L {
			out += "\n- " + cell(x)
		}
	}
	return out
}

func callout(el *openui.Element) string {
	kind := strings.ToUpper(text(el, "kind"))
	switch kind {
	case "TIP", "IMPORTANT", "WARNING", "CAUTION":
	default:
		kind = "NOTE"
	}
	lines := strings.Split(Escape(text(el, "text")), "\n")
	return "> [!" + kind + "]\n> " + strings.Join(lines, "\n> ")
}

func (d *drawer) tabs(el *openui.Element) string {
	items := prop(el, "items")
	if items.K != openui.KList || len(items.L) == 0 {
		return ""
	}
	chosen := 0
	if q, ok := d.opt.Query["tab"]; ok {
		if n, err := strconv.Atoi(q); err == nil && n >= 0 && n < len(items.L) {
			chosen = n
		}
	}
	links := []string{}
	for i, it := range items.L {
		label := ""
		if it.K == openui.KElem {
			label = Line(text(it.E, "label"))
		}
		if i == chosen {
			links = append(links, "**"+label+"**")
		} else {
			links = append(links, "["+label+"](?tab="+strconv.Itoa(i)+")")
		}
	}
	out := strings.Join(links, " | ")
	if it := items.L[chosen]; it.K == openui.KElem {
		if body := d.block(prop(it.E, "children")); body != "" {
			out += "\n\n" + body
		}
	}
	return out
}

// Escape makes text safe to show as Markdown: no markup, links or HTML.
func Escape(s string) string {
	var b strings.Builder
	for _, r := range s {
		switch r {
		case '\\', '*', '_', '`', '[', ']', '|', '#', '~':
			b.WriteByte('\\')
			b.WriteRune(r)
		case '<':
			b.WriteString("&lt;")
		case '>':
			b.WriteString("&gt;")
		case '&':
			b.WriteString("&amp;")
		default:
			b.WriteRune(r)
		}
	}
	return b.String()
}

// SafeURL accepts http(s) links and paths on the same site.
func SafeURL(u string) bool {
	if strings.ContainsAny(u, " ()<>\"'`\\") || noControls(u) != u {
		return false
	}
	lower := strings.ToLower(u)
	return strings.HasPrefix(lower, "https://") || strings.HasPrefix(lower, "http://") ||
		(strings.HasPrefix(u, "/") && !strings.HasPrefix(u, "//"))
}

// codeText makes text safe inside an inline code span: no backtick to close
// it early, and no line break to end the paragraph it sits in.
func codeText(s string) string {
	return noControls(strings.ReplaceAll(s, "`", "'"))
}

// noControls turns every control character (line breaks included) into a
// space, so text cannot end the line or the HTML block it sits in.
func noControls(s string) string {
	var b strings.Builder
	for _, r := range s {
		if r < 0x20 || r == 0x7f {
			b.WriteByte(' ')
		} else {
			b.WriteRune(r)
		}
	}
	return b.String()
}

// Line is Escape on one line: for titles, labels and headings.
func Line(s string) string { return noControls(Escape(s)) }
