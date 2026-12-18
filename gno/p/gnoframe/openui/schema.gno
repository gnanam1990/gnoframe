package openui

import (
	"strconv"
	"strings"
)

// Errors (spec 8) and checking values against a param's JSON Schema
// (spec 8.2, 8.4), with the edge rule: a schema default steps in, an
// optional prop or a list item is left out, a required one makes its parent
// invalid.

// Problem is the error object of spec 8.3.
type Problem struct {
	Source      string // parser, runtime, query, mutation
	Code        string
	StatementID string
	Component   string
	Path        string
	Message     string
	Hint        string
	ToolName    string
	Warning     bool // the page renders through it (a fallback entry)
}

// Fatal reports an error after which nothing renders.
func (p Problem) Fatal() bool {
	return (p.Code == "no-root" || p.Code == "parse-failed" || p.Code == "parse-exception") && !p.Warning
}

// ToValue is the error object as JSON-ready data.
func (p Problem) ToValue() Value {
	m := NewMap()
	m.Set("source", Str(p.Source))
	m.Set("code", Str(p.Code))
	if p.StatementID != "" {
		m.Set("statementId", Str(p.StatementID))
	}
	if p.Component != "" {
		m.Set("component", Str(p.Component))
	}
	if p.Path != "" {
		m.Set("path", Str(p.Path))
	}
	m.Set("message", Str(p.Message))
	if p.Hint != "" {
		m.Set("hint", Str(p.Hint))
	}
	if p.ToolName != "" {
		m.Set("toolName", Str(p.ToolName))
	}
	if p.Warning {
		m.Set("severity", Str("warning"))
	}
	return MapValue(m)
}

// Issue kinds.
const (
	issueTypeMismatch = iota
	issueMissingRequired
	issueNullRequired
	issueUnknownComponent
	issueInlineReserved
	issueExcessArgs
	issueUnknownFunction
	issueQueryCycle
	issueNoRoot
	issueTooDeep
	issueTooLarge
)

// NoRoot reasons.
const (
	noRootMissing = iota
	noRootNotComponent
	noRootFallback
)

// issue is a problem being reported.
type issue struct {
	kind      int
	expected  string
	actual    string
	signature string
	available []string
	declared  int
	got       int
	cycle     []string
	reason    int
}

// Report collects problems, each naming the statement being worked on.
type Report struct {
	Errors  []Problem
	Current string
	Partial bool // text that may still grow: enum checks and required keys wait
}

func (r *Report) push(component, path string, is issue) {
	code, message, hint := describe(component, path, is)
	p := Problem{Source: "parser", Code: code, Message: message, Hint: hint}
	p.StatementID = r.Current
	p.Component = component
	p.Path = path
	p.Warning = is.kind == issueNoRoot && is.reason == noRootFallback
	r.Errors = append(r.Errors, p)
}

func describe(component, path string, is issue) (string, string, string) {
	switch is.kind {
	case issueTypeMismatch:
		return "type-mismatch", "field \"" + path + "\" expects " + is.expected + " but got " + is.actual, ""
	case issueMissingRequired:
		return "missing-required", "missing required field \"" + path + "\"", is.signature
	case issueNullRequired:
		return "null-required", "required field \"" + path + "\" cannot be null", is.signature
	case issueUnknownComponent:
		hint := ""
		if len(is.available) > 0 {
			hint = "Available components: " + strings.Join(is.available, ", ")
		}
		return "unknown-component", "Unknown component \"" + component + "\": not in the library", hint
	case issueInlineReserved:
		return "inline-reserved", component + "() must be a statement of its own (name = " + component + "(...)), not used inline as a value", ""
	case issueExcessArgs:
		return "excess-args", component + " takes " + strconv.Itoa(is.declared) + " arg(s), got " + strconv.Itoa(is.got) +
			" (" + strconv.Itoa(is.got-is.declared) + " excess dropped)", ""
	case issueUnknownFunction:
		return "unknown-function", "Unknown function \"@" + component + "\": not a built-in or action. The call evaluates to null", ""
	case issueQueryCycle:
		return "query-cycle", "Queries " + strings.Join(is.cycle, ", ") + " read each other's results, so none of them can run first. They do not run", ""
	case issueNoRoot:
		msg := ""
		switch {
		case is.reason == noRootNotComponent:
			msg = "root does not evaluate to a component"
		case is.reason == noRootFallback:
			msg = "No root statement. Rendering the first statement that calls the root component " + component
		case component == "":
			msg = "No root statement"
		default:
			msg = "No root statement, and no statement calls the root component " + component
		}
		return "no-root", msg, "Start the program with root = ..."
	case issueTooDeep:
		return "too-deep", "Nested too deeply; the rest of it is left out", "Name parts as their own statements and keep nesting shallow"
	}
	return "too-large", "The page grew too large to build; the rest is left out", "Use fewer repeated references and smaller lists"
}

