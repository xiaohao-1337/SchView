// Adapted for SchView from Agni v0.15.14 (Apache-2.0). See README.md and ThirdParty/Agni-NOTICE.
package orcad

import "encoding/binary"

// primKind is a symbol primitive's type byte.
type primKind byte

const (
	primRect     primKind = 40
	primLine     primKind = 41
	primArc      primKind = 42
	primEllipse  primKind = 43
	primPolygon  primKind = 44
	primPolyline primKind = 45
	primText     primKind = 46
	primBezier   primKind = 87
	primOLE      primKind = 90
	primVector   primKind = 48
)

// prim stores symbol-local points with Y increasing downward. Arcs use two box corners
// followed by their start and end points in counterclockwise page order.
type prim struct {
	image  []byte
	kind   primKind
	pts    []point
	filled bool
	text   string
	font   int
}

// drawing records the symbol bounds, decoded primitives and unhandled type IDs.
type drawing struct {
	prims   []prim
	box     [2]point // the box's corners in the symbol's frame
	unknown []int
}

func (d drawing) width() int32  { return d.box[1].x - d.box[0].x }
func (d drawing) height() int32 { return d.box[1].y - d.box[0].y }

// readDrawing stops before the eight-byte bounding box preceding the pin list.
// Record lengths exclude the two type bytes. Text also has eight trailing padding bytes.
func readDrawing(b []byte, f frame, pinStop int) drawing {
	var d drawing
	end := f.end()
	if pinStop >= f.body+8 && pinStop <= end {
		bx := &cursor{b: b[:pinStop], p: pinStop - 8}
		d.box = [2]point{{int32(bx.i16()), int32(bx.i16())}, {int32(bx.i16()), int32(bx.i16())}}
		end = pinStop - 8
	}
	c := &cursor{b: b[:end], p: f.body}
	c.lzt() // name
	c.lzt() // source library
	c.u32() // colour
	n := int(c.u16())
	for i := 0; i < n && c.err == nil; i++ {
		for c.err == nil {
			if c.p+8 <= len(c.b) && allZero(c.b[c.p:c.p+8]) {
				c.p += 8
				continue
			}
			if c.p+8 <= len(c.b) && string(c.b[c.p:c.p+4]) == string(preamble) {
				c.p += 8 + int(binary.LittleEndian.Uint32(c.b[c.p+4:]))
				continue
			}
			break
		}
		if !c.need(10) {
			break
		}
		start := c.p
		kind := primKind(c.b[c.p])
		if c.b[c.p+1] != byte(kind) {
			break
		}
		if kind == primVector {
			c.p++ // external type tag, then a full vector frame
			d.prims = append(d.prims, readVector(c, point{}, 0, &d.unknown)...)
			continue
		}
		length := int(binary.LittleEndian.Uint32(c.b[c.p+2:]))
		next := start + 2 + length
		if kind == primText {
			next += 8
		}
		if length < 8 || next > len(c.b) {
			break
		}
		body := &cursor{b: c.b[:next], p: start + 10}
		if p, ok := readPrim(body, kind); ok && body.err == nil {
			d.prims = append(d.prims, p)
		} else {
			d.unknown = append(d.unknown, int(kind))
		}
		c.p = next
	}
	return d
}

func allZero(b []byte) bool {
	for _, x := range b {
		if x != 0 {
			return false
		}
	}
	return true
}

func readPrim(c *cursor, kind primKind) (prim, bool) {
	p := prim{kind: kind}
	box := func() {
		p.pts = append(p.pts, point{c.i32(), c.i32()}, point{c.i32(), c.i32()})
	}
	switch kind {
	case primOLE:
		box()
		p.image = embeddedPreview(c)
		if p.image == nil {
			return p, false
		}
	case primLine:
		box()
	case primRect, primEllipse:
		box()
		c.u32() // line style
		c.u32() // line width
		p.filled = c.u32() != 1
	case primArc:
		box()
		p.pts = append(p.pts, point{c.i32(), c.i32()}, point{c.i32(), c.i32()})
	case primPolygon, primPolyline, primBezier:
		c.u32() // line style
		c.u32() // line width
		if kind == primPolygon {
			p.filled = c.u32() != 1
			c.u32() // hatch style
		}
		for n := int(c.u16()); n > 0 && c.err == nil; n-- {
			y := c.i16() // points are stored Y first
			x := c.i16()
			p.pts = append(p.pts, point{int32(x), int32(y)})
		}
	case primText:
		box()
		p.pts = []point{{c.i32(), c.i32()}}
		p.font = int(c.u16())
		c.skip(2)
		p.text = c.lzt()
	default:
		return p, false
	}
	return p, true
}

// A vector has its own origin and contains framed drawing commands. Flatten
// these local translations before the placement rotation/mirror is applied.
func readVector(c *cursor, base point, depth int, unknown *[]int) []prim {
	if depth >= 32 {
		c.fail("vector nesting too deep")
		return nil
	}
	f := c.frame()
	if c.err != nil {
		return nil
	}
	sub := &cursor{b: c.b[:f.end()], p: c.p}
	c.p = f.end()
	origin := point{base.x + int32(sub.i16()), base.y + int32(sub.i16())}
	var out []prim
	for count := int(sub.u16()); count > 0 && sub.err == nil; count-- {
		kind := primKind(sub.u8())
		if sub.u8() != 0 {
			sub.fail("wrong vector primitive prefix")
			break
		}
		if kind == primVector {
			out = append(out, readVector(sub, origin, depth+1, unknown)...)
		} else {
			if sub.u8() != byte(kind) {
				sub.fail("wrong vector primitive type")
				break
			}
			start := sub.p
			length := int(sub.u32())
			sub.skip(4)
			if kind == primText {
				length += 8
			}
			end := start + length
			if length < 8 || end > len(sub.b) {
				sub.fail("invalid vector primitive length")
				break
			}
			body := &cursor{b: sub.b[:end], p: sub.p}
			pr, ok := readPrim(body, kind)
			if ok && body.err == nil {
				for i := range pr.pts {
					pr.pts[i].x += origin.x
					pr.pts[i].y += origin.y
				}
				out = append(out, pr)
			} else {
				*unknown = append(*unknown, int(kind))
			}
			sub.p = end
		}
		if sub.p+8 <= len(sub.b) && string(sub.b[sub.p:sub.p+4]) == string(preamble) {
			sub.skip(4)
			sub.skip(int(sub.u32()))
		}
	}
	if sub.err != nil {
		*unknown = append(*unknown, int(primVector))
	}
	return out
}
