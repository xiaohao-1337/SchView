// Adapted for SchView from Agni v0.15.14 (Apache-2.0). See README.md and ThirdParty/Agni-NOTICE.
package orcad

import (
	"encoding/binary"
	"fmt"

	"schview/internal/diagnostic"
	"schview/internal/inputfile"
)

// cursor bounds-checks reads and retains the first error.
type cursor struct {
	b   []byte
	p   int
	err error
}

func (c *cursor) fail(format string, args ...any) {
	if c.err == nil {
		c.err = diagnostic.Wrap("Byte offset %@", diagnostic.New(format, args...), fmt.Sprintf("0x%X", c.p))
	}
}

func (c *cursor) need(n int) bool {
	if c.err != nil {
		return false
	}
	if n < 0 || c.p < 0 || n > len(c.b)-c.p {
		c.fail("record runs past the end of its stream")
		return false
	}
	return true
}

func (c *cursor) u8() byte {
	if !c.need(1) {
		return 0
	}
	c.p++
	return c.b[c.p-1]
}

func (c *cursor) u16() uint16 {
	if !c.need(2) {
		return 0
	}
	c.p += 2
	return binary.LittleEndian.Uint16(c.b[c.p-2:])
}

func (c *cursor) i16() int16 { return int16(c.u16()) } // #nosec G115 -- a signed field stored as two bytes

func (c *cursor) u32() uint32 {
	if !c.need(4) {
		return 0
	}
	c.p += 4
	return binary.LittleEndian.Uint32(c.b[c.p-4:])
}

func (c *cursor) i32() int32 { return int32(c.u32()) } // #nosec G115 -- a signed field stored as four bytes

func (c *cursor) skip(n int) {
	if c.need(n) {
		c.p += n
	}
}

// The u16 byte length excludes the required NUL terminator.
func (c *cursor) lzt() string {
	n := int(c.u16())
	if !c.need(n + 1) {
		return ""
	}
	s := inputfile.Decode(c.b[c.p : c.p+n])
	c.p += n
	if c.b[c.p] != 0 {
		c.fail("string of %@ bytes has no terminator", n)
		return ""
	}
	c.p++
	return s
}

const (
	typePage         = 10
	typeBlock        = 12
	typePart         = 13
	typeWireScalar   = 20
	typeWireBus      = 21
	typeLibraryPart  = 24
	typeSymPinScalar = 26
	typeSymPinBus    = 27
	typePackage      = 31
	typeDevice       = 32
	typeOccurrence   = 0x42
)

// longPrefixes fixes the prefix count by type. Probing can mistake an inner prefix for a record boundary.
var longPrefixes = map[byte]int{
	2: 3, 6: 3, 9: 1, 10: 2, 12: 3, 13: 4, 16: 2, 17: 2, 20: 2, 21: 2, 23: 3, 24: 5, 26: 2, 27: 2,
	29: 2, 31: 3, 32: 2, 33: 4, 34: 4, 35: 4, 37: 2, 38: 2, 39: 2, 48: 2, 49: 2, 55: 2, 56: 2, 57: 2,
	58: 2, 59: 2, 60: 2, 61: 2, 62: 2, 64: 4, 65: 3, 75: 4, 76: 4, 77: 3, 88: 2, 89: 2,
	0x42: 1, 0x43: 1, 0x44: 1, 0x45: 1, 0x52: 1, 0x5B: 1,
}

var preamble = []byte{0xFF, 0xE4, 0x5C, 0x39}

// Each prefix length is relative to its own offset. The first spans the full record.
type frame struct {
	typ   byte
	props [][2]uint32 // string-table indices: name, value
	body  int
	stops []int
}

func (f frame) end() int { return f.stops[0] }

func (c *cursor) frame() frame {
	start := c.p
	if !c.need(1) {
		return frame{}
	}
	t := c.b[c.p]
	n, ok := longPrefixes[t]
	if !ok {
		c.fail("structure type %@ is not one the format defines", t)
		return frame{}
	}
	f := frame{typ: t, stops: make([]int, n)}
	for i := 0; i < n; i++ {
		if c.u8() != t {
			c.fail("long prefix %@ of a type-%@ structure has another type", i, t)
			return frame{}
		}
		l := int(c.u32())
		if c.u32() != 0 {
			c.fail("long prefix %@ of a type-%@ structure has no zero pad", i, t)
			return frame{}
		}
		f.stops[i] = start + 9*i + 9 + l
	}
	if c.u8() != t {
		c.fail("short prefix of a type-%@ structure has another type", t)
		return frame{}
	}
	for np := int(c.i16()); np > 0 && c.err == nil; np-- {
		f.props = append(f.props, [2]uint32{c.u32(), c.u32()})
	}
	if !c.need(4) {
		return frame{}
	}
	if string(c.b[c.p:c.p+4]) != string(preamble) {
		c.fail("type-%@ structure has no preamble", t)
		return frame{}
	}
	c.p += 4
	c.skip(int(c.u32()))
	f.body = c.p
	for _, s := range f.stops {
		if s < f.body || s > len(c.b) {
			c.fail("type-%@ structure ends outside its stream", t)
			return frame{}
		}
	}
	return f
}

func (c *cursor) skipFrame() frame {
	f := c.frame()
	if c.err == nil {
		c.p = f.end()
	}
	return f
}
