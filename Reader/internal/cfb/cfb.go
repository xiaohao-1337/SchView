// Adapted for SchView from Agni v0.15.14 (Apache-2.0). See README.md and ThirdParty/Agni-NOTICE.

// Package cfb reads storages and streams from an MS-CFB container.
package cfb

import (
	"bytes"
	"encoding/binary"
	"strings"
	"unicode/utf16"

	"schview/internal/diagnostic"
)

// File is a compound file read whole from memory.
type File struct {
	b          []byte
	sector     int // sector size: 512 (version 3) or 4096 (version 4)
	mini       int // mini sector size, 64
	cutoff     uint32
	fat        []uint32
	minifat    []uint32
	ministream []byte
	entries    []cfbEntry
}

type cfbEntry struct {
	name               string
	kind               byte // 1 storage, 2 stream, 5 root
	left, right, child uint32
	start              uint32
	size               uint64
}

// Special sector numbers.
const (
	cfbEnd  = 0xFFFFFFFE // end of a chain
	cfbFree = 0xFFFFFFFF
	cfbNone = 0xFFFFFFFF // no sibling or child
)

var signature = []byte{0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1}

// Open reads the directory and allocation tables. Callers must keep b intact.
func Open(b []byte) (*File, error) {
	if len(b) < 512 || !bytes.Equal(b[:8], signature) {
		return nil, diagnostic.New("not a compound file (no CFB signature)")
	}
	shift, miniShift := binary.LittleEndian.Uint16(b[0x1E:]), binary.LittleEndian.Uint16(b[0x20:])
	if shift != 9 && shift != 12 {
		return nil, diagnostic.New("compound file sector shift %@, want 9 or 12", shift)
	}
	if miniShift != 6 {
		return nil, diagnostic.New("compound file mini sector shift %@, want 6", miniShift)
	}
	c := &File{b: b, sector: 1 << shift, mini: 1 << miniShift, cutoff: binary.LittleEndian.Uint32(b[0x38:])}

	// The header holds the first 109 FAT sector IDs. DIFAT sectors hold the rest.
	var fatSectors []uint32
	seenDIFAT := map[uint32]bool{}
	for i := 0; i < 109; i++ {
		if s := binary.LittleEndian.Uint32(b[0x4C+4*i:]); s != cfbFree {
			fatSectors = append(fatSectors, s)
		}
	}
	per := c.sector / 4
	next := binary.LittleEndian.Uint32(b[0x44:])
	for next != cfbEnd && next != cfbFree {
		if seenDIFAT[next] || len(fatSectors) > c.sectors() {
			return nil, diagnostic.New("compound file DIFAT chain does not end")
		}
		seenDIFAT[next] = true
		sec, err := c.sectorBytes(next)
		if err != nil {
			return nil, err
		}
		for i := 0; i < per-1; i++ {
			if s := binary.LittleEndian.Uint32(sec[4*i:]); s != cfbFree {
				fatSectors = append(fatSectors, s)
			}
		}
		next = binary.LittleEndian.Uint32(sec[4*(per-1):])
	}
	if len(fatSectors) > c.sectors() {
		return nil, diagnostic.New("invalid FAT sector count")
	}
	c.fat = make([]uint32, 0, len(fatSectors)*per)
	for _, s := range fatSectors {
		sec, err := c.sectorBytes(s)
		if err != nil {
			return nil, err
		}
		for i := 0; i < per; i++ {
			c.fat = append(c.fat, binary.LittleEndian.Uint32(sec[4*i:]))
		}
	}

	dir, err := c.chain(binary.LittleEndian.Uint32(b[0x30:]), -1)
	if err != nil {
		return nil, diagnostic.Wrap("Compound file directory", err)
	}
	c.entries = make([]cfbEntry, 0, len(dir)/128)
	for off := 0; off+128 <= len(dir); off += 128 {
		e := dir[off : off+128]
		n := int(binary.LittleEndian.Uint16(e[64:]))
		if n > 64 {
			n = 64
		}
		u := make([]uint16, 0, n/2)
		for i := 0; i+1 < n; i += 2 {
			if r := binary.LittleEndian.Uint16(e[i:]); r != 0 {
				u = append(u, r)
			}
		}
		size := binary.LittleEndian.Uint64(e[120:])
		if shift == 9 {
			size &= 0xFFFFFFFF // version 3 files may leave the high word uninitialised
		}
		c.entries = append(c.entries, cfbEntry{
			name:  string(utf16.Decode(u)),
			kind:  e[66],
			left:  binary.LittleEndian.Uint32(e[68:]),
			right: binary.LittleEndian.Uint32(e[72:]),
			child: binary.LittleEndian.Uint32(e[76:]),
			start: binary.LittleEndian.Uint32(e[116:]),
			size:  size,
		})
	}
	if len(c.entries) == 0 || c.entries[0].kind != 5 {
		return nil, diagnostic.New("compound file has no root entry")
	}

	// Streams under the cutoff live in the mini stream, the root entry's own data, allocated in
	// 64-byte mini sectors by the mini FAT.
	root := c.entries[0]
	rootSize, err := c.size(root)
	if err != nil {
		return nil, err
	}
	if c.ministream, err = c.chain(root.start, rootSize); err != nil {
		return nil, diagnostic.Wrap("Compound file mini stream", err)
	}
	mf, err := c.chain(binary.LittleEndian.Uint32(b[0x3C:]), -1)
	if err != nil {
		return nil, diagnostic.Wrap("Compound file mini FAT", err)
	}
	c.minifat = make([]uint32, 0, len(mf)/4)
	for i := 0; i+4 <= len(mf); i += 4 {
		c.minifat = append(c.minifat, binary.LittleEndian.Uint32(mf[i:]))
	}
	return c, nil
}

