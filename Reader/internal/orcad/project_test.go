package orcad

import (
	"reflect"
	"testing"

	"schview/internal/inputfile"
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
	if inputfile.Decode([]byte{0xb5, 0xf7, 0xca, 0xd4}) != "调试" {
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

func TestSymbolContactUsesWireOrLibraryPin(t *testing.T) {
	shape := drawing{box: [2]point{{0, 0}, {20, 10}}}
	design := &dsn{lib: &library{}, cache: &cache{symbols: map[string]map[string]*symbol{
		"PORT": {
			"A": {draw: shape, pins: []symPin{{hot: point{0, 5}}}},
			"B": {draw: shape, pins: []symPin{{hot: point{20, 5}}}},
		},
	}}}
	for _, tc := range []struct {
		source string
		wireID uint32
		want   int
	}{{"a", 0, 0}, {"B", 0, 1}, {"B", 10, 0}, {"unknown", 0, -1}} {
		pg := &page{
			wires: []wire{
				{id: 10, net: 1, a: point{115, 120}, b: point{105, 120}},
				{id: 11, net: 2, a: point{105, 100}, b: point{115, 100}},
			},
			symbols: []pageSymbol{{kind: symOffPage, name: "CLK", symbol: "PORT", source: tc.source,
				orient: 1, lo: point{100, 100}, hi: point{150, 130}, wireID: tc.wireID}},
		}
		g := newGraph()
		s := &Sheet{Path: "/"}
		newPageContext(g, s, pg).draw(design, nil, nil)
		marker := g.Root(s.Items[len(s.Items)-1].Net)
		for i := range pg.wires {
			if (marker == g.Root(s.Items[i].Net)) != (tc.want == i) {
				t.Errorf("source %q, stored wire %d, unexpectedly matched or missed wire %d", tc.source, tc.wireID, i)
			}
		}
	}
}

func TestNegativePinSlotRequiresExplicitConnection(t *testing.T) {
	device := pkgDevice{pins: []string{"1", "2", "3", "4", "5"}}
	d := &dsn{lib: &library{}, cache: &cache{packages: map[string]*pkg{"P": {devices: []pkgDevice{device}}}}}
	pg := &page{
		wires: []wire{
			{id: 8, net: 9, b: point{40, 0}},
			{id: 10, net: 11, a: point{0, 10}, b: point{40, 10}, bus: true},
		},
		parts: []placedPart{{ref: "U1", pkg: "P", pins: []placedPin{
			{index: -1, wireID: 8}, {index: -2, net: 9, at: point{10, 0}},
			{index: -3, at: point{20, 0}}, {index: -4, wireID: 99, at: point{30, 0}},
			{index: -5, wireID: 10, at: point{0, 10}},
		}}},
	}
	g := newGraph()
	s := &Sheet{}
	newPageContext(g, s, pg).draw(d, nil, nil)
	g.finish(&Document{Pages: []*Sheet{s}, Nets: map[int]string{}})
	pins := map[string]Item{}
	for _, it := range s.Items {
		if it.Kind == "pin" {
			pins[it.Number] = it
		}
	}
	for _, num := range device.pins {
		it, ok := pins[num]
		connected := num == "1" || num == "2"
		if !ok || (it.Net == s.Items[0].Net) != connected || (it.Status == "NC") == connected || (!connected && it.Net != 0) {
			t.Errorf("pin %s: net %d, status %q, want connected=%t", num, it.Net, it.Status, connected)
		}
	}
}

func TestPackShortRequiresNamedPins(t *testing.T) {
	device := pkgDevice{pins: []string{"1", "2", "3", "4"}}
	part := &libPart{pins: []symPin{{slot: 0}, {slot: 1}, {slot: 2, name: "A"}, {slot: 3, name: "B"}}}
	d := &dsn{lib: &library{}, cache: &cache{parts: map[string]*libPart{"P": part}, packages: map[string]*pkg{"P": {devices: []pkgDevice{device}}}}}
	for _, props := range []map[string]string{nil, {"PACK_SHORT": ""}, {"PACK_SHORT": "  "}, {"PACK_SHORT": "(A,,B)"}} {
		p := placedPart{pkg: "P", cacheKey: "P", ref: "U1", props: props}
		for i := 1; i <= 4; i++ {
			p.pins = append(p.pins, placedPin{index: int16(i), net: uint32(i), at: point{x: int32(i) * 10}})
		}
		g := newGraph()
		s := &Sheet{}
		ctx := newPageContext(g, s, &page{})
		ctx.part(d, p, nil)
		for i := uint32(1); i <= 4; i++ {
			for j := i + 1; j <= 4; j++ {
				want := props["PACK_SHORT"] == "(A,,B)" && i == 3 && j == 4
				if (g.Root(ctx.local(i)) == g.Root(ctx.local(j))) != want {
					t.Errorf("properties %v, pins %d and %d: want joined=%v", props, i, j, want)
				}
			}
		}
	}
}

func TestBlockPinSlotAndCrossingWire(t *testing.T) {
	g := newGraph()
	d := &dsn{lib: &library{}}
	pg := &page{
		wires: []wire{
			{id: 10, net: 1, a: point{0, 50}, b: point{100, 50}},
			{id: 20, net: 2, a: point{50, 0}, b: point{50, 100}},
		},
	}
	s := &Sheet{Path: "/"}
	ctx := newPageContext(g, s, pg)
	ctx.draw(d, nil, nil)
	// Slot 1 was deleted, leaving slot 0 ("UNUSED") and slot 2 ("TX"). Pin at (50,50) touches two crossing wires.
	bl := block{
		at:       point{50, 40},
		pinNames: map[int]string{0: "UNUSED", 2: "TX"},
		pins:     []placedPin{{index: 3, at: point{50, 50}, wireID: 20}},
	}
	ctx.block(bl, "/SUB", "SUB")
	portNet := g.Root(g.name("port:/SUB", "TX"))
	unusedNet := g.Root(g.name("port:/SUB", "UNUSED"))
	if portNet != g.Root(ctx.local(2)) || portNet == g.Root(ctx.local(1)) || unusedNet == portNet || len(s.Warnings) != 0 {
		t.Fatalf("block pin failed to match slot 2 or wireID 20: warnings=%v", s.Warnings)
	}
}

func TestIndexedJunctions(t *testing.T) {
	pg := &page{wires: []wire{
		{id: 1, a: point{-1000000, -64}, b: point{1000000, -64}, net: 1},
		{id: 2, a: point{-64, -64}, b: point{-64, 128}, net: 1},
		{id: 3, a: point{64, -64}, b: point{64, 128}, net: 2},
		{id: 4, a: point{128, -64}, b: point{128, 128}, net: 1, bus: true},
	}}
	s := &Sheet{}
	c := newPageContext(newGraph(), s, pg)
	c.drawWires(2)
	if len(s.Items) != 5 || s.Items[4].Kind != "junction" || s.Items[4].Points[0] != (point{-64, -64}).xy() {
		t.Fatal("junctions must only join wires on the same net")
	}
	if c.touch(point{64, -64}, 0, 0) != 0 || c.touch(point{64, -64}, 3, 0) != c.local(2) {
		t.Fatal("ambiguous contact or explicit wire")
	}
}

func TestMissingSubsheetLimit(t *testing.T) {
	pg := &page{blocks: []block{{folder: "missing"}}}
	d := &dsn{lib: &library{}, folders: map[string][]*page{"root": {pg}}}
	i := importer{doc: &Document{Pages: make([]*Sheet, maxSheets-1)}, graph: newGraph(), active: map[string]bool{}}
	if err := i.walk(designFolder{dsn: d, folder: "root"}, "/", nil, 0); err == nil || len(i.doc.Pages) > maxSheets {
		t.Fatal("missing sheet exceeded page budget")
	}
}
