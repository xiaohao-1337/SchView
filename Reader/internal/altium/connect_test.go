package altium

import (
	"os"
	"path/filepath"
	"strconv"
	"testing"

	"schview/internal/schematic"
)

func TestWireJunctions(t *testing.T) {
	for _, dot := range []bool{false, true} {
		n := newNetworks(project{scope: global})
		a, b, branch := n.New(), n.New(), n.New()
		w := wiring{segments: []segment{{xy{0, 5}, xy{10, 5}, a}, {xy{5, 0}, xy{5, 10}, b}, {xy{7, 5}, xy{7, 8}, branch}},
			ends: []contact{{xy{7, 5}, branch}}}
		if dot {
			w.dots = []xy{{5, 5}}
		}
		label := n.identifier("p", "label", "Clock")
		w.contacts = []contact{{xy{3.5, 5}, label}}
		w.attach(&schematic.Sheet{}, n)
		if (n.Root(a) == n.Root(b)) != dot || n.Root(a) != n.Root(branch) || n.Root(a) != n.Root(label) {
			t.Fatal("crossing, T connection or mid-segment label", dot)
		}
	}
}

func TestPortConnections(t *testing.T) {
	for _, tc := range []struct {
		name, connectedEnd                                 string
		vertical, originWire, endWire, wantOrigin, wantEnd bool
	}{
		{"origin only", "", false, true, false, true, false},
		{"far end only", "", false, false, true, false, true},
		{"vertical far end", "", true, false, true, false, true},
		{"both wired", "", false, true, true, true, true},
		{"stored origin", "1", true, true, true, true, false},
		{"stored far end", "2", false, true, true, false, true},
		{"stored both", "3", true, true, true, true, true},
		{"stored neither", "0", false, true, true, false, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			port := record{"RECORD": "18", "NAME": "TX", "LOCATION.X": "100", "LOCATION.Y": "100", "WIDTH": "50", "WIDTH_FRAC": "50000", "STYLE": "2", "CONNECTEDEND": tc.connectedEnd}
			endX, endY := 150, 100
			fractionAxis := "X1_FRAC"
			if tc.vertical {
				port["STYLE"] = "5"
				endX, endY = 100, 150
				fractionAxis = "Y1_FRAC"
			}
			wire := func(x, y int) record {
				return record{"RECORD": "27", "LOCATIONCOUNT": "2", "X1": strconv.Itoa(x), "Y1": strconv.Itoa(y),
					"X2": strconv.Itoa(x + 5), "Y2": strconv.Itoa(y + 5)}
			}
			rows := []record{{"RECORD": "31"}, port}
			var expected []bool
			if tc.originWire {
				rows = append(rows, wire(100, 100))
				expected = append(expected, tc.wantOrigin)
			}
			if tc.endWire {
				w := wire(endX, endY)
				w[fractionAxis] = "50000"
				rows = append(rows, w)
				expected = append(expected, tc.wantEnd)
			}
			s := &schematic.Sheet{Source: "sheet"}
			n := newNetworks(project{scope: flat, portNames: true})
			if err := projectSheet(s, rows, n); err != nil {
				t.Fatal(err)
			}
			n.finish(&schematic.Document{Pages: []*schematic.Sheet{s}, Nets: map[int]string{}})
			for i, want := range expected {
				if (s.Items[0].Net == s.Items[i+1].Net) != want {
					t.Errorf("wire %d: want connected=%v", i, want)
				}
			}
		})
	}
}

func TestHiddenPinScope(t *testing.T) {
	for _, scope := range []int{flat, hierarchical, global, strictHierarchy} {
		n := newNetworks(project{scope: scope})
		var hidden, power []int
		for _, source := range []string{"A", "B"} {
			s := sheetBuilder{Sheet: &schematic.Sheet{Source: source}, nets: n}
			s.pin(record{"PINCONGLOMERATE": "4", "HIDDENNETNAME": "VCC"}, &component{})
			hidden = append(hidden, n.Root(s.Items[0].Net))
			power = append(power, n.Root(n.identifier(source, "power", "VCC")))
		}
		if hidden[0] != n.Root(hidden[1]) || (n.Root(power[0]) == n.Root(power[1])) != (scope != strictHierarchy) ||
			(n.Root(hidden[0]) == n.Root(power[0])) != (scope != strictHierarchy) {
			t.Errorf("scope %d: hidden pins %v, visible power ports %v", scope, hidden, power)
		}
	}
}

