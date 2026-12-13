// Placed-object field mappings adapted from TRACE Boardviewer, commit
// 4082c45bf2ab58f6ff3edbcfc1272bcf189c2be7. Copyright (c) 2026 TRACE Boardviewer contributors.
// MIT license: README.md and ThirdParty/TRACE-LICENSE. Layered graphics and navigation added for SchView.
// Geometry follows the public Allegro format notes at
// https://dev-docs.kicad.org/en/import-formats/allegro/
package allegro

import (
	"bytes"
	"crypto/sha256"
	"fmt"
	"math"
	"path/filepath"
	"sort"

	"schview/internal/diagnostic"
	"schview/internal/inputfile"
	"schview/internal/schematic"
)

type extent struct {
	min, max schematic.XY
	valid    bool
}

func (e *extent) include(p schematic.XY) {
	if !e.valid {
		e.min, e.max, e.valid = p, p, true
		return
	}
	for i := range p {
		e.min[i] = math.Min(e.min[i], p[i])
		e.max[i] = math.Max(e.max[i], p[i])
	}
}

type board struct {
	*database
	page       *schematic.Sheet
	nets       map[int]string
	bodies     map[int]*extent
	fonts      []float64
	copper     int
	textOwners map[int]int
	packages   map[int]string
}

func (db *database) point(r block, i int) schematic.XY {
	return schematic.XY{r.signed(i) / db.countsPerMil, -r.signed(i+4) / db.countsPerMil}
}
func (db *database) typed(key int, tag byte) block {
	if r := db.records[key]; len(r) > 0 && r[0] == tag {
		return r
	}
	return nil
}
func Read(path string) (*schematic.Document, error) {
	path, err := filepath.Abs(path)
	if err != nil {
		return nil, err
	}
	data, err := inputfile.Read(path)
	if err != nil {
		return nil, err
	}
	db, err := decode(data)
	if err != nil {
		return nil, err
	}
	p := &schematic.Sheet{Name: filepath.Base(path), Source: path, Warnings: []*diagnostic.Message{}}
	b := &board{database: db, page: p, nets: map[int]string{}, bodies: map[int]*extent{}, copper: db.copperCount()}
	b.collect()
	if err := b.finish(); err != nil {
		return nil, err
	}
	return &schematic.Document{Format: fmt.Sprintf("Cadence Allegro %d.%d", db.version/10, db.version%10), Parser: "SchView-Allegro/1",
		Pages: []*schematic.Sheet{p}, Nets: b.nets, Files: map[string]string{path: fmt.Sprintf("%x", sha256.Sum256(data))}}, nil
}

func (b *board) collect() {
	b.textOwners = map[int]int{}
	b.packages = map[int]string{}
	for _, r := range b.order {
		if r[0] == 0x2b {
			// Footprint definitions and placed instances share geometry types.
			b.markTextChain(r.u32(52), 0)
			name := b.strings[r.u32(8)]
			for inst := b.typed(r.u32(36), 0x2d); inst != nil; inst = b.typed(inst.u32(8), 0x2d) {
				key := inst.u32(4)
				if _, seen := b.packages[key]; seen {
					break
				}
				b.packages[key] = name
			}
		}
		if r[0] == 0x2d {
			textOffset := 52
			if b.version == 166 {
				textOffset = 44
			}
			b.markTextChain(r.u32(textOffset), r.u32(4))
		}
		if r[0] == 0x32 {
			owner := 0
			if inst := b.typed(r.u32(b.padOwner), 0x2d); inst != nil {
				owner = inst.u32(4)
			}
			b.markTextChain(r.u32(len(r)-24), owner)
		}
	}
	ext := 0
	if b.version >= 174 {
		ext = 4
	}
	objects := 0
	for _, r := range b.order {
		switch r[0] {
		case 1, 0x15, 0x16, 0x17, 0x32, 0x33, 0x30, 0x2d:
			objects++
		case 0x1b:
			b.nets[r.u32(4)] = b.strings[r.u32(12)]
		case 0x36:
			if r.u16(2) == 8 {
				count, first, stride := r.u32(16), 32+ext, 64+ext
				if b.version == 166 {
					count, first, stride = r.u32(12), 28, 32
				}
				for i := 0; i < count; i++ {
					b.fonts = append(b.fonts, r.signed(first+i*stride+8)/b.countsPerMil)
				}
			}
		}
	}
	b.page.Items = make([]schematic.Item, 0, objects)
	for _, r := range b.order {
		switch r[0] {
		case 1, 0x15, 0x16, 0x17:
			b.segment(r)
		case 0x32:
			b.pad(r)
		case 0x33:
			b.via(r)
		case 0x30:
			b.label(r, ext)
		}
	}
	for _, r := range b.order {
		if r[0] != 0x2d {
			continue
		}
		ref := b.ref(r)
		if ref == "" {
			continue
		}
		box := b.bodies[r.u32(4)]
		if box == nil {
			p := b.point(r, b.position)
			box = &extent{min: schematic.XY{p[0] - 5, p[1] - 5}, max: schematic.XY{p[0] + 5, p[1] + 5}}
		}
		it := b.page.Add("footprint", box.min, box.max)
		it.Layer, it.Ref = b.partLayer(r), ref
		it.Text = b.packages[r.u32(4)]
	}
}
func (b *board) markTextChain(key, owner int) {
	for r := b.records[key]; len(r) >= 12 && (r[0] == 3 || r[0] == 0x30); r = b.records[r.u32(8)] {
		id := r.u32(4)
		if _, seen := b.textOwners[id]; seen {
			break
		}
		b.textOwners[id] = owner
	}
}
func (b *board) partLayer(inst block) int {
	if inst[2] == 1 {
		return layerID(6, byte(b.copper-1))
	}
	return layerID(6, 0)
}
func (b *board) ref(inst block) string {
	if info := b.typed(inst.u32(b.instanceInfo), 7); info != nil {
		return b.strings[info.u32(b.instanceRef)]
	}
	return ""
}
func (b *board) net(assign int) int {
	if r := b.typed(assign, 4); r != nil {
		return r.u32(12)
	}
	return 0
}

