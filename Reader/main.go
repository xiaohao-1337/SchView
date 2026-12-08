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
		e = json.NewEncoder(os.Stdout).Encode(d)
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