func TestRelocateDuplicateBasenames(t *testing.T) {
	dir, root := t.TempDir(), t.TempDir()
	project := filepath.Join(dir, "board.PrjPcb")
	manifest := "[Design]\n[Document1]\nDocumentPath=A/io.SchDoc\n[Document2]\nDocumentPath=B/IO.SchDoc\n"
	if err := os.WriteFile(project, []byte(manifest), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "io.SchDoc"), nil, 0600); err != nil {
		t.Fatal(err)
	}
	doc, err := Read(project, root)
	if err != nil {
		t.Fatal(err)
	}
	if len(doc.Pages) != 2 || len(doc.Files) != 1 {
		t.Fatalf("expected two unresolved references, got %d pages and %d files", len(doc.Pages), len(doc.Files))
	}
	for _, page := range doc.Pages {
		if page.Width != 0 || len(page.Warnings) == 0 {
			t.Fatalf("missing sheet %s was silently resolved", page.Source)
		}
	}
	if got, err := resolve(dir, "A/io.SchDoc", root, true); err != nil || got != filepath.Join(root, "io.SchDoc") {
		t.Fatalf("unique basename fallback: got %s (%v)", got, err)
	}
	for _, ref := range []string{"A/io.SchDoc", "B/IO.SchDoc"} {
		path := filepath.Join(root, ref)
		if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, nil, 0600); err != nil {
			t.Fatal(err)
		}
		if got, err := resolve(dir, ref, root, false); err != nil || got != path {
			t.Fatalf("expected %s, got %s (%v)", path, got, err)
		}
	}
}
func TestNetScope(t *testing.T) {
	for _, mode := range []int{flat, global, hierarchical, strictHierarchy} {
		n := newNetworks(project{scope: mode})
		for _, k := range []string{"label", "port", "power"} {
			a := n.identifier("A", k, "Signal")
			b := n.identifier("B", k, "SIGNAL")
			expect := k == "label" && mode == global || k == "power" && mode != strictHierarchy || k == "port" && (mode == flat || mode == global)
			if (a == b) != expect {
				t.Fatalf("scope %d / %s", mode, k)
			}
		}
		if n.identifier("A", "label", "Signal") == n.identifier("A", "port", "Signal") {
			t.Fatal("joined a disconnected port to a label by name")
		}
	}
}
func TestPropertiesAndManifest(t *testing.T) {
	r := properties([]byte("|TEXT=legacy|%UTF8%Text=调试接口|Number=2\x00"))
	if r.text("TEXT") != "调试接口" || r.number("NUMBER") != 2 {
		t.Fatal(r)
	}
	p, err := parseProject([]byte("\uFEFF[Design]\r\nHierarchyMode=1\r\n[Document1]\r\nDocumentPath=dir\\a.SchDoc\r\n[Document2]\r\nDocumentPath=x.PcbDoc\r\n[OutputGroup1]\r\nDocumentPath=unused.SchDoc"))
	if err != nil || p.scope != flat || len(p.sheets) != 1 || p.sheets[0] != "dir/a.SchDoc" {
		t.Fatal(p, err)
	}
	if _, err := readRecords([]byte("not a SchDoc")); err == nil {
		t.Fatal("accepted an invalid file")
	}
	s := &schematic.Sheet{Source: "sheet"}
	rows := []record{
		{"RECORD": "31"},
		{"RECORD": "27", "LOCATIONCOUNT": "6", "X2": "10", "Y3": "10", "Y4": "20"},
	}
	if err := projectSheet(s, rows, newNetworks(project{scope: flat})); err != nil || len(s.Items) != 5 {
		t.Fatalf("sparse zero-coordinate wire rejected: err=%v items=%d", err, len(s.Items))
	}
}

func TestContactNearCellBoundary(t *testing.T) {
	n := newNetworks(project{})
	short, long, near, off, far := n.New(), n.New(), n.New(), n.New(), n.New()
	w := wiring{
		segments: []segment{{xy{-64, -10}, xy{-64, 10}, short}, {xy{-1e9, 64}, xy{1e9, 64}, long}},
		contacts: []contact{{xy{-64 - contactTolerance/2, 0}, near}, {xy{-64 - contactTolerance*2, 1}, off}, {xy{0, 64}, far}},
	}
	w.attach(&schematic.Sheet{}, n)
	if n.Root(near) != n.Root(short) || n.Root(off) == n.Root(short) || n.Root(far) != n.Root(long) {
		t.Fatal("wire index changed contact tolerance or dropped a long wire")
	}
}

func TestInvalidArcAngle(t *testing.T) {
	s := sheetBuilder{Sheet: &schematic.Sheet{}}
	for _, a := range []string{"NaN", "invalid", "-1e308"} {
		if err := s.graphic(record{"RECORD": "12", "STARTANGLE": a, "ENDANGLE": "1e308"}, nil); err == nil {
			t.Fatalf("accepted invalid arc span from %q", a)
		}
	}
}
