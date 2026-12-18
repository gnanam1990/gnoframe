package openui

import "strings"

// Edit mode (spec 7): a patch of changed statements merged into a program by
// name.

type mergeStmt struct {
	id   string
	node *Node
	raw  string
}

func mergeParse(input string) []mergeStmt {
	out := []mergeStmt{}
	for _, s := range Split(Tokenize(input)) {
		end := s.End
		if end < s.Start {
			end = s.Start
		}
		if end > len(input) {
			end = len(input)
		}
		start := s.Start
		if start > end {
			start = end
		}
		out = append(out, mergeStmt{id: s.ID, node: Expression(s.Tokens), raw: JSTrimEnd(input[start:end])})
	}
	return out
}

// Merge applies patch to existing: a name in the patch replaces the
// original, a new one is added at the end, name = null deletes it, and what
// root cannot reach goes (state stays).
func Merge(existing, patch string) string {
	old := mergeParse(existing)
	next := mergeParse(StripFences(patch))
	if len(old) == 0 {
		raws := make([]string, len(next))
		for i, s := range next {
			raws[i] = s.raw
		}
		return strings.Join(raws, "\n")
	}
	if len(next) == 0 {
		return existing
	}
	order := []string{}
	byID := map[string]mergeStmt{}
	put := func(s mergeStmt) {
		if _, ok := byID[s.id]; !ok {
			order = append(order, s.id)
		}
		byID[s.id] = s
	}
	for _, s := range old {
		put(s)
	}
	for _, s := range next {
		if s.node != nil && s.node.K == NNull {
			if _, ok := byID[s.id]; ok {
				delete(byID, s.id)
				kept := []string{}
				for _, id := range order {
					if id != s.id {
						kept = append(kept, id)
					}
				}
				order = kept
			}
			continue
		}
		put(s)
	}
	if _, ok := byID["root"]; ok {
		reachable := map[string]bool{"root": true}
		queue := []string{"root"}
		for len(queue) > 0 {
			id := queue[len(queue)-1]
			queue = queue[:len(queue)-1]
			s, ok := byID[id]
			if !ok {
				continue
			}
			s.node.Walk(func(n *Node) {
				if n.K != NRef && n.K != NResult {
					return
				}
				if _, known := byID[n.S]; known && !reachable[n.S] {
					reachable[n.S] = true
					queue = append(queue, n.S)
				}
			})
		}
		kept := []string{}
		for _, id := range order {
			if reachable[id] || strings.HasPrefix(id, "$") {
				kept = append(kept, id)
			}
		}
		order = kept
	}
	raws := make([]string, len(order))
	for i, id := range order {
		raws[i] = byID[id].raw
	}
	return strings.Join(raws, "\n")
}
