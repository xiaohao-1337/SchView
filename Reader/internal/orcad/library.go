// Adapted for SchView from Agni v0.15.14 (Apache-2.0). See README.md and ThirdParty/Agni-NOTICE.
package orcad

import (
	"math"
	"strings"

	"schview/internal/diagnostic"
)

// Earlier Library versions use a different record layout.
const minVersionMajor = 3

// library is the Library stream: the format version and the string table that every property
// index in every other stream resolves against.
type library struct {
	major, minor uint16
	strs         []string
	root         string  // the root schematic folder under Views
	fonts        []int32 // each font's height as Windows stores it, lfHeight, 1-based in use
}

// fontHeight converts a 96-dpi LOGFONT height to 10-mil page units.
// Font indices start at one. An invalid index selects the first font.
func (l *library) fontHeight(i int) int64 {
	if len(l.fonts) == 0 {
		return 0
	}
	if i < 1 || i > len(l.fonts) {
		i = 1
	}
	h := int64(l.fonts[i-1])
	if h < 0 {
		h = -h
	}
	return int64(math.Round(float64(h) * 100 / 96))
}

// str is string i of the table. An index past the table is "", as Capture writes 0 for none.
func (l *library) str(i uint32) string {
	if int(i) < len(l.strs) {
		return l.strs[i]
	}
	return ""
}

// props resolves a structure's property pairs into names and values.
func (l *library) props(pairs [][2]uint32) map[string]string {
	out := map[string]string{}
	for _, p := range pairs {
		if k := l.str(p[0]); k != "" {
			out[k] = l.str(p[1])
		}
	}
	return out
}

const (
	logfontSize      = 60
	pageSettingsSize = 156
)

func parseLibrary(b []byte) (*library, error) {
	c := &cursor{b: b}
	if !c.need(32) {
		return nil, diagnostic.New("the Library stream is %@ bytes, shorter than its header", len(b))
	}
	intro := strings.TrimRight(string(b[:32]), "\x00")
	if i := strings.IndexByte(intro, 0); i >= 0 {
		intro = intro[:i]
	}
	if !strings.HasPrefix(intro, "OrCAD Windows Design") {
		return nil, diagnostic.New("not an OrCAD Capture design (its Library stream opens %@)", strings.TrimSpace(intro))
	}
	c.p = 32
	l := &library{major: c.u16(), minor: c.u16()}
	if c.err == nil && l.major < minVersionMajor {
		return nil, diagnostic.New("an OrCAD Capture design in the legacy format %@.%@, which SchView does not read", l.major, l.minor)
	}
	c.skip(12) // created, modified, four zero bytes
	fonts := int(c.u16())
	if fonts < 1 {
		c.fail("font count %@", fonts)
	}
	for i := 0; i < fonts-1 && c.err == nil; i++ {
		l.fonts = append(l.fonts, c.i32())
		c.skip(logfontSize - 4)
	}
	c.skip(2 * int(c.u16())) // the design template's font assignments
	c.skip(8)
	for i := 0; i < 8; i++ { // the eight named part fields
		c.lzt()
	}
	c.skip(pageSettingsSize)
	n := int(c.u32())
	if c.err == nil && n > len(b) {
		c.fail("string table of %@ entries in a %@-byte stream", n, len(b))
	}
	for i := 0; i < n && c.err == nil; i++ {
		l.strs = append(l.strs, c.lzt())
	}
	if c.err != nil {
		return nil, diagnostic.Wrap("Library stream", c.err)
	}
	// A missing root name leaves folder selection to the caller.
	for na := int(c.u16()); na > 0 && c.err == nil; na-- {
		c.lzt()
		c.lzt()
	}
	c.skip(8)
	if root := c.lzt(); c.err == nil {
		l.root = root
	}
	return l, nil
}
