package altium

import (
	"math"
	"sort"
	"strconv"
	"strings"

	"schview/internal/diagnostic"
	"schview/internal/schematic"
)

type component struct {
	record  record
	ref     string
	lo, hi  xy
	bounded bool
}

func (c *component) include(pts []xy) {
	for _, p := range pts {
		if !c.bounded {
			c.lo, c.hi, c.bounded = p, p, true
			continue
		}
		for axis := 0; axis < 2; axis++ {
			c.lo[axis] = min(c.lo[axis], p[axis])
			c.hi[axis] = max(c.hi[axis], p[axis])
		}
	}
}

type sheetBuilder struct {
	*schematic.Sheet
	header record
	nets   *networks
	wiring
}

func (s *sheetBuilder) point(r record, x, y string) xy { return xy{r.coord(x), s.Height - r.coord(y)} }
func (s *sheetBuilder) loc(r record) xy                { return s.point(r, "LOCATION.X", "LOCATION.Y") }
func (s *sheetBuilder) corner(r record) xy             { return s.point(r, "CORNER.X", "CORNER.Y") }
func (s *sheetBuilder) vertices(r record) ([]xy, error) {
	n := r.number("LOCATIONCOUNT")
	if n < 2 || n > max(64, 2*len(r)) {
		return nil, diagnostic.New("Invalid vertex count for object %@.", r["RECORD"])
	}
	v := make([]xy, n)
	for i := range v {
		k := strconv.Itoa(i + 1)
		v[i] = s.point(r, "X"+k, "Y"+k)
	}
	return v, nil
}
func (s *sheetBuilder) font(r record) int64 {
	id := r.number("FONTID")
	if id <= 0 {
		id = max(1, s.header.number("SYSTEMFONT"))
	}
	size := s.header.number("SIZE" + strconv.Itoa(id))
	if size <= 0 || size > 200 {
		return 7
	}
	return int64(size)
}
func (s *sheetBuilder) label(kind, text string, p xy, h int64, turn int, align string) *schematic.Item {
	it := s.Add(kind, p)
	it.Text = text
	it.Height = h
	it.Turns = turn
	it.Align = align
	return it
}

var dirs = [4]xy{{1, 0}, {0, -1}, {-1, 0}, {0, 1}}

func moved(p, d xy, l float64) xy { return xy{p[0] + d[0]*l, p[1] + d[1]*l} }
func (s *sheetBuilder) pin(r record, c *component) {
	flags := r.number("PINCONGLOMERATE")
	turn := flags & 3
	leg := s.loc(r)
	length := r.coord("PINLENGTH")
	dir := dirs[turn]
	hot := moved(leg, dir, length)
	it := s.Add("pin", hot, leg)
	it.Ref = c.ref
	it.Text = r.text("NAME")
	it.Number = r.text("DESIGNATOR")
	it.Net = s.nets.New()
	if flags&4 != 0 || r["ISHIDDEN"] == "T" {
		it.Status = "hidden"
		if name := r.text("HIDDENNETNAME"); name != "" {
			// Hidden power pins retain project scope in strict hierarchical designs.
			s.nets.Join(it.Net, s.nets.identifier("", "power", name))
		} else {
			s.Warn(diagnostic.New("Check the implicit connections of hidden pins."))
		}
		return
	}
	s.contacts = append(s.contacts, contact{hot, it.Net})
	c.include([]xy{leg})
	axis := turn % 2
	if flags&16 != 0 && it.Number != "" {
		p := moved(leg, dir, length/2)
		if axis == 0 {
			p[1] -= 0.8
		} else {
			p[0] -= 0.8
		}
		s.label("pinText", it.Number, p, 5, axis, "center")
	}
	if flags&8 != 0 && it.Text != "" {
		align := "left"
		if turn == 0 || turn == 1 {
			align = "right"
		}
		s.label("pinText", it.Text, moved(leg, dir, -2), 6, axis, align)
	}
}
func (s *sheetBuilder) power(r record) {
	p := s.loc(r)
	dir := dirs[r.number("ORIENTATION")&3]
	cross := xy{-dir[1], dir[0]}
	net := s.nets.identifier(s.Source, "power", r.text("TEXT"))
	s.contacts = append(s.contacts, contact{p, net})
	end := moved(p, dir, 7)
	s.Add("line", p, end)
	bar := func(at xy, half float64) { s.Add("line", moved(at, cross, -half), moved(at, cross, half)) }
	switch r.number("STYLE") {
	case 0:
		center := moved(end, dir, 2)
		s.Add("ellipse", xy{center[0] - 2, center[1] - 2}, xy{center[0] + 2, center[1] + 2})
	case 1: // Arrow
		s.Add("line", moved(end, cross, -3), moved(end, dir, 3), moved(end, cross, 3))
	case 4, 5, 6: // Ground
		bar(end, 5)
		bar(moved(end, dir, 2), 3)
		bar(moved(end, dir, 4), 1)
	default:
		bar(end, 4)
	}
	if r["SHOWNETNAME"] != "F" {
		h := s.font(r)
		at := moved(p, dir, 13)
		align := "center"
		if dir[0] < 0 {
			align = "right"
		} else if dir[0] > 0 {
			align = "left"
		}
		if dir[1] > 0 {
			at[1] += float64(h)
		}
		s.label("alias", r.text("TEXT"), at, h, 0, align).Net = net
	}
}

