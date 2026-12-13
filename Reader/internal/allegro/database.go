// Record framing adapted from TRACE Boardviewer, src/lib/formats/allegro.ts,
// commit 4082c45bf2ab58f6ff3edbcfc1272bcf189c2be7 (MIT).
// Copyright (c) 2026 TRACE Boardviewer contributors. See README.md and ThirdParty/TRACE-LICENSE.
// SchView changes: bounded Go decoder for 16.6 and 17.x and a layer-aware geometry pass.
package allegro

import (
	"bytes"
	"encoding/binary"
	"fmt"

	"schview/internal/diagnostic"
	"schview/internal/inputfile"
)

type block []byte

func (b block) u16(i int) int        { return int(binary.LittleEndian.Uint16(b[i:])) }
func (b block) u32(i int) int        { return int(binary.LittleEndian.Uint32(b[i:])) }
func (b block) signed(i int) float64 { return float64(int32(b.u32(i))) }

// V17.2 moved several fields in placed objects and expanded the drawing records.
type placementLayout struct {
	instanceInfo, instanceRef, position                               int
	segmentPosition, padOwner, padGeom, padNumber, numberString       int
	drill, layerCount, viaStack, textGraphic, textPosition, textAngle int
}

var v166 = placementLayout{
	instanceInfo: 12, instanceRef: 20, position: 28, segmentPosition: 24,
	padOwner: 24, padGeom: 32, padNumber: 44, numberString: 8, drill: 16, layerCount: 50,
	viaStack: 36, textGraphic: 12, textPosition: 24, textAngle: 36,
}
var v172 = placementLayout{
	instanceInfo: 40, instanceRef: 28, position: 32, segmentPosition: 28,
	padOwner: 28, padGeom: 36, padNumber: 48, numberString: 16, drill: 64, layerCount: 44,
	viaStack: 44, textGraphic: 28, textPosition: 40, textAngle: 52,
}

type database struct {
	placementLayout
	version      int
	countsPerMil float64
	strings      map[int]string
	records      map[int]block
	order        []block
	layerMap     []int
}

func align4(n int) int { return (n + 3) &^ 3 }

func decode(data block) (*database, error) {
	if len(data) < 0x1200 || data.u32(8) != 1 {
		return nil, diagnostic.New("Expected a native Cadence Allegro board.")
	}
	version := map[int]int{0x131500: 166, 0x140400: 172, 0x140900: 174, 0x141500: 175}[data.u32(0)&0xffffff00]
	if version == 0 {
		return nil, diagnostic.New("Unsupported Allegro database layout %@.", fmt.Sprintf("0x%08x", data.u32(0)))
	}
	// BOARD_UNITS values follow KiCad's public Allegro format definitions.
	milsPerUnit := [...]float64{1: 1, 2: 1000, 3: 1000 / 25.4, 4: 10000 / 25.4, 5: 1 / 25.4}
	unit, divisor := int(data[0x180]), data.u32(0x26c)
	if unit == 0 || unit >= len(milsPerUnit) || divisor == 0 {
		return nil, diagnostic.New("Invalid PCB coordinates.")
	}
	// Use the file length to bound allocation hints from the header.
	recordCount := min(max(0, data.u32(20)-data.u32(0x194)), len(data)/48)
	db := &database{
		version: version, countsPerMil: float64(divisor) / milsPerUnit[unit],
		strings: make(map[int]string, min(data.u32(0x194), len(data)/16)),
		records: make(map[int]block, recordCount), order: make([]block, 0, recordCount),
	}
	db.placementLayout = v172
	if version == 166 {
		db.placementLayout = v166
	}

	for i := 0; i < 28; i++ {
		db.layerMap = append(db.layerMap, data.u32(0x42c+i*8))
	}
	cursor := 0x1200
	for n := 0; n < data.u32(0x194); n++ {
		if len(data)-cursor < 5 {
			return nil, diagnostic.New("Invalid PCB record length.")
		}
		id := data.u32(cursor)
		start := cursor + 4
		end := bytes.IndexByte(data[start:], 0)
		if end < 0 || id == 0 {
			return nil, diagnostic.New("Invalid Allegro string table.")
		}
		if _, exists := db.strings[id]; exists {
			return nil, diagnostic.New("Invalid Allegro string table.")
		}
		db.strings[id] = inputfile.Decode(data[start : start+end])
		cursor = align4(start + end + 1)
	}
	for cursor < len(data) && data[cursor] != 0 {
		b := data[cursor:]
		size, keyAt, err := db.recordSize(b, cursor, data.u32(0x18c))
		if err != nil {
			return nil, diagnostic.Wrap("Byte offset %@", err, cursor)
		}
		if size < 4 || size > len(b) || keyAt >= 0 && keyAt+4 > size {
			return nil, diagnostic.New("Invalid PCB record length.")
		}
		b = b[:size]
		if keyAt >= 0 && b.u32(keyAt) != 0 {
			key := b.u32(keyAt)
			if db.records[key] != nil {
				return nil, diagnostic.New("Duplicate Allegro object key %@.", key)
			}
			db.records[key] = b
		}
		db.order = append(db.order, b)
		cursor += size
	}
	if cursor > len(data) || len(bytes.Trim(data[cursor:], "\x00")) != 0 || len(db.strings)+len(db.records) != data.u32(20) {
		return nil, diagnostic.New("Incomplete Allegro object table.")
	}
	return db, nil
}

