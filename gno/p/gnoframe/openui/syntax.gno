package openui

import "strings"

// Statements (spec 1.4) and expressions (spec 1.5): tokens to a syntax tree.

// RawStatement is a statement as split from the tokens: "name = ...".
type RawStatement struct {
	ID     string
	State  bool // written as $name
	Tokens []Token
	Start  int // byte offset of the name
	End    int // byte offset of the newline (or end) closing it
}

// Split finds the statements in tokens. A line without the "name =" shape
// is skipped.
func Split(tokens []Token) []RawStatement {
	out := []RawStatement{}
	pos := 0
	n := len(tokens)
	skipLine := func() {
		for pos < n && tokens[pos].T != TNewline && tokens[pos].T != TEOF {
			pos++
		}
	}
	for pos < n {
		for pos < n && tokens[pos].T == TNewline {
			pos++
		}
		if pos >= n || tokens[pos].T == TEOF {
			break
		}
		head := tokens[pos]
		id, state := "", false
		switch head.T {
		case TIdent, TType:
			id = head.S
		case TState:
			id, state = head.S, true
		default:
			skipLine()
			continue
		}
		pos++
		if pos >= n || tokens[pos].T != TEquals {
			skipLine()
			continue
		}
		pos++
		expr := []Token{}
		depth, ternary := 0, 0
		for pos < n && tokens[pos].T != TEOF {
			t := tokens[pos].T
			if t == TNewline && depth <= 0 && ternary <= 0 {
				peek := pos + 1
				for peek < n && tokens[peek].T == TNewline {
					peek++
				}
				if peek < n && (tokens[peek].T == TQuestion || (tokens[peek].T == TColon && ternary > 0)) {
					pos++
					continue
				}
				break
			}
			if t == TNewline {
				pos++
				continue
			}
			switch {
			case t == TLParen || t == TLBrack || t == TLBrace:
				depth++
			case (t == TRParen || t == TRBrack || t == TRBrace) && depth > 0:
				depth--
			case t == TQuestion && depth == 0:
				ternary++
			case t == TColon && depth == 0 && ternary > 0:
				ternary--
			}
			expr = append(expr, tokens[pos])
			pos++
		}
		if len(expr) > 0 {
			end := head.Start
			if pos < n {
				end = tokens[pos].Start
			}
			out = append(out, RawStatement{ID: id, State: state, Tokens: expr, Start: head.Start, End: end})
		}
	}
	return out
}

// MaxSyntaxDepth is how deep an expression may nest. Deeper text is cut off
// and reported, so a hostile program cannot exhaust the stack.
const MaxSyntaxDepth = 64

const (
	precTernary = 1
	precUnary   = 8
	precMember  = 9
)

type parser struct {
	tokens []Token
	pos    int
	depth  int
}

var eofToken = Token{T: TEOF}

func (p *parser) head() Token {
	if p.pos < len(p.tokens) {
		return p.tokens[p.pos]
	}
	return eofToken
}

func (p *parser) peek(ahead int) Token {
	if p.pos+ahead < len(p.tokens) {
		return p.tokens[p.pos+ahead]
	}
	return eofToken
}

func (p *parser) adv() Token {
	t := p.head()
	p.pos++
	return t
}

func (p *parser) eat(t Tok) {
	if p.head().T == t {
		p.pos++
	}
}

func (p *parser) infix() int {
	switch p.head().T {
	case TQuestion:
		return precTernary
	case TOr:
		return 2
	case TAnd:
		return 3
	case TEqEq, TNotEq:
		return 4
	case TGt, TLt, TGe, TLe:
		return 5
	case TPlus, TMinus:
		return 6
	case TStar, TSlash, TPercent:
		return 7
	case TDot, TLBrack:
		return precMember
	}
	return 0
}

func (p *parser) expr(min int) *Node {
	if p.depth >= MaxSyntaxDepth {
		p.pos = len(p.tokens)
		return &Node{K: NTooDeep}
	}
	p.depth++
	left := p.prefix()
	chain := 0
	for p.infix() > min {
		chain++
		if p.depth+chain >= MaxSyntaxDepth {
			p.pos = len(p.tokens)
			left = &Node{K: NTooDeep}
			break
		}
		left = p.postfix(left)
	}
	p.depth--
	return left
}

