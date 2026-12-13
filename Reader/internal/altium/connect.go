package altium

import (
	"math"
	"strings"

	"schview/internal/diagnostic"
	"schview/internal/schematic"
)

type xy = schematic.XY
type netName struct {
	text     string
	priority int
}
type networks struct {
	*schematic.Nodes
	options     project
	identifiers map[string]int
	names       map[int]netName
}

func newNetworks(p project) *networks {
	return &networks{schematic.NewNodes(), p, map[string]int{}, map[int]netName{}}
}
func (n *networks) identifier(page, kind, name string) int {
	if name == "" {
		return 0
	}
	scope := n.options.scope
	domain := ""
	if (kind == "label" && scope != global) || (kind == "port" && (scope == hierarchical || scope == strictHierarchy)) || (kind == "power" && scope == strictHierarchy) {
		domain = page
	}
	// Under global scope, a net label may identify the same power net. Ports are a separate identifier type.
	keyKind := kind
	if scope == global && kind == "power" {
		keyKind = "label"
	}
	key := domain + "\x00" + keyKind + "\x00" + strings.ToUpper(name)
	id := n.identifiers[key]
	if id == 0 {
		id = n.New()
		n.identifiers[key] = id
	}
	priority := 0
	switch kind {
	case "power":
		priority = 1
		if n.options.powerPriority {
			priority = -1
		}
	case "port":
		priority = 2
		if !n.options.portNames {
			return id
		}
	}
	old, ok := n.names[id]
	if !ok || priority < old.priority {
		n.names[id] = netName{name, priority}
	}
	return id
}

type segment struct {
	a, b xy
	net  int
}
type contact struct {
	p   xy
	net int
}

// All geometry is in the same sheet coordinate system. Quantize only for equality of
// points computed by different paths, at the precision stored in SchDoc's *_Frac fields.
type site [2]int64

func key(p xy) site { return site{int64(math.Round(p[0] * 1e5)), int64(math.Round(p[1] * 1e5))} }

const contactTolerance = 0.000001

func (s segment) contains(p xy) bool {
	const eps = contactTolerance
	if p[0] < min(s.a[0], s.b[0])-eps || p[0] > max(s.a[0], s.b[0])+eps || p[1] < min(s.a[1], s.b[1])-eps || p[1] > max(s.a[1], s.b[1])+eps {
		return false
	}
	dx, dy := s.b[0]-s.a[0], s.b[1]-s.a[1]
	return math.Abs((p[0]-s.a[0])*dy-(p[1]-s.a[1])*dx) <= eps*max(1, math.Hypot(dx, dy))
}

type wiring struct {
	segments []segment
	ends     []contact
	contacts []contact
	dots     []xy
}

func (w *wiring) attach(page *schematic.Sheet, n *networks) {
	// Wire endpoints form T connections. Two through-wires crossing away from their
	// endpoints are distinct unless the document supplies a junction.
	for _, p := range w.dots {
		w.ends = append(w.ends, contact{p, n.New()})
	}
	var index schematic.WireIndex
	for i, s := range w.segments {
		index.Add(i, s.a, s.b, contactTolerance)
	}
	for _, end := range w.ends {
		index.Visit(end.p, func(i int) bool {
			s := w.segments[i]
			if s.contains(end.p) {
				n.Join(end.net, s.net)
			}
			return true
		})
	}
	joined := map[site]int{}
	for _, c := range w.contacts {
		k := key(c.p)
		if id := joined[k]; id != 0 {
			n.Join(c.net, id)
		}
		joined[k] = c.net
		match, ambiguous := 0, false
		index.Visit(c.p, func(i int) bool {
			s := w.segments[i]
			if s.contains(c.p) {
				r := n.Root(s.net)
				if match != 0 && match != r {
					ambiguous = true
					return false
				}
				match = r
			}
			return true
		})
		if ambiguous {
			page.Warn(diagnostic.New("Multiple wires cross at (%@, %@).", c.p[0], c.p[1]))
			continue
		}
		n.Join(c.net, match)
	}
}
func (n *networks) finish(d *schematic.Document) {
	names := map[int]netName{}
	for id, name := range n.names {
		root := n.Root(id)
		old, ok := names[root]
		if !ok || name.priority < old.priority || (name.priority == old.priority && name.text < old.text) {
			names[root] = name
		}
	}
	pins := map[int]int{}
	wired := map[int]bool{}
	for _, p := range d.Pages {
		for _, it := range p.Items {
			r := n.Root(it.Net)
			switch it.Kind {
			case "wire":
				wired[r] = true
			case "pin":
				pins[r]++
			}
		}
	}
	for _, p := range d.Pages {
		for i := range p.Items {
			it := &p.Items[i]
			r := n.Root(it.Net)
			if r == 0 {
				continue
			}
			if it.Kind == "pin" && pins[r] == 1 && !wired[r] && names[r].text == "" {
				it.Net = 0
				continue
			}
			it.Net = r
			if _, ok := d.Nets[r]; !ok {
				name := names[r].text
				d.Nets[r] = name
			}
		}
	}
}
