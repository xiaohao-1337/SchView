package orcad

import (
	"bytes"
	"encoding/binary"
	"schview/internal/cfb"
)

// oleBitmap extracts a single raster preview from the OLE presentation stream.
func oleBitmap(data []byte) []byte {
	compound, err := cfb.Open(data)
	if err != nil {
		return nil
	}
	p, ok, err := compound.Stream("\x02OlePres000")
	if err != nil || !ok || len(p) < 58 {
		return nil
	}
	u32 := binary.LittleEndian.Uint32
	u16 := binary.LittleEndian.Uint16
	if u32(p) != 0xffffffff || u32(p[4:]) != 3 || u32(p[8:]) != 4 {
		return nil
	}
	size := int(u32(p[36:]))
	if size < 18 || size > len(p)-40 {
		return nil
	}
	wmf := p[40 : 40+size]
	if u16(wmf[2:]) != 9 {
		return nil
	}
	var bmp []byte
	for off := 18; off+6 <= len(wmf); {
		size := 2 * int(u32(wmf[off:]))
		if size < 6 || size > len(wmf)-off {
			return nil
		}
		fn := u16(wmf[off+4:])
		args := wmf[off+6 : off+size]
		off += size
		if fn == 0 {
			break
		}
		if fn != 0x0b41 { // META_DIBSTRETCHBLT
			continue
		}
		if bmp != nil || len(args) < 60 || u32(args) != 0x00cc0020 {
			return nil
		}
		dib := args[20:]
		if u32(dib) != 40 || u32(dib[16:]) != 0 || u16(dib[12:]) != 1 {
			return nil
		}
		width, height := int(int32(u32(dib[4:]))), int(int32(u32(dib[8:])))
		if width <= 0 || height <= 0 || width*height > 32_000_000 {
			return nil
		}
		bits := int(u16(dib[14:]))
		palette := int(u32(dib[32:]))
		switch bits {
		case 1, 4, 8:
			if palette == 0 {
				palette = 1 << bits
			}
		case 24, 32:
		default:
			return nil
		}
		pixels := 40 + 4*palette
		if pixels+((width*bits+31)/32)*4*height > len(dib) {
			return nil
		}
		bmp = make([]byte, 14+len(dib))
		copy(bmp, "BM")
		binary.LittleEndian.PutUint32(bmp[2:], uint32(len(bmp)))
		binary.LittleEndian.PutUint32(bmp[10:], uint32(pixels+14))
		copy(bmp[14:], dib)
	}
	return bmp
}

// Graphic OLE primitives carry a variable metadata prefix, then a counted compound document.
func embeddedPreview(c *cursor) []byte {
	rest := c.b[c.p:]
	marker := []byte{0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1}
	at := bytes.Index(rest[:min(256, len(rest))], marker)
	if at < 4 {
		return nil
	}
	n := int(binary.LittleEndian.Uint32(rest[at-4:]))
	if n > len(rest)-at {
		return nil
	}
	return oleBitmap(rest[at : at+n])
}
