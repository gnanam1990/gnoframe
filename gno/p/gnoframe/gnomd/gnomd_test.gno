package gnomd

import (
	"strings"
	"testing"

	"gno.land/p/gnoframe/openui"
)

func render(t *testing.T, program string) string {
	t.Helper()
	lib := Library()
	rt := openui.NewRuntime(lib)
	rt.SetProgram(openui.Parse(program, lib), false)
	tree, _ := rt.Tree()
	if tree == nil {
		t.Fatal("no tree for: " + program)
	}
	return Render(tree, Options{Runtime: rt, Exec: true})
}

func has(t *testing.T, got, want string) {
	t.Helper()
	if !strings.Contains(got, want) {
		t.Errorf("missing %q in:\n%s", want, got)
	}
}

func hasNot(t *testing.T, got, want string) {
	t.Helper()
	if strings.Contains(got, want) {
		t.Errorf("unexpected %q in:\n%s", want, got)
	}
}

func TestRowStackBecomesColumns(t *testing.T) {
	got := render(t, `root = Stack([Text("a"), Text("b")], "row")`)
	has(t, got, "<gno-columns>\na\n\n<gno-columns-sep />\n\nb\n</gno-columns>")
}

func TestWideRowSplitsIntoGroupsOfFour(t *testing.T) {
	got := render(t, `root = Stack([Text("1"), Text("2"), Text("3"), Text("4"), Text("5")], "row")`)
	if strings.Count(got, "<gno-columns>") != 2 {
		t.Errorf("want two column groups:\n%s", got)
	}
}

func TestNestedRowStaysAColumn(t *testing.T) {
	got := render(t, `root = Stack([Stack([Text("x"), Stack([Text("y")], "row")], "column")], "row")`)
	if strings.Count(got, "<gno-columns>") != 1 {
		t.Errorf("columns must not nest:\n%s", got)
	}
}

func TestCardBecomesFrame(t *testing.T) {
	got := render(t, `root = Card("Hello", [Text("body")])`)
	has(t, got, "<gno-frame>\n#### Hello\n\nbody\n</gno-frame>")
}

func TestCardInCardIsNotAFrame(t *testing.T) {
	got := render(t, `root = Card("Out", [Card("In", [Text("x")])])`)
	if strings.Count(got, "<gno-frame>") != 1 {
		t.Errorf("frames must not nest:\n%s", got)
	}
}

func TestHeadingTagAndMetric(t *testing.T) {
	got := render(t, `root = Stack([Text("Title", "heading"), Tag("ok", "green"), Metric("Users", 42)])`)
	has(t, got, "### Title")
	has(t, got, "`🟢 ok`")
	has(t, got, "**42**")
	has(t, got, "Users")
}

func TestTableFromColumns(t *testing.T) {
	got := render(t, `root = Table([Col("Name", ["Ann", "Bo"]), Col("Age", [30])])`)
	has(t, got, "| Name | Age |\n| --- | --- |\n| Ann | 30 |\n| Bo |  |")
}

func TestTextIsEscaped(t *testing.T) {
	got := render(t, `root = Text("**not bold** [x](/r/evil) <b>")`)
	has(t, got, `\*\*not bold\*\* \[x\](/r/evil) &lt;b&gt;`)
}

func TestOpenUrlButtonIsALink(t *testing.T) {
	got := render(t, `root = Button("Docs", @OpenUrl("https://openui.com"))`)
	has(t, got, "[Docs](https://openui.com)")
}

func TestUnsafeUrlIsNotALink(t *testing.T) {
	got := render(t, `root = Button("Bad", @OpenUrl("javascript:alert(1)"))`)
	hasNot(t, got, "](javascript:")
}

func TestActionButtonIsAClickForm(t *testing.T) {
	got := render(t, "root = Stack([b])\nb = Button(\"Send\", @ToAssistant(\"hi\"))")
	has(t, got, `<gno-form exec="Click">`)
	has(t, got, `<gno-input name="id" value="b" readonly="true" description="Send" />`)
}

func TestInputIsATypeForm(t *testing.T) {
	got := render(t, "root = Stack([e])\ne = Input(\"email\", \"you@example.com\", $email)\n$email = \"a@b.co\"")
	has(t, got, `<gno-form exec="Type">`)
	has(t, got, `<gno-input name="id" value="e" readonly="true" description="email" />`)
	has(t, got, `<gno-input name="text" placeholder="you@example.com" value="a@b.co" />`)
}

