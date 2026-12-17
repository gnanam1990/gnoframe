package frame

import (
	"strings"
	"testing"
)

var (
	alice = address("g1juz2yxmdsa6audkp6ep9vfv80c8p5u76e03vvh")
	bob   = address("g125em6arxsnj49vx35f0n0z34putv5ty3376fg5")
)

func reset() {
	owner = alice
	chunks = nil
	size = 0
	ended = false
	states = map[string]string{}
	events = map[string][]string{}
}

func mustPanic(t *testing.T, want string, f func()) {
	t.Helper()
	r := revive(f) // revive catches a panic that aborts a crossing call
	if r == nil {
		t.Fatal("no panic, want " + want)
	}
	msg, _ := r.(string)
	if err, ok := r.(error); ok {
		msg = err.Error()
	}
	if !strings.Contains(msg, want) {
		t.Fatal("panic " + msg + ", want " + want)
	}
}

func contains(t *testing.T, got, want string) {
	t.Helper()
	if !strings.Contains(got, want) {
		t.Errorf("missing %q in:\n%s", want, got)
	}
}

func lacks(t *testing.T, got, want string) {
	t.Helper()
	if strings.Contains(got, want) {
		t.Errorf("unexpected %q in:\n%s", want, got)
	}
}

func TestOnlyTheOwnerWrites(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(bob))
	mustPanic(t, "only the owner", func() { Append(cross(cur), "root = Text(\"x\")") })
	mustPanic(t, "only the owner", func() { End(cross(cur)) })
	mustPanic(t, "only the owner", func() { Clear(cross(cur)) })
}

func TestStreamsThenEnds(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	Append(cross(cur), "root = Stack([title, body])\ntitle = Text(\"Hel")
	page := Render("")
	contains(t, page, "Streaming")
	contains(t, page, "Hel")
	Append(cross(cur), "lo\", \"heading\")\nbody = Text(\"world\")\n")
	End(cross(cur))
	page = Render("")
	lacks(t, page, "Streaming")
	contains(t, page, "### Hello")
	contains(t, page, "world")
	mustPanic(t, "ended", func() { Append(cross(cur), "x = 1") })
}

const greeter = `root = Stack([name, hello, more])
name = Input("name", "Your name", $name)
hello = Text("Hello " + $name)
more = Button("Ask", @ToAssistant("Tell me more"))
$name = "stranger"
`

func TestStateIsKeptPerCaller(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	Append(cross(cur), greeter)
	End(cross(cur))
	Type(cross(cur), "name", "Ann")
	testing.SetRealm(testing.NewUserRealm(bob))
	Type(cross(cur), "name", "Bo")
	contains(t, Render("u/"+alice.String()), "Hello Ann")
	contains(t, Render("u/"+bob.String()), "Hello Bo")
	contains(t, Render(""), "Hello stranger")
	contains(t, Render("u/"+alice.String()), `value="Ann"`)
}

func TestClickRecordsTheEvent(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	Append(cross(cur), greeter)
	End(cross(cur))
	Click(cross(cur), "more")
	page := Render("u/" + alice.String())
	contains(t, page, "continue_conversation")
	contains(t, page, "Tell me more")
	lacks(t, Render("u/"+bob.String()), "Tell me more")
}

func TestClickRunsSetSteps(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	Append(cross(cur), "root = Stack([n, up])\nn = Metric(\"Count\", $count)\nup = Button(\"Add\", @Set($count, $count + 1))\n$count = 0\n")
	End(cross(cur))
	Click(cross(cur), "up")
	Click(cross(cur), "up")
	contains(t, Render("u/"+alice.String()), "**2**")
	contains(t, Render(""), "**0**")
}

func TestUnknownControlFails(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	Append(cross(cur), greeter)
	End(cross(cur))
	mustPanic(t, "no control", func() { Click(cross(cur), "nope") })
}

func TestClearStartsOver(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	Append(cross(cur), greeter)
	End(cross(cur))
	Type(cross(cur), "name", "Ann")
	Clear(cross(cur))
	page := Render("")
	lacks(t, page, "Hello")
	if len(states) != 0 {
		t.Error("Clear must forget every caller's state")
	}
}

func TestSourceAndTabs(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	Append(cross(cur), `root = Tabs([Tab("A", [Text("first")]), Tab("B", [Text("second")])])`)
	End(cross(cur))
	contains(t, Render("source"), "Tabs([Tab(")
	contains(t, Render("?tab=1"), "second")
	contains(t, Render("u/"+alice.String()+"?tab=1"), "second")
}

func TestDemoRenders(t *testing.T) {
	reset()
	loadDemo()
	page := Render("")
	contains(t, page, "<gno-frame>\n#### Gnoframe")
	contains(t, page, "<gno-columns>")
	contains(t, page, "Hello, FRIEND!")
	contains(t, page, `<gno-form exec="Click">`)
	contains(t, page, `<gno-form exec="Type">`)
	lacks(t, page, "[!WARNING]")
	if len(page) > 64000 {
		t.Error("the demo page should stay small")
	}
}

func TestTypeNeedsAnInput(cur realm, t *testing.T) {
	reset()
	testing.SetRealm(testing.NewUserRealm(alice))
	Append(cross(cur), greeter)
	End(cross(cur))
	mustPanic(t, "Type needs an Input", func() { Type(cross(cur), "more", "x") })
}
