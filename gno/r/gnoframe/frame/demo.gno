package frame

// demoChunks is the program the realm starts with, cut into the pieces a
// model would stream. The owner can Clear it and stream their own.
var demoChunks = []string{
	"root = Stack([intro, stats, tabs, note])\n",
	"intro = Card(\"Gnoframe\", [Text(\"OpenUI Lang, drawn by a Gno realm\", \"heading\"), Text(\"Each button and input below is a transaction. Your own $state is kept under your address.\")])\n",
	"stats = Stack([Metric(\"Level 1 cases passed\", 59), Metric(\"Level 2 cases passed\", 12), Metric(\"Your clicks\", $clicks)], \"row\")\n",
	"tabs = Tabs([Tab(\"Try it\", [hello]), Tab(\"Chart\", [chart]), Tab(\"Map\", [map])])\n",
	"hello = Card(\"Say hello\", [name, greet, add, ask])\n",
	"name = Input(\"name\", \"Your name\", $name)\n",
	"greet = Text(\"Hello, \" + @Upper($name) + \"!\")\n",
	"add = Button(\"Count a click\", @Set($clicks, $clicks + 1))\n",
	"ask = Button(\"Ask the assistant\", @ToAssistant(\"Explain Gnoframe in one line\"))\n",
	"chart = BarChart(\"Components by kind\", [\"Layout\", \"Text\", \"Input\", \"Data\"], [4, 3, 4, 3])\n",
	"map = Table([Col(\"OpenUI\", [\"Stack row\", \"Card\", \"Table\", \"BarChart\", \"Button\", \"Input\"]), Col(\"gno.land Markdown\", [\"gno-columns\", \"gno-frame\", \"table\", \"SVG image\", \"gno-form exec=Click\", \"gno-form exec=Type\"])])\n",
	"note = Callout(\"Open :u/<your address> to see the page as you left it, and :source for the program.\", \"tip\")\n",
	"$name = \"friend\"\n",
	"$clicks = 0\n",
}

func loadDemo() {
	for _, c := range demoChunks {
		chunks = append(chunks, c)
		size += len(c)
	}
	ended = true
}
