package orcad

import (
	"fmt"
	"math"
	"sort"
	"strings"

	"schview/internal/diagnostic"
)

type pageContext struct {
	*Sheet
	pg     *page
	g      *graph
	ids    map[uint32]int
	pins   map[point]int
	byWire map[uint32]int
}

func newPageContext(g *graph, s *Sheet, pg *page) *pageContext {
	return &pageContext{s, pg, g, map[uint32]int{}, map[point]int{}, map[uint32]int{}}
}
func (c *pageContext) local(id uint32) int {
	if n := c.ids[id]; n != 0 {
		return n
	}
	n := c.g.New()
	c.ids[id] = n
	c.g.known[n] = true
	return n
}
func onLine(p, a, b point) bool {
	return (int64(p.x)-int64(a.x))*(int64(b.y)-int64(a.y)) == (int64(p.y)-int64(a.y))*(int64(b.x)-int64(a.x)) &&
		p.x >= min(a.x, b.x) && p.x <= max(a.x, b.x) && p.y >= min(a.y, b.y) && p.y <= max(a.y, b.y)
}

// An explicit database wire/net takes precedence at a geometrically ambiguous crossing.
func (c *pageContext) touch(p point, wireID, net uint32) int {
	if n := c.byWire[wireID]; wireID != 0 && n != 0 {
		return n
	}
	if net != 0 {
		return c.local(net)
	}
	var found int
	for _, w := range c.pg.wires {
		if !w.bus && onLine(p, w.a, w.b) {
			n := c.g.Root(c.local(w.net))
			if found != 0 && found != n {
				c.Warn(diagnostic.New("The pin at (%@, %@) has no unique net ID.", p.x, p.y))
				return 0
			}
			found = n
		}
	}
	if found != 0 {
		return found
	}
	return c.pins[p]
}
func orient(p, at point, rot byte, w, h int32) point {
	x, y := p.x, p.y
	if rot&4 != 0 {
		x = w - x
	}
	switch rot & 3 {
	case 1:
		x, y = y, w-x
	case 2:
		x, y = w-x, h-y
	case 3:
		x, y = h-y, x
	}
	return point{at.x + x, at.y + y}
}
func (c *pageContext) art(d drawing, at point, rot byte, lib *library) {
	for _, pr := range d.prims {
		pts := append([]point(nil), pr.pts...)
		if pr.kind == primArc && len(pts) == 4 {
			a, b := pts[0], pts[1]
			cx, cy := float64(a.x+b.x)/2, float64(a.y+b.y)/2
			rx, ry := math.Abs(float64(a.x-b.x))/2, math.Abs(float64(a.y-b.y))/2
			if rx == 0 || ry == 0 {
				continue
			}
			angle := func(p point) float64 { return math.Atan2((cy-float64(p.y))/ry, (float64(p.x)-cx)/rx) }
			start, end := angle(pts[2]), angle(pts[3])
			if end <= start {
				end += 2 * math.Pi
			}
			pts = nil
			for j := 0; j <= 32; j++ {
				a := start + (end-start)*float64(j)/32
				pts = append(pts, point{int32(math.Round(cx + rx*math.Cos(a))), int32(math.Round(cy - ry*math.Sin(a)))})
			}
		}
		for i, p := range pts {
			pts[i] = orient(p, at, rot, d.width(), d.height())
		}
		if len(pts) == 0 {
			continue
		}
		if pr.kind == primOLE {
			c.add("image", pts...).Image = pr.image
			c.Warn(diagnostic.New("An embedded object uses its saved bitmap preview. Check the layout."))
			continue
		}
		if pr.kind == primText {
			c.label(pr.text, pts[0], lib.fontHeight(pr.font), int(rot&3))
			continue
		}
		kind := "line"
		switch pr.kind {
		case primRect:
			kind = "rect"
		case primEllipse:
			kind = "ellipse"
		case primPolygon:
			kind = "polygon"
		case primBezier:
			kind = "bezier"
		}
		c.add(kind, pts...).Filled = pr.filled
	}
	if len(d.unknown) > 0 {
		c.Warn(diagnostic.New("Symbol at (%@, %@) contains unrecognized object types %@.", at.x, at.y, d.unknown))
	}
}
func (c *pageContext) draw(d *dsn, sc *scope, ports map[string]bool) {
	scope := fmt.Sprintf("page:%d", c.g.New())
	rank := 2 * strings.Count(c.Path, "/")
	if c.Path != "/" {
		rank += 2
	}
	named := func(scope, name string, priority int) int {
		n := c.g.name(scope, name)
		if old, ok := c.g.rank[n]; !ok || priority < old {
			c.g.rank[n] = priority
		}
		return n
	}
	for _, id := range sortedIDs(c.pg.netName) {
		for _, name := range c.pg.netName[id] {
			c.g.Join(c.local(id), named(scope, name, rank))
		}
	}
	ends := map[point][]int{}
	for _, w := range c.pg.wires {
		if w.bus {
			c.byWire[w.id] = 0 // A bus is not a scalar contact.
			it := c.add("bus", w.a, w.b)
			for _, id := range c.pg.groups[w.net] {
				it.Members = append(it.Members, c.local(id))
			}
			if len(it.Members) == 0 {
				it.Status = "missingBusMapping"
				c.Warn(diagnostic.New("Bus member mapping is missing."))
			}
			continue
		}
		n := c.local(w.net)
		// Generated names use the smallest wire id at the shallowest occurrence.
		generated := fmt.Sprintf("N%05d", w.id)
		if v := c.g.names[n]; len(v) == 0 || generatedNumber(generated) < generatedNumber(v[0]) {
			c.g.names[n] = []string{generated}
			c.g.rank[n] = rank + 1
		}
		c.byWire[w.id] = n
		c.add("wire", w.a, w.b).Net = n
		ends[w.a] = append(ends[w.a], n)
		ends[w.b] = append(ends[w.b], n)
	}
	// Only wires on the same database net can form a junction.
	var dots []point
	for p, ns := range ends {
		count := map[int]int{}
		for _, n := range ns {
			count[c.g.Root(n)]++
		}
		for _, w := range c.pg.wires {
			if !w.bus && p != w.a && p != w.b && onLine(p, w.a, w.b) {
				count[c.g.Root(c.local(w.net))] += 2
			}
		}
		for _, v := range count {
			if v >= 3 {
				dots = append(dots, p)
				break
			}
		}
	}
	sort.Slice(dots, func(i, j int) bool {
		if dots[i].x != dots[j].x {
			return dots[i].x < dots[j].x
		}
		return dots[i].y < dots[j].y
	})
	for _, p := range dots {
		c.add("junction", p)
	}
	for _, a := range c.pg.aliases {
		it := c.label(a.text, a.at, d.lib.fontHeight(a.font), a.turns)
		it.Kind = "alias"
		if !a.bus {
			it.Net = c.local(a.net)
			c.g.Join(it.Net, named(scope, a.text, rank))
		}
	}
	for _, part := range c.pg.parts {
		c.part(d, part, sc)
	}
	for _, sym := range c.pg.symbols {
		domain := "connector:" + c.Path + "|" + c.Folder
		if sym.kind == symPort || sym.kind == symGlobal && ports[strings.ToUpper(sym.name)] {
			domain = "port:" + c.Path
		} else if sym.kind == symGlobal {
			domain = "power"
		}
		priority := rank
		if domain == "power" {
			priority = -1
		}
		n := named(domain, sym.name, priority)
		cs := d.cache.symbol(sym.symbol, sym.source)
		if wire, ok := c.byWire[sym.wireID]; sym.wireID != 0 && ok {
			c.g.Join(n, wire)
		} else if cs != nil {
			for _, pin := range cs.pins {
				hot := orient(pin.hot, sym.lo, sym.orient, cs.draw.width(), cs.draw.height())
				c.g.Join(n, c.touch(hot, 0, 0))
			}
		}
		if cs != nil {
			c.art(cs.draw, sym.lo, sym.orient, d.lib)
		}
		pos := point{(sym.lo.x + sym.hi.x) / 2, (sym.lo.y + sym.hi.y) / 2}
		if sym.kind == symGlobal && cs != nil && len(cs.pins) > 0 {
			pos.y = sym.lo.y - 2
			if cs.pins[0].hot.y*2 <= cs.draw.height() {
				pos.y = sym.hi.y + 7
			}
		}
		it := c.label(sym.name, pos, d.lib.fontHeight(0), 0)
		it.Kind = "alias"
		it.Align = "center"
		it.Net = n
	}
	for _, t := range c.pg.titles {
		if cs := d.cache.symbol(t.symbol, t.source); cs != nil {
			c.art(cs.draw, point{c.pg.size.x - cs.draw.width() - t.at.x, c.pg.size.y - cs.draw.height() - t.at.y}, 0, d.lib)
		}
	}
	for _, w := range c.pg.notes {
		c.Warn(w)
	}
	for _, art := range c.pg.graphics {
		c.art(art.draw, art.at, art.rot, d.lib)
	}
}
func (c *pageContext) block(bl block, path, ref string) {
	hi := point{bl.at.x + bl.iface.width(), bl.at.y + bl.iface.height()}
	c.add("rect", bl.at, hi)
	c.label(ref, point{bl.at.x, bl.at.y - 2}, 8, 0)
	for _, p := range bl.pins {
		if p.index <= 0 {
			continue
		}
		name, ok := bl.pinNames[int(p.index)-1]
		if !ok {
			continue
		}
		n := c.g.name("port:"+path, name)
		c.g.Join(n, c.touch(p.at, p.wireID, p.net))
		it := c.label(name, p.at, 6, 0)
		it.Net = n
		if p.at.x == hi.x {
			it.Align = "right"
		}
	}
}
func (c *pageContext) part(d *dsn, p placedPart, sc *scope) {
	ref := p.ref
	if o := sc.find(p.db); o != nil && o.ref != "" {
		ref = o.ref
	}
	lp := d.cache.parts[p.cacheKey]
	var shape drawing
	props := map[string]string{}
	if lp != nil {
		shape = lp.draw
		for k, v := range lp.props {
			props[k] = v
		}
	} else {
		c.Warn(diagnostic.New("%@ is missing embedded symbol %@.", ref, p.cacheKey))
	}
	for k, v := range p.props {
		props[k] = v
	}
	at := func(q point) point { return orient(q, p.at, p.orient, shape.width(), shape.height()) }
	lo, hi := at(shape.box[0]), at(shape.box[1])
	it := c.add("part", lo, hi)
	it.Ref = ref
	it.Status = "assemblyUnknown"
	// Only report a literal placement property. CIS assembly variants are not decoded.
	switch strings.ToUpper(strings.TrimSpace(p.props["DNP"])) {
	case "TRUE", "YES", "1", "DNP":
		it.Status = "DNP"
	}
	c.art(shape, p.at, p.orient, d.lib)
	shownRef := false
	for _, f := range p.shown {
		value := props[f.name]
		switch f.name {
		case "Part Reference":
			value = ref
			shownRef = true
		case "Value":
			value = p.value
		}
		if value != "" {
			l := c.label(value, point{p.at.x + f.at.x, p.at.y + f.at.y}, d.lib.fontHeight(f.font), f.turns)
			if f.name == "Part Reference" {
				l.Kind = "referenceText"
			}
		}
	}
	if !shownRef && lp == nil {
		c.label(ref, p.at, 8, 0)
	}
	pins := map[int]symPin{}
	if lp != nil {
		for _, sp := range lp.pins {
			pins[sp.slot] = sp
		}
	}
	var numbers []string
	if pkg := d.cache.packages[p.pkg]; pkg != nil && p.unit < len(pkg.devices) {
		numbers = pkg.devices[p.unit].pins
	}
	power, validPower := powerAssignments(props)
	if !validPower {
		c.Warn(diagnostic.New("Power pin assignments for %@ are incomplete.", ref))
		power = nil
	}
	if props["POWER_GROUP"] != "" && len(power) == 0 {
		c.Warn(diagnostic.New("No implicit power pin table is available for %@.", ref))
	}
	seen := map[string]bool{}
	pinNames := map[string][]int{}
	for _, pin := range p.pins {
		slot := int(pin.index)
		if slot < 0 {
			slot = -slot
		}
		slot--
		if slot < 0 || slot >= len(numbers) || numbers[slot] == "" {
			c.Warn(diagnostic.New("Physical pin mapping is missing for %@.", ref))
			continue
		}
		sp, has := pins[slot]
		leg := pin.at
		if has {
			leg = at(sp.leg)
		}
		it := c.add("pin", pin.at, leg)
		it.Ref = ref
		it.Number = numbers[slot]
		it.Text = sp.name
		seen[it.Number] = true
		if pin.index < 0 && pin.net == 0 && (pin.wireID == 0 || c.byWire[pin.wireID] == 0) {
			it.Status = "NC"
		} else {
			n := c.touch(pin.at, pin.wireID, pin.net)
			if n == 0 && power[it.Number] != "" {
				n = c.g.name("power", power[it.Number])
				c.g.rank[n] = -1
			}
			if n == 0 {
				n = c.g.New()
			}
			if prev := c.pins[pin.at]; prev != 0 {
				c.g.Join(n, prev)
			}
			if pin.net != 0 {
				c.g.Join(n, c.local(pin.net))
			}
			pinNames[sp.name] = append(pinNames[sp.name], n)
			c.pins[pin.at] = n
			it.Net = n
		}
		if lp != nil && has && pin.at != leg {
			dx, dy := leg.x-pin.at.x, leg.y-pin.at.y
			turns := 0
			if dx == 0 {
				turns = 1
			}
			if lp.showNumbers {
				mid := point{(pin.at.x + leg.x) / 2, (pin.at.y + leg.y) / 2}
				if turns == 0 {
					mid.y--
				} else {
					mid.x--
				}
				l := c.label(numbers[slot], mid, 5, turns)
				l.Kind = "pinText"
				l.Align = "center"
			}
			if lp.showNames {
				pos := leg
				align := "left"
				if dx < 0 || dy > 0 {
					align = "right"
				}
				if dx > 0 {
					pos.x += 2
				} else if dx < 0 {
					pos.x -= 2
				} else if dy > 0 {
					pos.y += 2
				} else {
					pos.y -= 2
				}
				l := c.label(sp.name, pos, 6, turns)
				l.Kind = "pinText"
				l.Align = align
			}
		}
	}
	// Only pins explicitly bonded in the package share this node.
	for _, group := range strings.Split(props["PACK_SHORT"], ")") {
		var first int
		for _, name := range strings.Split(strings.TrimLeft(strings.TrimSpace(group), "("), ",") {
			name = strings.TrimSpace(name)
			if name == "" {
				continue
			}
			for _, n := range pinNames[name] {
				if first == 0 {
					first = n
				} else {
					c.g.Join(first, n)
				}
			}
		}
	}
	var hidden []string
	for num := range power {
		if !seen[num] {
			hidden = append(hidden, num)
		}
	}
	sort.Strings(hidden)
	for _, num := range hidden {
		n := c.g.name("power", power[num])
		c.g.rank[n] = -1
		it := c.add("pin", lo, hi)
		it.Ref = ref
		it.Number = num
		it.Text = power[num]
		it.Status = "hidden"
		it.Net = n
	}
}