// Signature prints "Name(a*: string, b: x|y)": required params starred.
func Signature(name string, params []Param) string {
	parts := make([]string, 0, len(params))
	for _, p := range params {
		marked := p.Name
		if p.Required {
			marked += "*"
		}
		if p.Schema != nil {
			if t, ok := typeName(*p.Schema); ok {
				marked += ": " + t
			}
		}
		parts = append(parts, marked)
	}
	return name + "(" + strings.Join(parts, ", ") + ")"
}

func refName(s *Map) (string, bool) {
	r := s.At("$ref")
	if r.K != KStr {
		return "", false
	}
	at := strings.LastIndex(r.S, "/")
	return r.S[at+1:], true
}

func typeName(schema Value) (string, bool) {
	if schema.K != KMap {
		return "", false
	}
	s := schema.M
	if r, ok := refName(s); ok {
		return r, true
	}
	if values, ok := enumValues(s); ok {
		parts := make([]string, 0, len(values))
		for _, v := range values {
			parts = append(parts, ToJSON(v))
		}
		return strings.Join(parts, "|"), true
	}
	if t, ok := scalarType(s); ok {
		return t, true
	}
	if t := s.At("type"); t.K == KStr {
		return t.S, true
	}
	return "", false
}

func enumValues(s *Map) ([]Value, bool) {
	if e := s.At("enum"); e.K == KList {
		return e.L, true
	}
	if c, ok := s.Get("const"); ok {
		return []Value{c}, true
	}
	return nil, false
}

func scalarType(s *Map) (string, bool) {
	t := s.At("type")
	if t.K != KStr {
		return "", false
	}
	switch t.S {
	case "string":
		return "string", true
	case "number", "integer":
		return "number", true
	case "boolean":
		return "boolean", true
	}
	return "", false
}

func composite(s *Map) bool {
	return s.Has("$ref") || s.Has("anyOf") || s.Has("oneOf") || s.Has("allOf")
}

// typeOf is JS typeof.
func typeOf(v Value) string {
	switch v.K {
	case KStr:
		return "string"
	case KNum:
		return "number"
	case KBool:
		return "boolean"
	}
	return "object"
}

func jsType(v Value) string {
	if v.K == KList {
		return "array"
	}
	return typeOf(v)
}

func sameValue(v, j Value) bool {
	switch {
	case v.K == KStr && j.K == KStr:
		return v.S == j.S
	case v.K == KBool && j.K == KBool:
		return v.B == j.B
	case v.K == KNum && j.K == KNum:
		return v.N == j.N
	}
	return false
}

func slotRefs(s *Map) []string {
	options := s.At("anyOf")
	if options.K != KList {
		options = s.At("oneOf")
	}
	if options.K == KList {
		out := make([]string, 0, len(options.L))
		for _, o := range options.L {
			name := ""
			if o.K == KMap {
				name, _ = refName(o.M)
			}
			out = append(out, name)
		}
		return out
	}
	name, _ := refName(s)
	return []string{name}
}

// Checked results.
const (
	checkSame = iota
	checkChanged
	checkInvalid
)

// checkValue checks value against schema, reporting every violation. It
// returns checkSame, checkChanged (with the new value) or checkInvalid.
func checkValue(value Value, schema Value, component, path string, lib *Library, report *Report) (int, Value) {
	if schema.K != KMap {
		return checkSame, value
	}
	s := schema.M
	switch value.K {
	case KNull, KExpr:
		return checkSame, value
	case KElem:
		// Only a component's position is checked here; its own args apart.
		if composite(s) {
			return checkSame, value
		}
		if s.At("type").K == KStr || s.Has("enum") || s.Has("const") {
			expected := "a literal value"
			if t := s.At("type"); t.K == KStr {
				expected = t.S
			}
			report.push(component, path, issue{kind: issueTypeMismatch, expected: expected, actual: "component \"" + value.E.Name + "\""})
			return checkInvalid, value
		}
		return checkSame, value
	}
	if composite(s) {
		refs := slotRefs(s)
		onlyComponents := len(refs) > 0
		for _, r := range refs {
			if r == "" || lib.Component(r) == nil {
				onlyComponents = false
			}
		}
		if !onlyComponents {
			return checkSame, value
		}
		actual := typeOf(value)
		if value.K == KList {
			actual = "array"
		} else if value.K == KMap {
			actual = "plain object"
		}
		named := []string{}
		for _, r := range refs {
			if r != "" {
				named = append(named, r)
			}
		}
		report.push(component, path, issue{kind: issueTypeMismatch, expected: strings.Join(named, " | "), actual: actual})
		return checkInvalid, value
	}
	switch s.At("type").S {
	case "object":
		return checkObject(value, s, component, path, lib, report)
	case "array":
		return checkList(value, s, component, path, lib, report)
	}
	return checkLeaf(value, s, component, path, report)
}

