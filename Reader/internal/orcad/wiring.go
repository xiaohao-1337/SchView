package orcad

import (
	"fmt"
	"sort"

	"schview/internal/diagnostic"
	"schview/internal/schematic"
)

func (p point) xy() schematic.XY { return schematic.XY{float64(p.x), float64(p.y)} }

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
	ambiguous := false
	c.wires.Visit(p.xy(), func(i int) bool {
		w := c.pg.wires[i]
		if onLine(p, w.a, w.b) {
			n := c.g.Root(c.local(w.net))
			if found != 0 && found != n {
				c.Warn(diagnostic.New("The pin at (%@, %@) has no unique net ID.", p.x, p.y))
				ambiguous = true
				return false
			}
			found = n
		}
		return true
	})
	if ambiguous {
		return 0
	}
	if found != 0 {
		return found
	}
	return c.pins[p]
}

func (c *pageContext) drawWires(rank int) {
	ends := map[point][]int{}
	for i, w := range c.pg.wires {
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
		c.wires.Add(i, w.a.xy(), w.b.xy(), 0)
		n := c.local(w.net)
		// Generated names use the smallest wire id at the shallowest occurrence.
		if v := c.g.names[n]; len(v) == 0 || uint64(w.id) < generatedNumber(v[0]) {
			c.g.names[n] = []string{fmt.Sprintf("N%05d", w.id)}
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
		c.wires.Visit(p.xy(), func(i int) bool {
			w := c.pg.wires[i]
			if p != w.a && p != w.b && onLine(p, w.a, w.b) {
				count[c.g.Root(c.local(w.net))] += 2
			}
			return true
		})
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
}
