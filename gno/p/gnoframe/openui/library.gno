package openui

import "strings"

// A component library (prompt.md section 2, the LibrarySpec): each
// component's positional params and their JSON Schemas, the library's
// functions and actions, and the built-ins every library has. Schemas are
// kept as Values (objects read from JSON).

// Param is one positional param of a component, function or action.
type Param struct {
	Name     string
	Required bool
	Default  *Value // the schema's default
	Schema   *Value // a JSON Schema object, or nil
	Bindable bool   // takes a $name two-way ($binding<...> in its signature)
}

// CallKind says whether a call computes a value or acts.
type CallKind int

const (
	KindFunction CallKind = iota
	KindAction
)

// CallDef is a call the runtime knows: a built-in, or a library function or
// action.
type CallDef struct {
	Kind         CallKind
	Params       []Param
	Builtin      bool
	Lazy         bool   // reads its args unevaluated (@Each, @Run, @Set, @Reset, Action)
	ParamsSchema *Value // a library call's params as one object schema
	Returns      *Value
}

// Component is a component's params in positional order.
type Component struct {
	Params      []Param
	Description string
	Signature   string
}

// Library is what a program may call.
type Library struct {
	ID         string
	Version    string
	Root       string // the component a fallback entry calls, or ""
	compNames  []string
	components map[string]*Component
	callNames  []string
	calls      map[string]*CallDef
}

var builtinFunctionNames = []string{"Count", "First", "Last", "Sum", "Avg", "Min", "Max", "Sort", "Filter", "Round", "Abs", "Floor", "Ceil", "Each"}

var builtinFunctionParams = [][]string{
	{"array"}, {"array"}, {"array"}, {"numbers"}, {"numbers"}, {"numbers"}, {"numbers"},
	{"array", "field", "direction"}, {"array", "field", "operator", "value"},
	{"number", "decimals"}, {"number"}, {"number"}, {"number"}, {"array", "varName", "template"},
}

var builtinActionNames = []string{"Run", "ToAssistant", "OpenUrl", "Set", "Reset"}

var builtinActionParams = [][]string{{"ref"}, {"message", "context"}, {"url"}, {"variable", "value"}, {"variable"}}

func isLazy(name string) bool {
	switch name {
	case "Each", "Run", "Set", "Reset", "Action":
		return true
	}
	return false
}

func builtinDef(kind CallKind, names []string, name string) *CallDef {
	params := make([]Param, 0, len(names))
	for _, n := range names {
		params = append(params, Param{Name: n})
	}
	return &CallDef{Kind: kind, Params: params, Builtin: true, Lazy: isLazy(name)}
}

// IsBuiltin reports a built-in function, a built-in action, or Action.
func IsBuiltin(name string) bool {
	if name == "Action" {
		return true
	}
	for _, n := range builtinFunctionNames {
		if n == name {
			return true
		}
	}
	for _, n := range builtinActionNames {
		if n == name {
			return true
		}
	}
	return false
}

// IsReserved reports Query or Mutation.
func IsReserved(name string) bool { return name == "Query" || name == "Mutation" }

func (l *Library) addCall(name string, def *CallDef) {
	if _, ok := l.calls[name]; !ok {
		l.callNames = append(l.callNames, name)
	}
	l.calls[name] = def
}

func newLibrary() *Library {
	l := &Library{components: map[string]*Component{}, calls: map[string]*CallDef{}}
	for i, n := range builtinFunctionNames {
		l.addCall(n, builtinDef(KindFunction, builtinFunctionParams[i], n))
	}
	for i, n := range builtinActionNames {
		l.addCall(n, builtinDef(KindAction, builtinActionParams[i], n))
	}
	action := builtinDef(KindAction, []string{"steps"}, "Action")
	action.Params[0].Required = true
	l.addCall("Action", action)
	return l
}

// Builtins is a library with the built-ins alone.
func Builtins() *Library { return newLibrary() }

// LibraryFromJSON reads a LibrarySpec from its JSON text.
func LibraryFromJSON(text string) (*Library, error) {
	spec, err := ParseJSON(text)
	if err != nil {
		return nil, err
	}
	return LibraryFromSpec(spec), nil
}

func getMap(v Value, key string) *Map {
	if v.K != KMap {
		return nil
	}
	x := v.M.At(key)
	if x.K != KMap {
		return nil
	}
	return x.M
}

func getStr(v Value, key string) (string, bool) {
	if v.K != KMap {
		return "", false
	}
	x := v.M.At(key)
	if x.K != KStr {
		return "", false
	}
	return x.S, true
}

// bindableNames finds "name: $binding<" and "name?: $binding<" in a signature.
func bindableNames(sig string) map[string]bool {
	out := map[string]bool{}
	marker := ": $binding<"
	from := 0
	for {
		at := strings.Index(sig[from:], marker)
		if at < 0 {
			return out
		}
		at += from
		end := at
		if end > 0 && sig[end-1] == '?' {
			end--
		}
		start := end
		for start > 0 && wordByte(sig[start-1]) {
			start--
		}
		if start < end {
			out[sig[start:end]] = true
		}
		from = at + len(marker)
	}
}

func isZodLazy(name string) bool {
	if !strings.HasPrefix(name, "__schema") || len(name) == len("__schema") {
		return false
	}
	for i := len("__schema"); i < len(name); i++ {
		if !isDigit(name[i]) {
			return false
		}
	}
	return true
}

