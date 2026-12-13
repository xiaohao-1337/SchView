// Adapted for SchView from Agni v0.15.14 (Apache-2.0). See README.md and ThirdParty/Agni-NOTICE.
package orcad

import "schview/internal/diagnostic"

type occurrence struct {
	ref    string // the occurrence's designator, "" when the design annotates instances instead
	nested *scope
}

type scope struct {
	occ map[uint32]*occurrence // by target
}

func (s *scope) find(target uint32) *occurrence {
	if s == nil {
		return nil
	}
	return s.occ[target]
}

// parseHierarchy resolves instance designators that appear as templates on the page.
func parseHierarchy(b []byte) (*scope, error) {
	c := &cursor{b: b}
	if c.u8() != typeOccurrence {
		return nil, diagnostic.New("the Hierarchy stream does not open with an occurrence record")
	}
	c.u32()
	c.u32()
	c.lzt() // the view's name
	c.skip(7)
	for n := int(c.u16()); n > 0 && c.err == nil; n-- { // the root's power table
		c.frame()
		c.u32()
		c.lzt()
	}
	s := readScope(c, 0)
	if c.err != nil {
		return nil, diagnostic.Wrap("Hierarchy stream", c.err)
	}
	return s, nil
}

const maxDepth = 64

func readScope(c *cursor, depth int) *scope {
	s := &scope{occ: map[uint32]*occurrence{}}
	if depth > maxDepth {
		c.fail("occurrence tree is more than %@ deep", maxDepth)
		return s
	}
	for n := int(c.u16()); n > 0 && c.err == nil; n-- { // net names along this path
		c.frame()
		c.u32()
		c.lzt()
	}
	for n := int(c.u16()); n > 0 && c.err == nil; n-- { // title blocks
		c.frame()
		c.skip(8)
	}
	for n := int(c.u32()); n > 0 && c.err == nil; n-- { // globals and off-page connectors
		c.frame()
		c.skip(8)
	}
	if c.err == nil && c.p+4 <= len(c.b) && string(c.b[c.p:c.p+4]) == string(preamble) { // a bare separator
		c.p += 4
		c.skip(int(c.u32()))
	}
	for n := int(c.u16()); n > 0 && c.err == nil; n-- {
		c.frame()
		c.u32() // the occurrence's own id
		target := c.u32()
		var o occurrence
		if c.u8() != typeOccurrence && c.err == nil {
			c.fail("occurrence has no inner marker")
		}
		c.skip(8)
		c.lzt() // folder
		o.ref = c.lzt()
		c.u32() // the unit this occurrence overrides
		for pins := int(c.u16()); pins > 0 && c.err == nil; pins-- {
			c.frame()
			c.skip(6)
		}
		o.nested = readScope(c, depth+1)
		if c.err == nil {
			s.occ[target] = &o
		}
	}
	return s
}
