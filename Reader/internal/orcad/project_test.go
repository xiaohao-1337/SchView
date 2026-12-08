package orcad

import (
	"reflect"
	"testing"
)

func TestScopedWiresAndBuses(t *testing.T) {
	g := newGraph()
	d := &dsn{lib: &library{}}
	pg := &page{name: "共享页", netName: map[uint32][]string{1: {"DATA[0]"}, 2: {"DATA[1]"}}, groups: map[uint32][]uint32{3: {1, 2}},
		wires: []wire{{id: 1, net: 1, a: point{0, 5}, b: point{10, 5}}, {id: 2, net: 2, a: point{5, 0}, b: point{5, 10}}, {id: 3, net: 3, a: point{0, 20}, b: point{10, 20}, bus: true}}}
	doc := &Document{Nets: map[int]string{}}
	for _, path := range []string{"/A", "/B"} {
		s := &Sheet{Path: path}
		ctx := newPageContext(g, s, pg)
		ctx.draw(d, nil, nil)
		doc.Pages = append(doc.Pages, s)
	}
	g.finish(doc)
	a, b := doc.Pages[0].Items, doc.Pages[1].Items
	if a[0].Net == a[1].Net || a[0].Net == b[0].Net || !reflect.DeepEqual(a[2].Members, []int{a[0].Net, a[1].Net}) {
		t.Fatal("local nets or bus members merged")
	}
	if len(a) != 3 {
		t.Fatal("a junction was added at an unconnected crossing")
	}
}
func TestPinGeometryAndCodePage(t *testing.T) {
	if decodeText([]byte{0xb5, 0xf7, 0xca, 0xd4}) != "调试" {
		t.Fatal("Windows Chinese label")
	}
	origin := point{100, 100}
	p := point{10, 5}
	cases := []point{{110, 105}, {105, 130}, {130, 115}, {115, 110}, {130, 105}, {105, 110}, {110, 115}, {115, 130}}
	for rot, want := range cases {
		if got := orient(p, origin, byte(rot), 40, 20); got != want {
			t.Errorf("transform %d: %v, want %v", rot, got, want)
		}
	}
}
func TestPowerAssignmentsAndUnfittedPart(t *testing.T) {
	g := newGraph()
	d := &dsn{lib: &library{}, cache: &cache{parts: map[string]*libPart{"test": {}}, packages: map[string]*pkg{"test": {devices: []pkgDevice{{pins: []string{"1", "2", "3"}}}}}}}
	pg := &page{name: "P", netName: map[uint32][]string{9: {"EXPLICIT"}}, wires: []wire{{id: 9, net: 9, a: point{0, 0}, b: point{10, 0}}},
		parts: []placedPart{{ref: "U1", pkg: "test", cacheKey: "test", props: map[string]string{"POWER_PINS": "VCC:1,2;GND:3", "POWER_GROUP": "VCC=1V8"}, pins: []placedPin{{index: 1, net: 9}}},
			{ref: "U2", pkg: "test", cacheKey: "test", props: map[string]string{"POWER_PINS": "VCC:2", "DNP": "TRUE"}, pins: []placedPin{{index: 1, net: 9}}}}}
	s := &Sheet{Path: "/"}
	doc := &Document{Pages: []*Sheet{s}, Nets: map[int]string{}}
	newPageContext(g, s, pg).draw(d, nil, nil)
	g.finish(doc)
	got := map[string]string{}
	for _, it := range s.Items {
		if it.Kind == "pin" {
			got[it.Ref+"."+it.Number] = doc.Nets[it.Net]
		}
		if it.Kind == "part" && it.Ref == "U2" && it.Status != "DNP" {
			t.Fatal("missing DNP status")
		}
	}
	want := map[string]string{"U1.1": "EXPLICIT", "U1.2": "1V8", "U1.3": "GND", "U2.2": "VCC", "U2.1": "EXPLICIT"}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("power nets: %v, want %v", got, want)
	}
}
