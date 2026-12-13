package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"schview/internal/allegro"
	"schview/internal/altium"
	"schview/internal/diagnostic"
	"schview/internal/inputfile"
	"schview/internal/orcad"
	"schview/internal/schematic"
)

func main() {
	root := flag.String("root", "", "additional directory for external sheets")
	encoding := flag.String("encoding", "GB18030", "legacy string code page")
	jsonErrors := flag.Bool("json-errors", false, "emit structured diagnostics on stderr")
	chunks := flag.Bool("chunks", false, "stream metadata and item batches to SchView")
	flag.Parse()
	if flag.NArg() != 1 {
		fmt.Fprintln(os.Stderr, "usage: schview-reader [-root dir] design.{dsn,SchDoc,PrjPcb,brd}")
		os.Exit(2)
	}
	inputfile.CodePage = *encoding
	file := flag.Arg(0)
	var d *schematic.Document
	var e error
	switch strings.ToLower(filepath.Ext(file)) {
	case ".brd":
		d, e = allegro.Read(file)
	case ".schdoc", ".prjpcb":
		d, e = altium.Read(file, *root)
	default:
		d, e = orcad.Read(file, *root)
	}
	if e == nil {
		out := json.NewEncoder(os.Stdout)
		if *chunks {
			e = writeChunks(out, d)
		} else {
			e = out.Encode(d)
		}
	}
	if e != nil {
		if *jsonErrors {
			_ = json.NewEncoder(os.Stderr).Encode(diagnostic.FromError(e))
		} else {
			fmt.Fprintln(os.Stderr, e)
		}
		os.Exit(1)
	}
}

// Counts delimit sheets and let the client reject an incomplete stream.
func writeChunks(out *json.Encoder, d *schematic.Document) error {
	header := struct {
		Model  schematic.Document `json:"model"`
		Counts []int              `json:"counts"`
	}{Model: *d, Counts: make([]int, len(d.Pages))}
	header.Model.Pages = make([]*schematic.Sheet, len(d.Pages))
	for i, page := range d.Pages {
		meta := *page
		meta.Items = []schematic.Item{}
		header.Model.Pages[i] = &meta
		header.Counts[i] = len(page.Items)
	}
	if err := out.Encode(header); err != nil {
		return err
	}
	const batchSize = 128
	for _, page := range d.Pages {
		for start := 0; start < len(page.Items); start += batchSize {
			if err := out.Encode(page.Items[start:min(start+batchSize, len(page.Items))]); err != nil {
				return err
			}
		}
	}
	return nil
}
