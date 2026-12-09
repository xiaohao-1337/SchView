// Adapted for SchView from Agni v0.15.14 (Apache-2.0). See README.md and ThirdParty/Agni-NOTICE.
package orcad

import (
	"path"
	"sort"
	"strings"

	"schview/internal/cfb"
	"schview/internal/diagnostic"
)

// dsn is one loaded .DSN.
type dsn struct {
	name        string
	digest      string
	lib         *library
	cache       *cache
	folderNames map[string]string
	folders     map[string][]*page // schematic folder (lower case) -> its pages in name order
	root        string             // the root folder's key
	occ         *scope             // the root's occurrence tree
}

func load(b []byte, name string) (*dsn, error) {
	if !cfb.IsCompoundFile(b) {
		return nil, diagnostic.New("%@ has no OrCAD Capture compound-file signature. A SPECCTRA .dsn is a text routing file.", path.Base(name))
	}
	f, err := cfb.Open(b)
	if err != nil {
		return nil, diagnostic.Wrap("%@", err, path.Base(name))
	}
	stream := func(p string) ([]byte, error) {
		data, ok, err := f.Stream(p)
		if err == nil && !ok {
			err = diagnostic.New("no %@ stream", p)
		}
		return data, err
	}
	lb, err := stream("Library")
	if err != nil {
		return nil, diagnostic.Wrap("%@", err, path.Base(name))
	}
	d := &dsn{name: name, folders: map[string][]*page{}, folderNames: map[string]string{}}
	if d.lib, err = parseLibrary(lb); err != nil {
		return nil, diagnostic.Wrap("%@", err, path.Base(name))
	}
	cb, err := stream("Cache")
	if err != nil {
		return nil, diagnostic.Wrap("%@", err, path.Base(name))
	}
	if d.cache, err = parseCache(cb, d.lib); err != nil {
		return nil, diagnostic.Wrap("%@", err, path.Base(name))
	}
	views, _ := f.Children("Views")
	sort.Strings(views)
	for _, folder := range views {
		pages, ok := f.Children("Views/" + folder + "/Pages")
		if !ok {
			continue
		}
		sort.Strings(pages)
		key := strings.ToLower(folder)
		d.folderNames[key] = folder
		for _, pn := range pages {
			pb, err := stream("Views/" + folder + "/Pages/" + pn)
			if err != nil {
				return nil, diagnostic.Wrap("%@", err, path.Base(name))
			}
			pg, err := parsePage(pb, d.lib)
			if err != nil {
				return nil, diagnostic.Wrap("%@ · Sheet %@/%@", err, path.Base(name), folder, pn)
			}
			if pg.name == "" {
				pg.name = pn
			}
			d.folders[key] = append(d.folders[key], pg)
		}
	}
	if len(d.folders) == 0 {
		return nil, diagnostic.New("%@: the design holds no schematic pages", path.Base(name))
	}
	// Fall back to the first schematic folder if the declared root is absent.
	rootFolder := ""
	for _, folder := range views {
		if _, ok := d.folders[strings.ToLower(folder)]; !ok {
			continue
		}
		if rootFolder == "" || strings.EqualFold(folder, d.lib.root) {
			rootFolder = folder
		}
	}
	d.root = strings.ToLower(rootFolder)
	hb, ok, err := f.Stream("Views/" + rootFolder + "/Hierarchy/Hierarchy")
	if err != nil {
		return nil, diagnostic.Wrap("%@", err, path.Base(name))
	}
	if ok {
		if d.occ, err = parseHierarchy(hb); err != nil {
			return nil, diagnostic.Wrap("%@", err, path.Base(name))
		}
	}
	return d, nil
}