func (p *parser) prefix() *Node {
	t := p.head()
	switch t.T {
	case TStr:
		p.adv()
		return &Node{K: NStr, S: t.S}
	case TNum:
		p.adv()
		return &Node{K: NNum, N: t.N}
	case TTrue:
		p.adv()
		return &Node{K: NBool, B: true}
	case TFalse:
		p.adv()
		return &Node{K: NBool, B: false}
	case TNull:
		p.adv()
		return NullNode()
	case TLBrack:
		return p.list()
	case TLBrace:
		return p.object()
	case TState:
		p.adv()
		if p.head().T == TEquals {
			p.adv()
			return &Node{K: NAssign, S: t.S, B2: p.expr(0)}
		}
		return &Node{K: NState, S: t.S}
	case TType:
		// Built-ins need their @; only Action works without it.
		if p.peek(1).T == TLParen && (!IsBuiltin(t.S) || t.S == "Action") {
			return p.call(false)
		}
		p.adv()
		return &Node{K: NRef, S: t.S}
	case TAt:
		if p.peek(1).T == TLParen {
			return p.call(!IsBuiltin(t.S))
		}
		p.adv()
		return &Node{K: NRef, S: t.S}
	case TIdent:
		p.adv()
		return &Node{K: NRef, S: t.S}
	case TNot:
		p.adv()
		return &Node{K: NNot, A: p.expr(precUnary)}
	case TMinus:
		p.adv()
		return &Node{K: NNeg, A: p.expr(precUnary)}
	case TLParen:
		p.adv()
		inner := p.expr(0)
		p.eat(TRParen)
		return inner
	}
	p.adv()
	return NullNode()
}

func binaryOp(t Tok) (Op, bool) {
	switch t {
	case TPlus:
		return OpAdd, true
	case TMinus:
		return OpSub, true
	case TStar:
		return OpMul, true
	case TSlash:
		return OpDiv, true
	case TPercent:
		return OpRem, true
	case TEqEq:
		return OpEq, true
	case TNotEq:
		return OpNe, true
	case TGt:
		return OpGt, true
	case TLt:
		return OpLt, true
	case TGe:
		return OpGe, true
	case TLe:
		return OpLe, true
	case TAnd:
		return OpAnd, true
	case TOr:
		return OpOr, true
	}
	return OpAdd, false
}

// keyText reads an object key or a member field.
func keyText(t Token) string {
	switch t.T {
	case TIdent, TType, TStr:
		return t.S
	case TNum:
		return NumberToString(t.N)
	case TState:
		return strings.TrimLeft(t.S, "$")
	}
	return "?"
}

func (p *parser) postfix(left *Node) *Node {
	if op, ok := binaryOp(p.head().T); ok {
		p.adv()
		right := p.expr(op.Precedence())
		return &Node{K: NBin, Op: op, A: left, B2: right}
	}
	switch p.head().T {
	case TQuestion:
		p.adv()
		then := p.expr(0)
		p.eat(TColon)
		other := p.expr(0)
		return &Node{K: NCond, A: left, B2: then, C: other}
	case TDot:
		p.adv()
		f := p.adv()
		field := "?"
		switch f.T {
		case TIdent, TType, TStr, TNum, TState:
			field = keyText(f)
		}
		return &Node{K: NMember, A: left, S: field}
	case TLBrack:
		p.adv()
		index := p.expr(0)
		p.eat(TRBrack)
		return &Node{K: NIndex, A: left, B2: index}
	}
	return left
}

func (p *parser) call(fn bool) *Node {
	t := p.adv()
	name := ""
	if t.T == TType || t.T == TAt {
		name = t.S
	}
	p.eat(TLParen)
	args := []*Node{}
	for p.head().T != TRParen && p.head().T != TEOF {
		args = append(args, p.expr(0))
		if p.head().T == TComma {
			p.adv()
		}
	}
	p.eat(TRParen)
	return &Node{K: NCall, Call: &Call{Name: name, Args: args, Func: fn}}
}

func (p *parser) list() *Node {
	p.adv()
	items := []*Node{}
	for p.head().T != TRBrack && p.head().T != TEOF {
		items = append(items, p.expr(0))
		if p.head().T == TComma {
			p.adv()
		}
	}
	p.eat(TRBrack)
	return &Node{K: NList, Items: items}
}

func (p *parser) object() *Node {
	p.adv()
	n := &Node{K: NMap}
	for p.head().T != TRBrace && p.head().T != TEOF {
		key := keyText(p.adv())
		p.eat(TColon)
		n.Keys = append(n.Keys, key)
		n.Items = append(n.Items, p.expr(0))
		if p.head().T == TComma {
			p.adv()
		}
	}
	p.eat(TRBrace)
	return n
}

// Expression parses the expression in tokens.
func Expression(tokens []Token) *Node {
	p := &parser{tokens: tokens}
	return p.expr(0)
}
