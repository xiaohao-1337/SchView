package altium

import (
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
}