func (b *board) segment(r block) {
	parent := b.records[r.u32(12)]
	if len(parent) < 16 {
		return
	}
	class, sub := parent[2], parent[3]
	if class == 0 || int(class) >= len(b.layerMap) || b.typed(parent.u32(12), 0x2b) != nil {
		return
	}
	kind := "graphic"
	switch parent[0] {
	case 5:
		kind = "track"
	case 0x14, 0x28:
		if (class == 1 || class == 4) && (sub == 0xea || sub == 0xfd) {
			kind = "outline"
		} else if class == 6 && parent[0] == 0x28 {
			kind = "fill"
		} else if b.typed(parent.u32(12), 0x2d) != nil {
			kind = "symbolGraphic"
		}
	default:
		return
	}
	it := b.page.Add(kind, b.point(r, b.segmentPosition), b.point(r, b.segmentPosition+8))
	it.Layer = layerID(class, sub)
	if inst := b.typed(parent.u32(12), 0x2d); inst != nil {
		it.Ref = b.ref(inst)
	}
	it.StrokeWidth = math.Abs(r.signed(b.segmentPosition-4)) / b.countsPerMil
	if r[0] == 1 {
		it.Points = b.arc(r, it.Points)
	}
}

// Arc doubles store the high 32-bit word first; each word is little-endian.
func (b *board) arc(r block, ends []schematic.XY) []schematic.XY {
	base := b.segmentPosition + 16
	value := func(off int) float64 {
		return math.Float64frombits(uint64(r.u32(off))<<32|uint64(r.u32(off+4))) / b.countsPerMil
	}
	x, y, radius := value(base), -value(base+8), value(base+16)
	if !(radius > 0 && radius < 1e8 && math.Abs(x) < 1e8 && math.Abs(y) < 1e8) {
		return ends
	}
	a, z := ends[0], ends[1]
	start, end := math.Atan2(a[1]-y, a[0]-x), math.Atan2(z[1]-y, z[0]-x)
	sweep := end - start
	if r[3]&0x40 != 0 {
		if sweep <= 0 {
			sweep += 2 * math.Pi
		}
	} else if sweep >= 0 {
		sweep -= 2 * math.Pi
	}
	steps := int(math.Ceil(math.Abs(sweep) / (math.Pi / 24)))
	points := make([]schematic.XY, 1, max(2, steps+1))
	points[0] = a
	for i := 1; i < steps; i++ {
		sin, cos := math.Sincos(start + sweep*float64(i)/float64(steps))
		points = append(points, schematic.XY{x + radius*cos, y + radius*sin})
	}
	return append(points, z)
}

