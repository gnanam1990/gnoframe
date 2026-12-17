package gnomd

import "gno.land/p/gnoframe/openui"

// LibraryJSON is Gnoframe's component library: the twelve components of
// OpenUI's conformance library, and four that use gno.land's own Markdown
// (Callout, BarChart, Tabs, Tab).
const LibraryJSON = `{
  "id": "gnoframe",
  "version": "0.1.0",
  "root": "Stack",
  "schema": {
    "$defs": {
      "Stack": { "type": "object", "properties": {
        "children": { "type": "array" },
        "direction": { "type": "string", "enum": ["row", "column"] } }, "required": ["children"] },
      "Card": { "type": "object", "properties": {
        "title": { "type": "string" },
        "children": { "type": "array" } }, "required": ["title"] },
      "Text": { "type": "object", "properties": {
        "text": { "type": "string" },
        "variant": { "type": "string", "enum": ["body", "heading"] } }, "required": ["text"] },
      "Tag": { "type": "object", "properties": {
        "text": { "type": "string" },
        "color": { "type": "string", "enum": ["gray", "green", "red"] } }, "required": ["text"] },
      "Metric": { "type": "object", "properties": {
        "label": { "type": "string" },
        "value": { "type": "number" } }, "required": ["label", "value"] },
      "Button": { "type": "object", "properties": {
        "label": { "type": "string" },
        "action": { "$ref": "#/$defs/ActionExpression" },
        "variant": { "type": "string", "enum": ["primary", "secondary"] } }, "required": ["label"] },
      "Form": { "type": "object", "properties": {
        "name": { "type": "string" },
        "children": { "type": "array" } }, "required": ["name", "children"] },
      "Input": { "type": "object", "properties": {
        "name": { "type": "string" },
        "placeholder": { "type": "string" },
        "value": { "type": "string" },
        "rules": { "type": "object" } }, "required": ["name"] },
      "Select": { "type": "object", "properties": {
        "name": { "type": "string" },
        "items": { "type": "array", "items": { "$ref": "#/$defs/SelectItem" } },
        "value": { "type": "string" } }, "required": ["name", "items"] },
      "SelectItem": { "type": "object", "properties": {
        "value": { "type": "string" },
        "label": { "type": "string" } }, "required": ["value", "label"] },
      "Table": { "type": "object", "properties": {
        "columns": { "type": "array", "items": { "$ref": "#/$defs/Col" } } }, "required": ["columns"] },
      "Col": { "type": "object", "properties": {
        "label": { "type": "string" },
        "data": { "type": "array" } }, "required": ["label"] },
      "Callout": { "type": "object", "properties": {
        "text": { "type": "string" },
        "kind": { "type": "string", "enum": ["note", "tip", "important", "warning", "caution"] } }, "required": ["text"] },
      "BarChart": { "type": "object", "properties": {
        "title": { "type": "string" },
        "labels": { "type": "array", "items": { "type": "string" } },
        "values": { "type": "array", "items": { "type": "number" } } }, "required": ["title", "labels", "values"] },
      "Tabs": { "type": "object", "properties": {
        "items": { "type": "array", "items": { "$ref": "#/$defs/Tab" } } }, "required": ["items"] },
      "Tab": { "type": "object", "properties": {
        "label": { "type": "string" },
        "children": { "type": "array" } }, "required": ["label", "children"] },
      "ActionExpression": { "anyOf": [
        { "type": "object", "properties": { "type": { "type": "string", "const": "open_url" }, "url": { "type": "string" } }, "required": ["type", "url"] },
        { "type": "object", "properties": { "type": { "type": "string", "const": "continue_conversation" }, "context": { "type": "string" } }, "required": ["type"] },
        { "type": "object", "properties": { "type": { "type": "string" }, "params": { "type": "object" } }, "required": ["type"] } ] }
    },
    "functions": {
      "Upper": { "description": "The text in upper case",
        "params": { "type": "object", "properties": { "text": { "type": "string" } }, "required": ["text"] },
        "returns": { "type": "string" } }
    },
    "actions": {}
  },
  "components": {
    "Stack": { "signature": "Stack(children: any[], direction?: \"row\" | \"column\")", "description": "Lays out children in a column or a row" },
    "Card": { "signature": "Card(title: string, children?: any[])", "description": "A titled container" },
    "Text": { "signature": "Text(text: string, variant?: \"body\" | \"heading\")", "description": "A run of text" },
    "Tag": { "signature": "Tag(text: string, color?: \"gray\" | \"green\" | \"red\")", "description": "A small colored label" },
    "Metric": { "signature": "Metric(label: string, value: number)", "description": "A labeled number" },
    "Button": { "signature": "Button(label: string, action?: ActionExpression, variant?: \"primary\" | \"secondary\")", "description": "A clickable button" },
    "Form": { "signature": "Form(name: string, children: any[])", "description": "Groups its inputs under a form name" },
    "Input": { "signature": "Input(name: string, placeholder?: string, value?: $binding<string>, rules?: {})", "description": "A text field" },
    "Select": { "signature": "Select(name: string, items: any[], value?: $binding<string>)", "description": "A dropdown" },
    "SelectItem": { "signature": "SelectItem(value: string, label: string)", "description": "One option of a Select" },
    "Table": { "signature": "Table(columns: any[])", "description": "A table built from columns" },
    "Col": { "signature": "Col(label: string, data?: any[])", "description": "One table column: a header and its cell values" },
    "Callout": { "signature": "Callout(text: string, kind?: \"note\" | \"tip\" | \"important\" | \"warning\" | \"caution\")", "description": "A highlighted note" },
    "BarChart": { "signature": "BarChart(title: string, labels: string[], values: number[])", "description": "A bar chart, drawn as an SVG image" },
    "Tabs": { "signature": "Tabs(items: any[])", "description": "Tabs: one Tab shows at a time" },
    "Tab": { "signature": "Tab(label: string, children: any[])", "description": "One tab and its content" }
  },
  "functions": {
    "Upper": { "signature": "Upper(text: string) → string", "description": "The text in upper case" }
  },
  "actions": {}
}`

// library is parsed once, when the package loads: a gno.land package cannot
// change after that.
var library = mustLibrary()

func mustLibrary() *openui.Library {
	lib, err := openui.LibraryFromJSON(LibraryJSON)
	if err != nil {
		panic("gnomd: bad library: " + err.Error())
	}
	return lib
}

// Library is Gnoframe's library.
func Library() *openui.Library { return library }