func TestSelectIsATypeFormWithChoices(t *testing.T) {
	got := render(t, "root = Stack([s])\ns = Select(\"size\", [SelectItem(\"s\", \"Small\"), SelectItem(\"m\", \"Medium\")], $size)\n$size = \"m\"")
	has(t, got, `<gno-select name="text" value="s" />`)
	has(t, got, `<gno-select name="text" value="m" selected="true" />`)
}

func TestWithoutExecControlsAreReadOnly(t *testing.T) {
	lib := Library()
	rt := openui.NewRuntime(lib)
	rt.SetProgram(openui.Parse("root = Stack([b])\nb = Button(\"Send\")", lib), false)
	tree, _ := rt.Tree()
	got := Render(tree, Options{Runtime: rt})
	hasNot(t, got, "<gno-form")
	has(t, got, "Send")
}

func TestCalloutAndChart(t *testing.T) {
	got := render(t, `root = Stack([Callout("Careful", "warning"), BarChart("Sales", ["a", "b"], [1, 3])])`)
	has(t, got, "> [!WARNING]\n> Careful")
	has(t, got, "![Sales](data:image/svg+xml;utf8,")
	hasNot(t, got, "<svg") // the SVG is percent-encoded inside the link
}

func TestTabsShowTheChosenTab(t *testing.T) {
	lib := Library()
	rt := openui.NewRuntime(lib)
	rt.SetProgram(openui.Parse(`root = Tabs([Tab("One", [Text("first")]), Tab("Two", [Text("second")])])`, lib), false)
	tree, _ := rt.Tree()
	got := Render(tree, Options{Runtime: rt, Query: map[string]string{"tab": "1"}})
	has(t, got, "[One](?tab=0) | **Two**")
	has(t, got, "second")
	hasNot(t, got, "first")
}

func TestControlsFindByStatementOrNumber(t *testing.T) {
	lib := Library()
	rt := openui.NewRuntime(lib)
	rt.SetProgram(openui.Parse("root = Form(\"f\", [Input(\"a\"), b])\nb = Button(\"Go\")", lib), false)
	tree, _ := rt.Tree()
	c, ok := Find(tree, "#0")
	if !ok || c.Element.Name != "Input" || c.Form != "f" {
		t.Errorf("#0 = %v %v", ok, c)
	}
	c, ok = Find(tree, "b")
	if !ok || c.Element.Name != "Button" || c.Form != "f" {
		t.Errorf("b = %v %v", ok, c)
	}
}

func TestTagCannotBreakOutOfCode(t *testing.T) {
	got := render(t, "root = Tag(\"a`b\\n\\n<b>x</b>\")")
	has(t, got, "`a'b  <b>x</b>`")
}

func TestInputValueCannotEndTheForm(t *testing.T) {
	lib := Library()
	rt := openui.NewRuntime(lib)
	rt.SetProgram(openui.Parse("root = Stack([e])\ne = Input(\"q\", \"\", $q)\n$q = \"\"", lib), false)
	rt.Write("$q", openui.Str("x\r\r[click](https://evil.example)\n\n"))
	tree, _ := rt.Tree()
	got := Render(tree, Options{Runtime: rt, Exec: true})
	has(t, got, `value="x  [click](https://evil.example)  " />`)
}

func TestTitlesStayOnOneLine(t *testing.T) {
	got := render(t, "root = Card(\"a\\n\\n[x](/y)\", [Text(\"b\")])")
	has(t, got, "#### a  \\[x\\](/y)\n")
}

func TestSafeURL(t *testing.T) {
	good := []string{"https://openui.com/x?y=1", "http://a.b", "/r/demo"}
	bad := []string{"javascript:alert(1)", "//evil.com", "/\\evil.com", "/\r/evil.com", "data:text/html,x", "https://a b"}
	for _, u := range good {
		if !SafeURL(u) {
			t.Errorf("SafeURL(%q) = false", u)
		}
	}
	for _, u := range bad {
		if SafeURL(u) {
			t.Errorf("SafeURL(%q) = true", u)
		}
	}
}
