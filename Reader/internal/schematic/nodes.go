package schematic

// Nodes joins electrical nodes. Zero is reserved for an unconnected object.
type Nodes struct{ parent []int }

func NewNodes() *Nodes    { return &Nodes{[]int{0}} }
func (g *Nodes) New() int { n := len(g.parent); g.parent = append(g.parent, n); return n }
func (g *Nodes) Root(n int) int {
	for n != g.parent[n] {
		g.parent[n] = g.parent[g.parent[n]]
		n = g.parent[n]
	}
	return n
}
func (g *Nodes) Join(a, b int) {
	if a != 0 && b != 0 {
		a, b = g.Root(a), g.Root(b)
		g.parent[max(a, b)] = min(a, b)
	}
}