// size is an entry's byte length. No stream can be longer than the file holding it, so a larger
// declared size marks a damaged file.
func (c *File) size(e cfbEntry) (int64, error) {
	if e.size > uint64(len(c.b)) {
		return 0, diagnostic.New("compound file entry %@ declares %@ bytes in a %@-byte file", e.name, e.size, len(c.b))
	}
	return int64(e.size), nil // #nosec G115 -- bounded by the file's length just above
}

func (c *File) sectors() int { return len(c.b)/c.sector - 1 }

func (c *File) sectorBytes(s uint32) ([]byte, error) {
	off := (int64(s) + 1) * int64(c.sector)
	if s >= cfbFree-4 || off+int64(c.sector) > int64(len(c.b)) {
		return nil, diagnostic.New("compound file sector %@ is outside the file", s)
	}
	return c.b[off : off+int64(c.sector)], nil
}

// A negative size reads an entire directory or allocation table.
func (c *File) chain(start uint32, size int64) ([]byte, error) {
	if size == 0 {
		return nil, nil
	}
	var out []byte
	for s, n := start, 0; s != cfbEnd && s != cfbFree; n++ {
		if n >= c.sectors() || size >= 0 && int64(len(out)) >= size {
			return nil, diagnostic.New("sector chain does not end")
		}
		sec, err := c.sectorBytes(s)
		if err != nil {
			return nil, err
		}
		if int(s) >= len(c.fat) {
			return nil, diagnostic.New("sector %@ has no FAT entry", s)
		}
		if size >= 0 {
			if out == nil {
				out = make([]byte, 0, size)
			}
			sec = sec[:min(len(sec), int(size)-len(out))]
		}
		out = append(out, sec...)
		s = c.fat[s]
	}
	if int64(len(out)) < size {
		return nil, diagnostic.New("stream is %@ bytes long and its chain holds %@", size, len(out))
	}
	return out, nil
}

func (c *File) miniChain(start uint32, size int64) ([]byte, error) {
	if size == 0 {
		return nil, nil
	}
	if size > int64(len(c.ministream)) {
		return nil, diagnostic.New("stream is %@ bytes long and its mini chain holds %@", size, len(c.ministream))
	}
	out := make([]byte, 0, size)
	for s := start; s != cfbEnd && s != cfbFree; {
		if int64(len(out)) >= size {
			return nil, diagnostic.New("mini sector chain does not end")
		}
		if int(s) >= len(c.ministream)/c.mini || int(s) >= len(c.minifat) {
			return nil, diagnostic.New("mini sector %@ is outside the mini stream", s)
		}
		off := int(s) * c.mini
		out = append(out, c.ministream[off:off+min(c.mini, int(size)-len(out))]...)
		s = c.minifat[s]
	}
	if int64(len(out)) < size {
		return nil, diagnostic.New("stream is %@ bytes long and its mini chain holds %@", size, len(out))
	}
	return out, nil
}

// IsCompoundFile reports whether b starts with the compound-file signature.
func IsCompoundFile(b []byte) bool {
	return len(b) >= len(signature) && bytes.Equal(b[:len(signature)], signature)
}

// Stream resolves a case-insensitive path. A missing stream returns ok=false.
func (c *File) Stream(path string) (data []byte, ok bool, err error) {
	dir := uint32(0)
	parts := strings.Split(path, "/")
	for i, part := range parts {
		idx, found := c.find(c.entries[dir].child, part)
		if !found {
			return nil, false, nil
		}
		e := c.entries[idx]
		if i < len(parts)-1 {
			if e.kind != 1 {
				return nil, false, nil
			}
			dir = idx
			continue
		}
		if e.kind != 2 {
			return nil, false, nil
		}
		n, err := c.size(e)
		if err != nil {
			return nil, true, err
		}
		if e.size < uint64(c.cutoff) {
			data, err = c.miniChain(e.start, n)
		} else {
			data, err = c.chain(e.start, n)
		}
		if err != nil {
			return nil, true, diagnostic.Wrap("Stream %@", err, path)
		}
		return data, true, nil
	}
	return nil, false, nil
}

// Each sibling may be visited only once, including in a damaged directory tree.
func (c *File) siblings(root uint32, visit func(uint32) bool) {
	stack := []uint32{root}
	visited := make(map[uint32]bool)
	for len(stack) > 0 {
		i := stack[len(stack)-1]
		stack = stack[:len(stack)-1]
		if i == cfbNone || int(i) >= len(c.entries) || visited[i] {
			continue
		}
		visited[i] = true
		if !visit(i) {
			return
		}
		e := c.entries[i]
		stack = append(stack, e.right, e.left)
	}
}
func (c *File) find(root uint32, name string) (uint32, bool) {
	var index uint32
	found := false
	c.siblings(root, func(i uint32) bool {
		found = strings.EqualFold(c.entries[i].name, name)
		if found {
			index = i
		}
		return !found
	})
	return index, found
}

// Children lists the direct entries of a storage in directory-tree order. An empty path selects the root.
func (c *File) Children(path string) (names []string, ok bool) {
	dir := uint32(0)
	if path != "" {
		for _, part := range strings.Split(path, "/") {
			idx, found := c.find(c.entries[dir].child, part)
			if !found || c.entries[idx].kind != 1 {
				return nil, false
			}
			dir = idx
		}
	}
	c.siblings(c.entries[dir].child, func(i uint32) bool { names = append(names, c.entries[i].name); return true })
	return names, true
}
