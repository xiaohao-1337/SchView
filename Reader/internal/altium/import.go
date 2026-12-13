package altium

import (
	"crypto/sha256"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"

	"schview/internal/diagnostic"
	"schview/internal/inputfile"
	"schview/internal/schematic"
)

const (
	automatic = iota
	flat
	hierarchical
	global
	strictHierarchy
)

type project struct {
	sheets        []string
	scope         int
	powerPriority bool
	portNames     bool
}

func parseProject(b []byte) (project, error) {
	var p project
	var design, docSection bool
	section := ""
	for _, line := range strings.Split(strings.TrimPrefix(inputfile.Decode(b), "\uFEFF"), "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, "[") && strings.HasSuffix(line, "]") {
			section = strings.ToLower(line[1 : len(line)-1])
			design = design || section == "design"
			suffix, ok := strings.CutPrefix(section, "document")
			n, err := strconv.Atoi(suffix)
			docSection = ok && err == nil && n > 0
			continue
		}
		key, value, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		value = strings.Trim(strings.TrimSpace(value), "\"")
		key = strings.ToLower(strings.TrimSpace(key))
		if docSection && key == "documentpath" && strings.EqualFold(filepath.Ext(value), ".schdoc") {
			p.sheets = append(p.sheets, strings.ReplaceAll(value, "\\", "/"))
		}
		if section == "design" {
			switch key {
			case "hierarchymode":
				n, err := strconv.Atoi(value)
				if err != nil || n < automatic || n > strictHierarchy {
					return p, diagnostic.New("Unsupported hierarchy mode %@.", value)
				}
				p.scope = n
			case "powerportnamestakepriority":
				p.powerPriority = value == "1"
			case "allowportnetnames":
				p.portNames = value == "1"
			}
		}
	}
	if !design || len(p.sheets) == 0 {
		return p, diagnostic.New("The PrjPcb project lists no SchDoc sheets.")
	}
	return p, nil
}
func resolve(dir, ref, root string, uniqueBasename bool) (string, error) {
	paths := []string{filepath.Join(dir, ref)}
	if filepath.IsAbs(ref) {
		paths = []string{ref}
	}
	if root != "" {
		paths = append(paths, filepath.Join(root, ref))
		if uniqueBasename {
			paths = append(paths, filepath.Join(root, filepath.Base(ref)))
		}
	}
	for _, candidate := range paths {
		p, err := inputfile.MatchCase(candidate)
		if err == nil {
			return filepath.Abs(p)
		}
		if !os.IsNotExist(err) {
			return "", err
		}
	}
	return "", os.ErrNotExist
}

func Read(file, root string) (*schematic.Document, error) {
	file, err := filepath.Abs(file)
	if err != nil {
		return nil, err
	}
	d := &schematic.Document{Format: "Altium SchDoc 5.0", Parser: "SchView-Altium/1", Files: map[string]string{}, Nets: map[int]string{}}
	read := func(path string) ([]byte, error) {
		b, e := inputfile.Read(path)
		if e == nil {
			d.Files[path] = fmt.Sprintf("%x", sha256.Sum256(b))
		}
		return b, e
	}
	top, err := read(file)
	if err != nil {
		return nil, err
	}
	p := project{sheets: []string{filepath.Base(file)}}
	isProject := strings.EqualFold(filepath.Ext(file), ".PrjPcb")
	if isProject {
		p, err = parseProject(top)
		if err != nil {
			return nil, err
		}
	}
	folder := strings.TrimSuffix(filepath.Base(file), filepath.Ext(file))
	if !isProject {
		folder = filepath.Base(filepath.Dir(file))
	}
	sheets := make([][]record, len(p.sheets))
	basenameCount := make(map[string]int)
	for _, ref := range p.sheets {
		basenameCount[strings.ToLower(filepath.Base(ref))]++
	}
	hasPorts, hasEntries, incomplete := false, false, false
	for i, ref := range p.sheets {
		name := strings.TrimSuffix(filepath.Base(ref), filepath.Ext(ref))
		page := &schematic.Sheet{Name: name, Folder: folder, Path: "/", Source: file, Items: []schematic.Item{}, Warnings: []*diagnostic.Message{}}
		d.Pages = append(d.Pages, page)
		data := top
		if isProject {
			unique := basenameCount[strings.ToLower(filepath.Base(ref))] == 1
			path, e := resolve(filepath.Dir(file), ref, root, unique)
			if os.IsNotExist(e) {
				page.Source = ref
				if !unique && root != "" {
					page.Warn(diagnostic.New("Multiple sheets share this filename. Locate %@ by its project-relative path.", ref))
				} else {
					page.Warn(diagnostic.New("Sheet %@ is missing. Choose its folder to locate it.", ref))
				}
				incomplete = true
				continue
			}
			if e != nil {
				return nil, e
			}
			page.Source = path
			data, err = read(path)
			if err != nil {
				return nil, err
			}
		}
		sheets[i], err = readRecords(data)
		if err != nil {
			return nil, diagnostic.Wrap("%@", err, ref)
		}
		for _, r := range sheets[i] {
			hasEntries = hasEntries || r["RECORD"] == "16"
			hasPorts = hasPorts || r["RECORD"] == "18"
		}
	}
	if p.scope == automatic {
		switch {
		case hasEntries || incomplete:
			p.scope = hierarchical
		case hasPorts:
			p.scope = flat
		default:
			p.scope = global
		}
	}
	nets := newNetworks(p)
	for i, rs := range sheets {
		if rs == nil {
			continue
		}
		if err := projectSheet(d.Pages[i], rs, nets); err != nil {
			return nil, diagnostic.Wrap("%@", err, p.sheets[i])
		}
	}
	nets.finish(d)
	return d, nil
}
