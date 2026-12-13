package schematic

import "math"

// WireIndex narrows point queries to nearby segments. Each format checks exact contact.
type WireIndex struct {
	cells map[[2]int][]int
	long  []int
}

func wireCell(x float64) int { return int(math.Floor(x / 64)) }

func (w *WireIndex) Add(i int, a, b XY, tolerance float64) {
	x0, x1 := wireCell(min(a[0], b[0])-tolerance), wireCell(max(a[0], b[0])+tolerance)
	y0, y1 := wireCell(min(a[1], b[1])-tolerance), wireCell(max(a[1], b[1])+tolerance)
	// Bound storage even when a diagonal spans the entire coordinate range.
	if (x1-x0+1)*(y1-y0+1) > 64 {
		w.long = append(w.long, i)
		return
	}
	if w.cells == nil {
		w.cells = make(map[[2]int][]int)
	}
	for x := x0; x <= x1; x++ {
		for y := y0; y <= y1; y++ {
			k := [2]int{x, y}
			w.cells[k] = append(w.cells[k], i)
		}
	}
}

func (w *WireIndex) Visit(p XY, visit func(int) bool) {
	for _, i := range w.cells[[2]int{wireCell(p[0]), wireCell(p[1])}] {
		if !visit(i) {
			return
		}
	}
	for _, i := range w.long {
		if !visit(i) {
			return
		}
	}
}