var fixed166 = [...]int{
	0x01: 80, 0x04: 20, 0x05: 60, 0x06: 36, 0x07: 40, 0x08: 24, 0x09: 44, 0x0a: 68,
	0x0c: 56, 0x0d: 40, 0x0e: 60, 0x0f: 56, 0x10: 32, 0x11: 24, 0x12: 28, 0x14: 32,
	0x15: 40, 0x16: 40, 0x17: 40, 0x1b: 56, 0x20: 40, 0x22: 40, 0x23: 84, 0x24: 52,
	0x26: 20, 0x28: 68, 0x2b: 72, 0x2c: 36, 0x2d: 64, 0x2e: 36, 0x2f: 32, 0x30: 44,
	0x32: 76, 0x33: 72, 0x34: 32, 0x35: 124, 0x37: 428, 0x38: 52, 0x39: 60, 0x3a: 16,
}

var fixed17 = [...]int{
	0x01: 84, 0x04: 20, 0x05: 68, 0x06: 40, 0x07: 48, 0x08: 32, 0x09: 48, 0x0a: 72,
	0x0c: 64, 0x0d: 44, 0x0e: 68, 0x0f: 60, 0x10: 36, 0x11: 24, 0x12: 28, 0x14: 36,
	0x15: 44, 0x16: 44, 0x17: 44, 0x1b: 60, 0x20: 40, 0x22: 44, 0x23: 84, 0x24: 56,
	0x26: 24, 0x28: 76, 0x2b: 76, 0x2c: 44, 0x2d: 72, 0x2e: 40, 0x2f: 32, 0x30: 56,
	0x32: 84, 0x33: 80, 0x34: 36, 0x35: 124, 0x37: 428, 0x38: 52, 0x39: 60, 0x3a: 16,
}

var variableHeaders = [...]int{
	3: 24, 0x1c: 46, 0x1d: 24, 0x1e: 24, 0x1f: 28, 0x21: 12,
	0x27: 4, 0x2a: 4, 0x31: 24, 0x36: 20, 0x3b: 8, 0x3c: 16,
}

