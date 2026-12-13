// Adapted for SchView from Agni v0.15.14 (Apache-2.0). See README.md and ThirdParty/Agni-NOTICE.
package orcad

import (
	"sort"
	"strings"

	"schview/internal/diagnostic"
)

// Slot indices include gaps. The hot point defines electrical contact.
type symPin struct {
	slot     int
	name     string
	leg, hot point
}

type libPart struct {
	pins  []symPin
	draw  drawing
	props map[string]string
	// In the trailing flags, bit 0 shows names and bit 2 hides numbers.
	showNames, showNumbers bool
}

// Ports, power symbols, off-page connectors and title blocks share this layout.
type symbol struct {
	pins []symPin
	draw drawing
}

// Empty slots retain their physical pin indices.
type pkgDevice struct{ pins []string }
type pkg struct{ devices []pkgDevice }

// Page symbols with the same name can have different hot points in different libraries.
type cache struct {
	parts    map[string]*libPart           // by cache name, such as "RESISTOR.Normal"
	packages map[string]*pkg               // by package name, such as "RESISTOR"
	symbols  map[string]map[string]*symbol // cache name, then source library
}

func (c *cache) symbol(name, source string) *symbol {
	variants := c.symbols[name]
	if s := variants[strings.ToUpper(source)]; s != nil {
		return s
	}
	if len(variants) == 1 {
		for _, s := range variants {
			return s
		}
	}
	return nil
}

const (
	sectionSymbols      = 0
	sectionLibraryParts = 1
	sectionPackages     = 3
)

func parseCache(b []byte, lib *library) (*cache, error) {
	out := &cache{parts: map[string]*libPart{}, packages: map[string]*pkg{}, symbols: map[string]map[string]*symbol{}}
	c := &cursor{b: b}
	if c.u16() != 0 {
		return nil, diagnostic.New("the Cache stream has no leading marker")
	}
	for sec := 0; sec < 4 && c.err == nil; sec++ {
		for groups := int(c.u16()); groups > 0 && c.err == nil; groups-- {
			name := c.lzt()
			for variants := int(c.u16()); variants > 0 && c.err == nil; variants-- {
				source := strings.ToUpper(c.lzt())
				c.skip(8) // created, modified
				c.skip(2) // entry type, pad
				f := c.frame()
				if c.err != nil {
					break
				}
				switch {
				case sec == sectionLibraryParts && f.typ == typeLibraryPart:
					if _, seen := out.parts[name]; !seen {
						pins, stop := symbolPins(b, f)
						lp := &libPart{pins: pins, draw: readDrawing(b, f, stop), props: lib.props(f.props)}
						if e := f.end(); e >= f.body+2 {
							flags := uint16(b[e-2]) | uint16(b[e-1])<<8
							lp.showNames, lp.showNumbers = flags&1 != 0, flags&4 == 0
						}
						out.parts[name] = lp
					}
				case sec == sectionSymbols:
					if out.symbols[name] == nil {
						out.symbols[name] = map[string]*symbol{}
					}
					if _, seen := out.symbols[name][source]; !seen {
						pins, stop := symbolPins(b, f)
						out.symbols[name][source] = &symbol{pins: pins, draw: readDrawing(b, f, stop)}
					}
				case sec == sectionPackages && f.typ == typePackage:
					if _, seen := out.packages[name]; !seen {
						if p, err := parsePackage(b, f); err == nil {
							out.packages[name] = p
						}
					}
				}
				c.p = f.end()
			}
		}
	}
	if c.err != nil {
		return nil, diagnostic.Wrap("Cache stream", c.err)
	}
	return out, nil
}

// Unknown drawing records can precede the pin slots. Validate the trailing count too.
func symbolPins(b []byte, f frame) ([]symPin, int) {
	for _, s := range sortedStops(f) {
		if s <= f.body {
			continue
		}
		c := &cursor{b: b[:f.end()], p: s}
		var pins []symPin
		n := int(c.u16())
		for slot := 0; slot < n && c.err == nil; slot++ {
			if c.need(1) && b[c.p] == 0 { // a skipped slot keeps its index
				c.p++
				continue
			}
			pf := c.frame()
			if c.err == nil && pf.typ != typeSymPinScalar && pf.typ != typeSymPinBus {
				c.fail("pin slot %@ is a type-%@ structure", slot, pf.typ)
			}
			sp := symPin{slot: slot, name: c.lzt()}
			sp.leg = point{c.i32(), c.i32()}
			sp.hot = point{c.i32(), c.i32()}
			c.skip(4) // shape bits and two uninitialised bytes
			c.skip(4) // port type
			if c.err == nil {
				pins = append(pins, sp)
				c.p = pf.end()
			}
		}
		c.u16() // the property count that follows the pins
		if c.err == nil {
			return pins, s
		}
	}
	return nil, 0
}

func sortedStops(f frame) []int {
	out := append([]int(nil), f.stops...)
	sort.Ints(out)
	return out
}

func parsePackage(b []byte, f frame) (*pkg, error) {
	c := &cursor{b: b[:f.end()], p: f.body}
	c.lzt() // name
	c.lzt() // source library
	c.lzt() // ref-des prefix
	c.lzt()
	c.lzt() // footprint
	p := &pkg{}
	for n := int(c.u16()); n > 0 && c.err == nil; n-- {
		df := c.frame()
		if c.err == nil && df.typ != typeDevice {
			c.fail("package device is a type-%@ structure", df.typ)
		}
		c.lzt() // unit
		var d pkgDevice
		c.lzt() // ref-des
		for slots := int(c.u16()); slots > 0 && c.err == nil; slots-- {
			if c.need(2) && b[c.p] == 0xFF && b[c.p+1] == 0xFF {
				c.p += 2
				d.pins = append(d.pins, "")
				continue
			}
			d.pins = append(d.pins, c.lzt())
			c.u8() // bit 7 marks the pin ignored
		}
		if c.err == nil {
			p.devices = append(p.devices, d)
			c.p = df.end()
		}
	}
	return p, c.err
}