func (b *board) pad(r block) {
	inst := b.typed(r.u32(b.padOwner), 0x2d)
	if inst == nil {
		return
	}
	a, z := b.point(r, len(r)-16), b.point(r, len(r)-8)
	layer := b.partLayer(inst)
	geom := b.typed(r.u32(b.padGeom), 0x0d)
	if geom != nil {
		at := 24
		if b.version >= 174 {
			at = 28
		}
		if stack := b.typed(geom.u32(at), 0x1c); stack != nil && stack.u32(b.drill) > 0 && stack[3] == 0 && stack.u16(b.layerCount) == b.copper {
			layer = multiLayer
		}
	}
	it := b.page.Add("pad", a, schematic.XY{z[0], a[1]}, z, schematic.XY{a[0], z[1]})
	it.Filled, it.Layer, it.Ref, it.Net = true, layer, b.ref(inst), b.net(r.u32(12))
	if num := b.typed(r.u32(b.padNumber), 8); num != nil {
		it.Number = b.strings[num.u32(b.numberString)]
	}
	key := inst.u32(4)
	if b.bodies[key] == nil {
		b.bodies[key] = &extent{}
	}
	b.bodies[key].include(a)
	b.bodies[key].include(z)
}
func (b *board) via(r block) {
	a, z := b.point(r, len(r)-16), b.point(r, len(r)-8)
	it := b.page.Add("via", a, z)
	it.Layer, it.Filled, it.Net = multiLayer, true, b.net(r.u32(12))
	if stack := b.typed(r.u32(b.viaStack), 0x1c); stack != nil {
		it.Hole = float64(stack.u32(b.drill)) / b.countsPerMil
	}
}
func (b *board) label(r block, ext int) {
	if r[2] == 0 || int(r[2]) >= len(b.layerMap) || b.typed(r.u32(12), 0x2b) != nil {
		return
	}
	owner, owned := b.textOwners[r.u32(4)]
	if owned && owner == 0 {
		return
	}
	g := b.typed(r.u32(b.textGraphic+ext), 0x31)
	if g == nil {
		return
	}
	raw := g[24+ext : 24+ext+g.u16(22)]
	if i := bytes.IndexByte(raw, 0); i >= 0 {
		raw = raw[:i]
	}
	if len(raw) == 0 {
		return
	}
	it := b.page.Add("legend", b.point(r, b.textPosition+ext))
	it.Text, it.Layer = inputfile.Decode(raw), layerID(r[2], r[3])
	if inst := b.typed(owner, 0x2d); inst != nil {
		it.Ref = b.ref(inst)
	}
	it.Angle = -r.signed(b.textAngle+ext) / 1000
	it.Mirrored = r[23]&1 != 0
	it.Height = 25
	font := int(r[20])
	if font > 0 && font <= len(b.fonts) && b.fonts[font-1] > 0 {
		it.Height = int64(math.Max(1, math.Round(b.fonts[font-1])))
	}
	switch r[22] {
	case 2:
		it.Align = "right"
	case 3:
		it.Align = "center"
	}
}
func (b *board) finish() error {
	var all, physical extent
	outlines := map[int]*extent{}
	layers := map[int]bool{}
	for i := 0; i < b.copper; i++ {
		layers[layerID(6, byte(i))] = true
	}
	for _, it := range b.page.Items {
		layers[it.Layer] = true
		for _, p := range it.Points {
			all.include(p)
			if it.Kind == "outline" {
				if outlines[it.Layer] == nil {
					outlines[it.Layer] = &extent{}
				}
				outlines[it.Layer].include(p)
			}
			if it.Kind == "pad" || it.Kind == "track" {
				physical.include(p)
			}
		}
	}
	if !all.valid {
		return diagnostic.New("No viewable PCB objects were found.")
	}
	// Drawing layers can also hold off-board fabrication details. Fit the populated board.
	box := physical
	for _, e := range outlines {
		if !physical.valid || e.min[0] <= physical.max[0] && e.max[0] >= physical.min[0] && e.min[1] <= physical.max[1] && e.max[1] >= physical.min[1] {
			box.include(e.min)
			box.include(e.max)
		}
	}
	if !box.valid {
		box = all
	}
	margin := math.Max(5, 0.025*math.Max(box.max[0]-box.min[0], box.max[1]-box.min[1]))
	b.page.Width, b.page.Height = box.max[0]-box.min[0]+2*margin, box.max[1]-box.min[1]+2*margin
	origin := schematic.XY{box.min[0] - margin, margin - box.min[1]}
	b.page.BoardOrigin = &origin
	for _, it := range b.page.Items {
		for i := range it.Points {
			it.Points[i][0] += margin - box.min[0]
			it.Points[i][1] += margin - box.min[1]
		}
	}
	for id := range layers {
		b.page.Layers = append(b.page.Layers, b.layer(id))
	}
	sort.Slice(b.page.Layers, func(i, j int) bool {
		a, z := b.page.Layers[i].ID, b.page.Layers[j].ID
		if (a>>8 == 6) != (z>>8 == 6) {
			return a>>8 == 6
		}
		return a < z
	})
	b.page.Warn(diagnostic.New("Pads use their placed bounds. Copper pours show their contours."))
	return nil
}