func (db *database) recordSize(b block, offset, constraintEnd int) (int, int, error) {
	tag := b[0]
	ext := 0
	if db.version >= 174 {
		ext = 4
	}
	if db.version == 166 && int(tag) < len(fixed166) && fixed166[tag] > 0 {
		return fixed166[tag], 4, nil
	}
	if int(tag) < len(fixed17) && fixed17[tag] > 0 {
		n := fixed17[tag]
		switch tag {
		case 0x04, 0x09, 0x0a, 0x0c, 0x0d, 0x0f, 0x10, 0x11, 0x12, 0x23, 0x26, 0x30, 0x37, 0x38, 0x3a:
			n += ext
		case 0x20:
			n += 10 * ext
		}
		return n, 4, nil
	}
	if int(tag) >= len(variableHeaders) || variableHeaders[tag] == 0 {
		return 0, 0, diagnostic.New("Unsupported Allegro record %@.", fmt.Sprintf("0x%02x", tag))
	}
	header := variableHeaders[tag]
	if db.version == 166 && tag == 0x1c {
		header = 52
	}
	if db.version == 166 && tag == 3 {
		header = 16
	}
	if len(b) < header {
		return 0, 0, diagnostic.New("Invalid PCB record length.")
	}
	switch tag {
	case 3:
		head, sub := 24, 16
		if db.version == 166 {
			head, sub = 16, 12
		}
		count := b.u16(sub + 2)
		var extra int
		switch b[sub] {
		case 0x65:
		case 0x64, 0x66, 0x67, 0x6a:
			extra = 4
		case 0x69:
			extra = 8
		case 0xf6:
			extra = 80
		case 0x68, 0x6b, 0x6d, 0x6e, 0x6f, 0x71, 0x73, 0x78:
			extra = align4(count)
		case 0x6c:
			if len(b) < head+4 {
				return 0, 0, diagnostic.New("Invalid PCB record length.")
			}
			extra = 4 + 4*b.u32(head)
		case 0x70, 0x74:
			if len(b) < head+4 {
				return 0, 0, diagnostic.New("Invalid PCB record length.")
			}
			extra = 4 + b.u16(head+2) + 4*b.u16(head)
		default:
			return 0, 0, diagnostic.New("Unsupported Allegro property %@.", b[sub])
		}
		return head + extra, 4, nil
	case 0x1c:
		if db.version == 166 {
			return 84 + (11+b.u16(50)*3)*28 + int(b[2])*32, 4, nil
		}
		return 192 + (21+b.u16(44)*4)*36 + int(b[2])*40, 4, nil
	case 0x1d:
		if db.version == 166 {
			return 24 + b.u16(20)*256 + b.u16(22)*56, 4, nil
		}
		return 28 + b.u16(20)*256 + b.u16(22)*56, 4, nil
	case 0x1e:
		if db.version == 166 {
			return 24 + align4(b.u32(20)), 4, nil
		}
		return 28 + align4(b.u32(20)), 4, nil
	case 0x1f:
		if db.version == 166 {
			return 32 + b.u16(26)*280, 4, nil
		}
		width := 280
		if db.version >= 174 {
			width = 384
		}
		return 36 + b.u16(26)*width, 4, nil
	case 0x21:
		return b.u32(4), 8, nil
	case 0x27:
		if constraintEnd == 0 {
			return len(b), -1, nil
		}
		return constraintEnd - 1 - offset, -1, nil
	case 0x2a:
		size := 8 + ext + b.u16(2)*12
		return size, size - 4, nil
	case 0x31:
		return 24 + ext + align4(b.u16(22)), 4, nil
	case 0x36:
		width := map[int]int{2: 108, 3: 64 + ext, 5: 28, 6: 8, 8: 64 + ext, 11: 1016, 12: 232, 13: 200, 15: 20, 16: 108, 18: 1052}[b.u16(2)]
		if db.version == 166 {
			switch b.u16(2) {
			case 2:
				width = 100
			case 3, 8:
				width = 32
			case 6:
				width = 208
			}
			if width != 0 {
				return 28 + b.u32(12)*width, 4, nil
			}
		}
		if width == 0 {
			return 0, 0, diagnostic.New("Unsupported Allegro definition %@.", b.u16(2))
		}
		if db.version == 175 && b.u16(2) == 5 {
			width = 32
		}
		return 32 + ext + b.u32(16)*width, 4, nil
	case 0x3b:
		if db.version == 166 {
			return 176 + align4(b.u32(4)), -1, nil
		}
		return 180 + align4(b.u32(4)), -1, nil
	default:
		return 12 + ext + 4*b.u32(8+ext), 4, nil
	}
}
