package allegro

import (
	"fmt"
	"schview/internal/schematic"
)

// The class byte identifies the layer family; the subclass indexes its stack or names a fixed layer.
func layerID(class, sub byte) int { return int(class)<<8 | int(sub) }

const multiLayer = 1 << 16

func (db *database) copperCount() int {
	list := db.records[db.layerMap[6]]
	if len(list) > 4 && list[0] == 0x2a {
		if n := list.u16(2); n > 0 && n <= 256 {
			return n
		}
	}
	return 2
}
func (db *database) layer(id int) schematic.BoardLayer {
	layer := schematic.BoardLayer{ID: id}
	if id == multiLayer {
		layer.Name = "Multi-Layer"
		return layer
	}
	class, sub := id>>8, id&255
	list := db.records[db.layerMap[class]]
	var name string
	if len(list) > 4 && list[0] == 0x2a && sub < list.u16(2) {
		first := 4
		if db.version >= 174 {
			first = 8
		}
		name = db.strings[list.u32(first+12*sub)]
	}
	if name == "" {
		switch class {
		case 1, 4:
			name = map[int]string{0xea: "OUTLINE", 0xfd: "OUTLINE", 0xf4: "SILKSCREEN_TOP", 0xf3: "SILKSCREEN_BOTTOM"}[sub]
		case 9:
			name = map[int]string{0xf6: "SILKSCREEN_BOTTOM", 0xf7: "SILKSCREEN_TOP", 0xfa: "PLACE_BOUND_BOTTOM", 0xfb: "PLACE_BOUND_TOP", 0xfc: "ASSEMBLY_BOTTOM", 0xfd: "ASSEMBLY_TOP"}[sub]
		default:
			name = map[int]string{0xfa: "SILKSCREEN_BOTTOM", 0xfb: "SILKSCREEN_TOP", 0xfc: "ASSEMBLY_BOTTOM", 0xfd: "ASSEMBLY_TOP"}[sub]
		}
	}
	if name == "" {
		name = fmt.Sprintf("%02X", sub)
	}
	group := map[int]string{1: "BOARD GEOMETRY", 2: "COMPONENT VALUE", 3: "DEVICE TYPE", 4: "DRAWING FORMAT", 6: "ETCH", 7: "MANUFACTURING", 9: "PACKAGE GEOMETRY", 12: "PIN", 13: "REF DES", 15: "ROUTE KEEPOUT", 21: "BOUNDARY"}[class]
	if group == "" {
		group = fmt.Sprintf("CLASS %02X", class)
	}
	layer.Name = group + " / " + name
	layer.InitiallyHidden = !(class == 6 && sub == 0 || name == "OUTLINE" || name == "SILKSCREEN_TOP")
	return layer
}
