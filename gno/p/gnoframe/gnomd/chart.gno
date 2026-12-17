package gnomd

import (
	"strings"

	"gno.land/p/gnoframe/openui"
)

// BarChart draws labels and values as an SVG bar chart, embedded as a
// data:image/svg+xml image (the one data: image form gno.land keeps).
func BarChart(title string, labels, values openui.Value) string {
	nums := []float64{}
	if values.K == openui.KList {
		for _, v := range values.L {
			n := openui.ToNumber(v)
			if n != n || n < 0 { // NaN or below zero draws as zero
				n = 0
			}
			nums = append(nums, n)
		}
	}
	const w, h, pad = 320, 160, 20
	max := 0.0
	for _, n := range nums {
		if n > max {
			max = n
		}
	}
	var b strings.Builder
	b.WriteString(`<svg xmlns="http://www.w3.org/2000/svg" width="320" height="160" viewBox="0 0 320 160">`)
	b.WriteString(`<rect width="320" height="160" fill="#fff"/>`)
	if len(nums) > 0 {
		slot := float64(w-2*pad) / float64(len(nums))
		for i, n := range nums {
			bh := 0.0
			if max > 0 {
				bh = n / max * float64(h-2*pad-14)
			}
			x := float64(pad) + float64(i)*slot + slot*0.15
			y := float64(h-pad-14) - bh
			b.WriteString(`<rect x="` + num(x) + `" y="` + num(y) + `" width="` + num(slot*0.7) +
				`" height="` + num(bh) + `" fill="#226c57"/>`)
			label := ""
			if labels.K == openui.KList && i < len(labels.L) && !labels.L[i].IsNull() {
				label = openui.ToString(labels.L[i])
			}
			b.WriteString(`<text x="` + num(x+slot*0.35) + `" y="` + num(float64(h-pad)) +
				`" font-size="11" text-anchor="middle" font-family="sans-serif">` + xmlText(label) + `</text>`)
		}
	}
	b.WriteString(`</svg>`)
	return "![" + Escape(title) + "](data:image/svg+xml;utf8," + percent(b.String()) + ")"
}

func num(x float64) string { return openui.NumberToString(openui.JSRound(x*10) / 10) }

func xmlText(s string) string {
	s = strings.ReplaceAll(s, "&", "&amp;")
	s = strings.ReplaceAll(s, "<", "&lt;")
	return strings.ReplaceAll(s, ">", "&gt;")
}

// percent encodes every byte but the unreserved ones (RFC 3986).
func percent(s string) string {
	const hex = "0123456789ABCDEF"
	var b strings.Builder
	for i := 0; i < len(s); i++ {
		c := s[i]
		if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') ||
			c == '-' || c == '.' || c == '_' || c == '~' {
			b.WriteByte(c)
		} else {
			b.WriteByte('%')
			b.WriteByte(hex[c>>4])
			b.WriteByte(hex[c&15])
		}
	}
	return b.String()
}