func (s *sheetBuilder) port(r record) {
	origin := s.loc(r)
	direction := 0
	if r.number("STYLE") >= 4 { // Vertical port styles extend towards increasing source Y.
		direction = 1
	}
	end := moved(origin, dirs[direction], r.coord("WIDTH"))
	name := r.text("NAME")
	net := s.nets.identifier(s.Source, "port", name)
	// Without a stored ConnectedEnd, the sheet wiring determines which ends connect.
	ends := 3
	if r["CONNECTEDEND"] != "" {
		ends = r.number("CONNECTEDEND")
	}
	if ends&1 != 0 {
		s.contacts = append(s.contacts, contact{origin, net})
	}
	if ends&2 != 0 && (end != origin || ends&1 == 0) {
		s.contacts = append(s.contacts, contact{end, net})
	}
	s.label("alias", name, origin, s.font(r), direction, "").Net = net
}

func (s *sheetBuilder) graphic(r record, c *component) error {
	p, q := s.loc(r), s.corner(r)
	kind := "line"
	points := []xy{p, q}
	switch r["RECORD"] {
	case "5", "6", "7":
		var err error
		points, err = s.vertices(r)
		if err != nil {
			return err
		}
		if r["RECORD"] == "7" {
			kind = "polygon"
		} else if r["RECORD"] == "5" {
			kind = "bezier"
		}
	case "8":
		rx, ry := r.coord("RADIUS"), r.coord("SECONDARYRADIUS")
		points = []xy{{p[0] - rx, p[1] - ry}, {p[0] + rx, p[1] + ry}}
		kind = "ellipse"
	case "10", "14":
		kind = "rect"
	case "11", "12":
		rx, ry := r.coord("RADIUS"), r.coord("SECONDARYRADIUS")
		if r["RECORD"] == "12" {
			ry = rx
		}
		a, errA := strconv.ParseFloat(r["STARTANGLE"], 64)
		b, errB := strconv.ParseFloat(r["ENDANGLE"], 64)
		if errA != nil && r["STARTANGLE"] != "" || errB != nil && r["ENDANGLE"] != "" ||
			math.IsNaN(b-a) || math.IsInf(b-a, 0) {
			return diagnostic.New("Invalid arc angle.")
		}
		span := math.Mod(b-a, 360)
		if span <= 0 {
			span += 360
		}
		steps := max(2, int(math.Ceil(span/12)))
		points = make([]xy, 0, steps+1)
		if math.Abs(a) > math.MaxFloat64/math.Pi {
			a = math.Mod(a, 360)
		}
		for i := 0; i <= steps; i++ {
			t := (a + span*float64(i)/float64(steps)) * math.Pi / 180
			points = append(points, xy{p[0] + rx*math.Cos(t), p[1] - ry*math.Sin(t)})
		}
	}
	it := s.Add(kind, points...)
	if r["ISSOLID"] == "T" {
		it.Filled = true
		color := r.number("AREACOLOR")
		it.FillColor = &color
	}
	if c != nil {
		c.include(points)
	}
	return nil
}

var paperSizes = [...][2]float64{{1150, 760}, {1550, 1110}, {2230, 1570}, {3150, 2230}, {4460, 3150}, {950, 750}, {1500, 950}, {2000, 1500}, {3200, 2000}, {4200, 3200}, {1100, 850}, {1400, 850}, {1700, 1100}, {990, 790}, {1540, 990}, {2060, 1560}, {3260, 2060}, {4280, 3280}}

