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

const maxSheets = 10000

type importer struct {
	doc                   *Document
	graph                 *graph
	projectDir, extraRoot string
	origins               map[string]string // candidate path to original path, empty when shared
	loaded                map[string]*dsn
	active                map[string]bool
}

type designFolder struct {
	*dsn
	original string // expected design path before relocation
	folder   string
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
	d := &Document{Parser: Version, Nets: map[int]string{}, Files: map[string]string{}, FileTargets: map[string]string{}}
	imp := &importer{doc: d, graph: newGraph(), projectDir: filepath.Dir(file),
		loaded: map[string]*dsn{}, active: map[string]bool{}}
	if extraRoot != "" {
		r, e := filepath.Abs(extraRoot)
		if e != nil {
			return nil, e
		}
		r, e = filepath.EvalSymlinks(r)
		if e != nil {
			return nil, e
		}
		imp.extraRoot = r
		imp.origins = map[string]string{}
	}
	top, err := imp.open(file, false)
	if err != nil {
		return nil, err
	}
	d.Format = fmt.Sprintf("%d.%d", top.lib.major, top.lib.minor)
	start := designFolder{top, file, top.root}
	if imp.extraRoot != "" {
		if err := imp.collectReferences(start, map[designFolder]bool{}); err != nil {
			return nil, err
		}
	}
	if err = imp.walk(start, "/", top.occ, 0); err != nil {
		return nil, err
	}
	imp.graph.finish(d)
	return d, nil
}
func (i *importer) open(matched string, collecting bool) (*dsn, error) {
	real, err := filepath.EvalSymlinks(matched)
	if err != nil {
		return nil, err
	}
	d := i.loaded[real]
	if d == nil {
		b, err := inputfile.Read(real)
		if err != nil {
			return nil, err
		}
		d, err = load(b, real)
		if err != nil {
			return nil, err
		}
		d.digest = fmt.Sprintf("%x", sha256.Sum256(b))
		i.loaded[real] = d
	}
	if !collecting {
		i.doc.Files[real] = d.digest
		i.doc.FileTargets[matched] = real
	}
	return d, nil
}

func referencePath(from, ref string) string {
	if filepath.IsAbs(ref) {
		return filepath.Clean(ref)
	}
	return filepath.Join(filepath.Dir(from), ref)
}

func (i *importer) child(parent designFolder, bl block, collecting bool) (designFolder, error) {
	child := parent
	child.folder = strings.ToLower(bl.folder)
	if bl.file != "" {
		ref := filepath.FromSlash(strings.ReplaceAll(bl.file, "\\", "/"))
		original := referencePath(parent.original, ref)
		matched, err := i.resolve(parent, ref, original, collecting)
		if err != nil {
			return child, err
		}
		child.dsn, err = i.open(matched, collecting)
		if err != nil {
			return child, err
		}
		child.original = original
		if strings.EqualFold(matched, original) {
			// Dependencies of a design opened through a symlink live beside its target.
			child.original = child.name
		}
	}
	if child.folder == "" || (bl.file != "" && len(child.folders) == 1 && child.folders[child.folder] == nil) {
		child.folder = child.root
	}
	return child, nil
}

func (i *importer) resolve(parent designFolder, ref, original string, collecting bool) (string, error) {
	paths := []string{original}
	exact := len(paths)
	originKey := strings.ToLower(original)
	if i.extraRoot != "" {
		rel, err := filepath.Rel(i.projectDir, original)
		if err != nil {
			return "", err
		}
		paths = append(paths, filepath.Join(i.extraRoot, rel))
		exact = len(paths)
		paths = append(paths, referencePath(parent.name, ref), filepath.Join(i.extraRoot, ref), filepath.Join(i.extraRoot, filepath.Base(ref)))
		if collecting {
			for _, path := range paths {
				key := strings.ToLower(path)
				if prev, ok := i.origins[key]; ok && prev != originKey {
					i.origins[key] = ""
				} else {
					i.origins[key] = originKey
				}
			}
		}
	}
	ambiguous := false
	for n, path := range paths {
		if n >= exact && !collecting && i.origins[strings.ToLower(path)] != originKey {
			ambiguous = true
			continue
		}
		matched, err := inputfile.MatchCase(path)
		if err == nil {
			// MatchCase can return a directory entry whose symlink target is missing.
			if _, err = os.Stat(matched); err == nil {
				return matched, nil
			}
		}
		if !os.IsNotExist(err) {
			return "", err
		}
	}
	if ambiguous {
		return "", diagnostic.New("Multiple sheets share this filename. Locate %@ by its project-relative path.", original)
	}
	return "", diagnostic.New("Dependency %@ was not found. Choose the subsheet folder to locate it.", ref)
}

// Collect candidate references before using any basename fallback to build the netlist.
func (i *importer) collectReferences(s designFolder, seen map[designFolder]bool) error {
	key := s.name + "\x00" + s.folder
	if seen[s] || i.active[key] || len(i.active) > maxDepth {
		return nil
	}
	if len(seen) >= maxSheets {
		return diagnostic.New("Too many sheet instances.")
	}
	seen[s], i.active[key] = true, true
	defer delete(i.active, key)
	for _, pg := range s.folders[s.folder] {
		for _, bl := range pg.blocks {
			child, err := i.child(s, bl, true)
			if err == nil {
				if err := i.collectReferences(child, seen); err != nil {
					return err
				}
			}
		}
	}
	return nil
}

func (i *importer) walk(design designFolder, path string, sc *scope, depth int) error {
	d, folder := design.dsn, design.folder
	key := d.name + "\x00" + folder
	if i.active[key] || depth > maxDepth {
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
		if len(i.doc.Pages) >= maxSheets {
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
			child, err := i.child(design, bl, false)
			if err == nil {
				err = i.walk(child, childPath, nested, depth+1)
			}
			if err != nil {
				if len(i.doc.Pages) >= maxSheets {
					return diagnostic.New("Too many sheet instances.")
				}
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
