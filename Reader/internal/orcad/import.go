package orcad

import (
	"crypto/sha256"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"schview/internal/diagnostic"
	"schview/internal/inputfile"
)

type importer struct {
	doc    *Document
	graph  *graph
	roots  []string
	loaded map[string]*dsn
	active map[string]bool
}

func Read(file, extraRoot string) (*Document, error) {
	file, err := filepath.Abs(file)
	if err != nil {
		return nil, err
	}
	file, err = filepath.EvalSymlinks(file)
	if err != nil {
		return nil, err
	}
	d := &Document{Parser: Version, Nets: map[int]string{}, Files: map[string]string{}}
	imp := &importer{d, newGraph(), []string{filepath.Dir(file)}, map[string]*dsn{}, map[string]bool{}}
	if extraRoot != "" {
		r, e := filepath.Abs(extraRoot)
		if e != nil {
			return nil, e
		}
		r, e = filepath.EvalSymlinks(r)
		if e != nil {
			return nil, e
		}
		imp.roots = append(imp.roots, r)
	}
	top, err := imp.open(file)
	if err != nil {
		return nil, err
	}
	d.Format = fmt.Sprintf("%d.%d", top.lib.major, top.lib.minor)
	if err = imp.walk(top, top.root, "/", top.occ, 0); err != nil {
		return nil, err
	}
	imp.graph.finish(d)
	return d, nil
}
func (i *importer) open(file string) (*dsn, error) {
	if cached := i.loaded[file]; cached != nil {
		return cached, nil
	}
	b, err := os.ReadFile(file)
	if err != nil {
		return nil, err
	}
	i.doc.Files[file] = fmt.Sprintf("%x", sha256.Sum256(b))
	d, err := load(b, file)
	if err == nil {
		i.loaded[file] = d
	}
	return d, err
}

func (i *importer) resolve(from, ref string) (string, error) {
	ref = filepath.FromSlash(strings.ReplaceAll(ref, "\\", "/"))
	names := []string{filepath.Join(filepath.Dir(from), ref)}
	if len(i.roots) > 1 {
		base := i.roots[1]
		names = append(names, filepath.Join(base, ref), filepath.Join(base, filepath.Base(ref)))
	}
	for _, p := range names {
		p, e := inputfile.MatchCase(p)
		if e != nil {
			continue
		}
		real, e := filepath.EvalSymlinks(p)
		if e != nil {
			continue
		}
		for _, r := range i.roots {
			rel, e := filepath.Rel(r, real)
			if e == nil && filepath.IsLocal(rel) {
				return p, nil
			}
		}
	}
	return "", diagnostic.New("Dependency %@ was not found. Choose the subsheet folder to locate it.", ref)
}
func (i *importer) walk(d *dsn, folder, path string, sc *scope, depth int) error {
	key := d.name + "\x00" + folder
	if i.active[key] || depth > 64 {
		return diagnostic.New("Subsheet hierarchy contains a cycle or is too deep.")
	}
	pages := d.folders[folder]
	if len(pages) == 0 {
		return diagnostic.New("Schematic folder %@ is missing.", folder)
	}
	i.active[key] = true
	defer delete(i.active, key)
	ports := map[string]bool{}
	for _, pg := range pages {
		for _, s := range pg.symbols {
			if s.kind == symPort {
				ports[strings.ToUpper(s.name)] = true
			}
		}
	}
	for _, pg := range pages {
		if len(i.doc.Pages) > 10000 {
			return diagnostic.New("Too many sheet instances.")
		}
		s := &Sheet{Name: pg.name, Folder: d.folderNames[folder], Path: path, Source: d.name, Width: float64(pg.size.x), Height: float64(pg.size.y), Items: []Item{}, Warnings: []*diagnostic.Message{}}
		i.doc.Pages = append(i.doc.Pages, s)
		ctx := newPageContext(i.graph, s, pg)
		ctx.draw(d, sc, ports)
		for _, bl := range pg.blocks {
			ref := bl.ref
			var nested *scope
			if o := sc.find(bl.db); o != nil {
				if o.ref != "" {
					ref = o.ref
				}
				nested = o.nested
			}
			childPath := strings.TrimSuffix(path, "/") + "/" + ref
			ctx.block(bl, childPath, ref)
			child := d
			var err error
			if bl.file != "" {
				var file string
				file, err = i.resolve(d.name, bl.file)
				if err == nil {
					child, err = i.open(file)
				}
			}
			if err == nil {
				childFolder := strings.ToLower(bl.folder)
				if childFolder == "" || (bl.file != "" && len(child.folders) == 1 && child.folders[childFolder] == nil) {
					childFolder = child.root
				}
				err = i.walk(child, childFolder, childPath, nested, depth+1)
			}
			if err != nil {
				msg := diagnostic.Wrap("%@", err, childPath)
				s.Warn(msg)
				i.doc.Pages = append(i.doc.Pages, &Sheet{Name: ref, Path: childPath, Folder: bl.folder, Source: bl.file, Warnings: []*diagnostic.Message{msg}, Items: []Item{}})
			}
		}
	}
	return nil
}
func sortedIDs(m map[uint32][]string) []uint32 {
	out := make([]uint32, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	sort.Slice(out, func(i, j int) bool { return out[i] < out[j] })
	return out
}