func (s *sheetBuilder) paper() error {
	h := s.header
	if h["USECUSTOMSHEET"] == "T" {
		s.Width, s.Height = h.coord("CUSTOMX"), h.coord("CUSTOMY")
	} else {
		i := h.number("SHEETSTYLE")
		if i < 0 || i >= len(paperSizes) {
			return diagnostic.New("Unknown sheet size %@.", i)
		}
		s.Width, s.Height = paperSizes[i][0], paperSizes[i][1]
	}
	if h.number("WORKSPACEORIENTATION") == 1 {
		s.Width, s.Height = s.Height, s.Width
	}
	if s.Width <= 0 || s.Height <= 0 {
		return diagnostic.New("Invalid sheet dimensions.")
	}
	return nil
}
func projectSheet(page *schematic.Sheet, rows []record, n *networks) error {
	s := sheetBuilder{Sheet: page, nets: n}
	parts := map[int]*component{}
	for i, r := range rows {
		switch r["RECORD"] {
		case "31":
			s.header = r
		case "1":
			parts[i] = &component{record: r}
		}
	}
	if s.header == nil {
		return diagnostic.New("Sheet dimensions are missing.")
	}
	if err := s.paper(); err != nil {
		return err
	}
	for _, r := range rows {
		if r["RECORD"] == "34" {
			if c := parts[r.owner()]; c != nil {
				c.ref = r.text("TEXT")
			}
		}
	}
	unknown := map[string]bool{}
	for _, r := range rows {
		c := parts[r.owner()]
		if c != nil {
			part := r.number("OWNERPARTID")
			if part > 0 && part != max(1, c.record.number("CURRENTPARTID")) {
				continue
			}
			if r.number("OWNERPARTDISPLAYMODE") != c.record.number("DISPLAYMODE") && part > 0 {
				continue
			}
		}
		switch r["RECORD"] {
		case "1", "31", "44", "45", "46", "47", "48": // Sheet metadata and footprint implementation records.
		case "2":
			if c == nil {
				return diagnostic.New("Pin has no parent component.")
			}
			s.pin(r, c)
		case "4", "34", "41", "28":
			text := r.text("TEXT")
			if text == "" || r["ISHIDDEN"] == "T" {
				continue
			}
			at := s.loc(r)
			kind := "text"
			if r["RECORD"] == "34" {
				kind = "referenceText"
			}
			if r["RECORD"] == "28" {
				text = strings.ReplaceAll(text, "~1", "\n")
				at[1] = max(at[1], s.corner(r)[1])
			}
			align := ""
			just := r.number("JUSTIFICATION")
			turn := r.number("ORIENTATION") & 3
			switch just % 3 {
			case 1:
				align = "center"
			case 2:
				align = "right"
			}
			h := s.font(r)
			at = moved(at, dirs[(turn+3)%4], float64(just/3)*float64(h)/2)
			s.label(kind, text, at, h, turn, align)
		case "5", "6", "7", "8", "10", "11", "12", "13", "14":
			if err := s.graphic(r, c); err != nil {
				return err
			}
		case "17":
			s.power(r)
		case "18":
			s.port(r)
		case "25":
			p := s.loc(r)
			name := r.text("TEXT")
			net := n.identifier(s.Source, "label", name)
			s.contacts = append(s.contacts, contact{p, net})
			s.label("alias", name, p, s.font(r), r.number("ORIENTATION")&3, "").Net = net
		case "26", "27":
			pts, err := s.vertices(r)
			if err != nil {
				return err
			}
			id := 0
			kind := "bus"
			if r["RECORD"] == "27" {
				kind = "wire"
				id = n.New()
				s.ends = append(s.ends, contact{pts[0], id}, contact{pts[len(pts)-1], id})
			} else {
				s.Warn(diagnostic.New("Check the bus member mapping."))
			}
			for i, b := range pts[1:] {
				a := pts[i]
				s.Add(kind, a, b).Net = id
				if kind == "wire" {
					s.segments = append(s.segments, segment{a, b, id})
				}
			}
		case "15", "16":
			s.Warn(diagnostic.New("Sheet symbols and entries are not expanded. Cross-sheet connections are incomplete."))
		case "29":
			p := s.loc(r)
			s.Add("junction", p)
			s.dots = append(s.dots, p)
		default:
			unknown[r["RECORD"]] = true
		}
	}
	for i := range rows {
		if c := parts[i]; c != nil && c.ref != "" && c.ref != "*" {
			if !c.bounded {
				p := s.loc(c.record)
				c.lo, c.hi = p, p
			}
			it := s.Add("part", c.lo, c.hi)
			it.Ref = c.ref
			it.Status = "assemblyUnknown"
		}
	}
	var ids []string
	for k := range unknown {
		ids = append(ids, k)
	}
	sort.Strings(ids)
	if len(ids) > 0 {
		s.Warn(diagnostic.New("Unexpanded Altium object types: %@", strings.Join(ids, ", ")))
	}
	s.attach(page, n)
	return nil
}