// LibraryFromSpec builds a library from a LibrarySpec, its keys in
// positional order.
func LibraryFromSpec(spec Value) *Library {
	l := newLibrary()
	schema := spec
	if s := spec.M.At("schema"); spec.K == KMap && s.K == KMap {
		schema = s
	}
	signatures := getMap(spec, "components")
	defs := getMap(schema, "$defs")
	if defs == nil {
		defs = NewMap()
	}
	props := getMap(schema, "properties")
	actions := getMap(schema, "actions")
	if actions == nil {
		actions = NewMap()
	}
	functions := getMap(schema, "functions")
	if functions == nil {
		functions = NewMap()
	}
	actionNames := map[string]bool{"ActionExpression": true, "OpenUrl": true, "ToAssistant": true}
	for _, k := range actions.Keys() {
		actionNames[k] = true
	}
	// Action shapes and named prop types are data, never components.
	data := map[string]Value{}
	for _, name := range defs.Keys() {
		if isZodLazy(name) {
			continue
		}
		isData := false
		if props != nil {
			isData = !props.Has(name)
		} else {
			isData = actionNames[name]
		}
		if isData {
			data["#/$defs/"+name] = defs.At(name)
		}
	}
	for _, name := range defs.Keys() {
		skip := false
		if props != nil {
			skip = !props.Has(name)
		} else {
			_, skip = data["#/$defs/"+name]
		}
		if skip {
			continue
		}
		def := defs.At(name)
		info := Null()
		if signatures != nil {
			info = signatures.At(name)
		}
		sig, _ := getStr(info, "signature")
		bindable := bindableNames(sig)
		params := compileParams(def, data)
		for i := range params {
			params[i].Bindable = bindable[params[i].Name]
		}
		desc, ok := getStr(def, "description")
		if !ok {
			desc, _ = getStr(info, "description")
		}
		l.compNames = append(l.compNames, name)
		l.components[name] = &Component{Params: params, Description: desc, Signature: sig}
	}
	addLibraryCalls := func(m *Map, kind CallKind) {
		for _, name := range m.Keys() {
			f := m.At(name)
			p := Null()
			if f.K == KMap {
				p = f.M.At("params")
			}
			def := &CallDef{Kind: kind, Params: compileParams(p, data)}
			pc := p
			def.ParamsSchema = &pc
			if f.K == KMap {
				if r, ok := f.M.Get("returns"); ok {
					rc := r
					def.Returns = &rc
				}
			}
			l.addCall(name, def)
		}
	}
	addLibraryCalls(functions, KindFunction)
	addLibraryCalls(actions, KindAction)
	l.ID, _ = getStr(spec, "id")
	l.Version, _ = getStr(spec, "version")
	l.Root, _ = getStr(spec, "root")
	return l
}

func compileParams(def Value, data map[string]Value) []Param {
	props := getMap(def, "properties")
	required := map[string]bool{}
	if def.K == KMap {
		if r := def.M.At("required"); r.K == KList {
			for _, x := range r.L {
				if x.K == KStr {
					required[x.S] = true
				}
			}
		}
	}
	out := []Param{}
	if props == nil {
		return out
	}
	for _, key := range props.Keys() {
		s := props.At(key)
		if len(data) > 0 {
			s = inlineRefs(s, data, []string{})
		}
		sc := s
		out = append(out, Param{Name: key, Required: required[key], Default: DefaultOf(s), Schema: &sc})
	}
	return out
}

// inlineRefs replaces { $ref: "#/$defs/Shape", ... } with that shape's body
// plus the keys beside the $ref, so action slots and named prop types check
// as inline schemas. A shape that refers to itself stays a $ref.
func inlineRefs(node Value, data map[string]Value, inlining []string) Value {
	switch node.K {
	case KMap:
		if r, ok := node.M.Get("$ref"); ok && r.K == KStr {
			body, found := data[r.S]
			if !found {
				return node
			}
			for _, i := range inlining {
				if i == r.S {
					return node
				}
			}
			inner := inlineRefs(body, data, append(append([]string{}, inlining...), r.S))
			out := NewMap()
			if inner.K == KMap {
				out = inner.M.Clone()
			}
			for _, k := range node.M.Keys() {
				if k != "$ref" {
					out.Set(k, node.M.At(k))
				}
			}
			return MapValue(out)
		}
		out := NewMap()
		for _, k := range node.M.Keys() {
			out.Set(k, inlineRefs(node.M.At(k), data, inlining))
		}
		return MapValue(out)
	case KList:
		items := make([]Value, 0, len(node.L))
		for _, it := range node.L {
			items = append(items, inlineRefs(it, data, inlining))
		}
		return List(items)
	}
	return node
}

// DefaultOf is a schema fragment's default.
func DefaultOf(schema Value) *Value {
	if schema.K != KMap {
		return nil
	}
	if d, ok := schema.M.Get("default"); ok {
		return &d
	}
	return nil
}

// Component finds a component.
func (l *Library) Component(name string) *Component { return l.components[name] }

// ComponentNames lists the components in order.
func (l *Library) ComponentNames() []string { return l.compNames }

// Call finds a built-in, or one of the library's functions or actions.
func (l *Library) Call(name string) *CallDef { return l.calls[name] }

// Function finds one of the library's own functions.
func (l *Library) Function(name string) *CallDef {
	d := l.calls[name]
	if d != nil && !d.Builtin && d.Kind == KindFunction {
		return d
	}
	return nil
}

// Action finds one of the library's own actions.
func (l *Library) Action(name string) *CallDef {
	d := l.calls[name]
	if d != nil && !d.Builtin && d.Kind == KindAction {
		return d
	}
	return nil
}