// resolveInvalid is what stands in for an invalid value: the default, else
// invalid when required, else left out (ok=false, invalid=false).
func resolveInvalid(required bool, def *Value) (Value, bool, bool) {
	if def != nil {
		return *def, true, false
	}
	if required {
		return Null(), false, true
	}
	return Null(), false, false
}

func checkObject(value Value, s *Map, component, path string, lib *Library, report *Report) (int, Value) {
	if value.K == KPlan || value.K == KBind {
		return checkSame, value
	}
	if value.K != KMap {
		report.push(component, path, issue{kind: issueTypeMismatch, expected: "object", actual: jsType(value)})
		return checkInvalid, value
	}
	obj := value.M
	props := NewMap()
	if p := s.At("properties"); p.K == KMap {
		props = p.M
	}
	required := []string{}
	if r := s.At("required"); r.K == KList {
		for _, x := range r.L {
			if x.K == KStr {
				required = append(required, x.S)
			}
		}
	}
	isRequired := func(k string) bool {
		for _, r := range required {
			if r == k {
				return true
			}
		}
		return false
	}
	var out *Map
	invalid := false
	if !report.Partial {
		for _, key := range required {
			present, has := obj.Get(key)
			if !has || present.IsNull() {
				if fb := DefaultOf(props.At(key)); fb != nil {
					if out == nil {
						out = obj.Clone()
					}
					out.Set(key, *fb)
					continue
				}
				kind := issueMissingRequired
				if has {
					kind = issueNullRequired
				}
				report.push(component, path+"/"+key, issue{kind: kind})
				invalid = true
			}
		}
	}
	for _, key := range props.Keys() {
		item, has := obj.Get(key)
		if !has {
			continue
		}
		sub := props.At(key)
		res, v := checkValue(item, sub, component, path+"/"+key, lib, report)
		if res == checkSame {
			continue
		}
		keep := true
		if res == checkInvalid {
			d, ok, bad := resolveInvalid(isRequired(key), DefaultOf(sub))
			if bad {
				invalid = true
				continue
			}
			keep = ok
			v = d
		}
		if out == nil {
			out = obj.Clone()
		}
		if keep {
			out.Set(key, v)
		} else {
			out.Delete(key)
		}
	}
	if invalid {
		return checkInvalid, value
	}
	if out == nil {
		return checkSame, value
	}
	return checkChanged, MapValue(out)
}

func checkList(value Value, s *Map, component, path string, lib *Library, report *Report) (int, Value) {
	if value.K != KList {
		report.push(component, path, issue{kind: issueTypeMismatch, expected: "array", actual: jsType(value)})
		return checkInvalid, value
	}
	items := s.At("items")
	if items.K != KMap {
		return checkSame, value
	}
	var out []Value
	changed := false
	for i, item := range value.L {
		res, v := checkValue(item, items, component, path+"/"+strconv.Itoa(i), lib, report)
		if res != checkSame && !changed {
			changed = true
			out = append([]Value{}, value.L[:i]...)
		}
		if changed {
			switch res {
			case checkSame:
				out = append(out, item)
			case checkChanged:
				out = append(out, v)
			}
		}
	}
	if !changed {
		return checkSame, value
	}
	return checkChanged, List(out)
}

func checkLeaf(value Value, s *Map, component, path string, report *Report) (int, Value) {
	values, isEnum := enumValues(s)
	scalar, isScalar := scalarType(s)
	if !isEnum && !isScalar {
		return checkSame, value
	}
	actual := typeOf(value)
	expected, got := "", ""
	if isEnum {
		// An enum waits for the stream's end: a partial literal may still grow.
		if report.Partial || !(value.K == KStr || value.K == KNum || value.K == KBool) {
			return checkSame, value
		}
		for _, v := range values {
			if sameValue(value, v) {
				return checkSame, value
			}
		}
		parts := make([]string, 0, len(values))
		for _, v := range values {
			parts = append(parts, ToJSON(v))
		}
		expected, got = "one of ["+strings.Join(parts, ", ")+"]", ToJSON(value)
	} else {
		if scalar == actual {
			return checkSame, value
		}
		expected, got = scalar, jsType(value)
	}
	report.push(component, path, issue{kind: issueTypeMismatch, expected: expected, actual: got})
	return checkInvalid, value
}
