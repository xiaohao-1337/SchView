// The worker emits page coordinates in Capture's original Y-down, 10 mil frame.
package orcad

import (
	"sort"
	"strconv"
	"strings"

	"schview/internal/schematic"
)

type Document = schematic.Document
type Sheet = schematic.Sheet
type Item = schematic.Item

const Version = "SchView-OrCAD/1.0-agni.0.15.14"

func (s *pageContext) add(kind string, pts ...point) *Item {
	out := make([]schematic.XY, len(pts))
	for i, p := range pts {
		out[i] = schematic.XY{float64(p.x), float64(p.y)}
	}
	return s.Add(kind, out...)
}
func (s *pageContext) label(text string, p point, h int64, turns int) *Item {
	it := s.add("text", p)
	it.Text = text
	it.Height = h
	it.Turns = turns
	return it
}

type graph struct {
	*schematic.Nodes
	keys  map[string]int
	names map[int][]string
	rank  map[int]int
	known map[int]bool
}

func newGraph() *graph {
	return &graph{schematic.NewNodes(), map[string]int{}, map[int][]string{}, map[int]int{}, map[int]bool{}}
}
func (g *graph) name(scope, name string) int {
	if name == "" {
		return 0
	}
	k := scope + "\x00" + strings.ToUpper(name)
	if n := g.keys[k]; n != 0 {
		return n
	}
	n := g.New()
	g.keys[k] = n
	g.names[n] = []string{name}
	return n
}
func generatedNumber(s string) uint64 {
	n, _ := strconv.ParseUint(strings.TrimPrefix(s, "N"), 10, 32)
	return n
}
func (g *graph) finish(d *Document) {
	names := map[int][]string{}
	ranks := map[int]int{}
	valid := map[int]bool{}
	pins := map[int]int{}
	for n := range g.known {
		valid[g.Root(n)] = true
	}
	for _, p := range d.Pages {
		for _, it := range p.Items {
			if it.Kind == "pin" {
				pins[g.Root(it.Net)]++
			}
		}
	}
	for n, v := range g.names {
		r := g.Root(n)
		rank := g.rank[n]
		if old, ok := ranks[r]; !ok || rank < old {
			names[r] = nil
			ranks[r] = rank
		}
		if rank == ranks[r] {
			names[r] = append(names[r], v...)
		}
	}
	for _, p := range d.Pages {
		for i := range p.Items {
			it := &p.Items[i]
			it.Net = g.Root(it.Net)
			if it.Kind == "pin" && !valid[it.Net] && pins[it.Net] == 1 && len(names[it.Net]) == 0 {
				it.Net = 0
			}
			for j, n := range it.Members {
				it.Members[j] = g.Root(n)
			}
			ids := append([]int{it.Net}, it.Members...)
			for _, n := range ids {
				if n == 0 {
					continue
				}
				if _, ok := d.Nets[n]; ok {
					continue
				}
				v := names[n]
				if ranks[n] > 0 && ranks[n]%2 == 1 {
					sort.Slice(v, func(i, j int) bool { return generatedNumber(v[i]) < generatedNumber(v[j]) })
				} else {
					sort.Strings(v)
				}
				if len(v) > 0 {
					d.Nets[n] = v[0]
				} else {
					d.Nets[n] = ""
				}
			}
		}
	}
}
