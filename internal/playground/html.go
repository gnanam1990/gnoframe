package playground

import (
	"bytes"
	"crypto/sha256"
	"embed"
	"encoding/base64"
	"encoding/json"
	"html/template"
)

//go:embed page/index.html page/style.css page/app.js
var pageFiles embed.FS

// page is the template's input.
type pageData struct {
	*Data
	CSS  template.CSS
	JS   template.JS
	JSON template.JS
	// ScriptHash lets the page's Content-Security-Policy allow its one
	// script and nothing else.
	ScriptHash string
}

// HTML is the playground as one self-contained page: CSS, script and data
// inline, nothing fetched.
func HTML(d *Data) ([]byte, error) {
	read := func(name string) (string, error) {
		b, err := pageFiles.ReadFile("page/" + name)
		return string(b), err
	}
	src, err := read("index.html")
	if err != nil {
		return nil, err
	}
	css, err := read("style.css")
	if err != nil {
		return nil, err
	}
	js, err := read("app.js")
	if err != nil {
		return nil, err
	}
	// json.Marshal escapes <, > and & as \u003c..., so no text in the data
	// can close the <script> it sits in.
	blob, err := json.Marshal(d)
	if err != nil {
		return nil, err
	}
	t, err := template.New("page").Funcs(template.FuncMap{"lastFrame": lastFrame}).Parse(src)
	if err != nil {
		return nil, err
	}
	sum := sha256.Sum256([]byte(js))
	hash := "sha256-" + base64.StdEncoding.EncodeToString(sum[:])
	var out bytes.Buffer
	// The CSS and script are this package's own files; the data goes in
	// as escaped JSON.
	err = t.Execute(&out, pageData{Data: d, CSS: template.CSS(css), JS: template.JS(js), JSON: template.JS(blob), ScriptHash: hash})
	return out.Bytes(), err
}

func lastFrame(p Program) Frame {
	if len(p.Frames) == 0 {
		return Frame{}
	}
	return p.Frames[len(p.Frames)-1]
}
