// Package altium imports Altium Designer schematic documents and project manifests.
package altium

import (
	"bytes"
	"encoding/binary"
	"strconv"
	"strings"

	"schview/internal/cfb"
	"schview/internal/diagnostic"
	"schview/internal/inputfile"
)

type record map[string]string

func properties(raw []byte) record {
	r := record{}
	for _, field := range bytes.Split(bytes.TrimRight(raw, "\x00\r\n"), []byte("|")) {
		key, value, ok := bytes.Cut(field, []byte("="))
		if ok {
			r[strings.ToUpper(string(key))] = inputfile.Decode(value)
		}
	}
	return r
}
func (r record) text(key string) string {
	if s, ok := r["%UTF8%"+key]; ok {
		return s
	}
	return r[key]
}
func (r record) number(key string) int {
	n, _ := strconv.ParseInt(r[key], 10, 32)
	return int(n)
}
func (r record) owner() int {
	index, err := strconv.Atoi(r["OWNERINDEX"])
	if err != nil {
		return -1
	}
	return index
}
func (r record) coord(key string) float64 {
	return float64(r.number(key)) + float64(r.number(key+"_FRAC"))/100000
}
func readRecords(data []byte) ([]record, error) {
	file, err := cfb.Open(data)
	if err != nil {
		return nil, diagnostic.Wrap("SchDoc compound file", err)
	}
	stream, ok, err := file.Stream("FileHeader")
	if err != nil {
		return nil, err
	}
	if !ok {
		return nil, diagnostic.New("SchDoc is missing its FileHeader stream.")
	}
	var rows []record
	for len(stream) > 0 {
		if len(stream) < 4 {
			return nil, diagnostic.New("Incomplete record header in FileHeader.")
		}
		n := int(binary.LittleEndian.Uint32(stream[:4]))
		stream = stream[4:]
		if n>>24 != 0 {
			return nil, diagnostic.New("Unsupported SchDoc record encoding %@.", n>>24)
		}
		if n == 0 || n > len(stream) {
			return nil, diagnostic.New("Invalid record length in FileHeader.")
		}
		rows = append(rows, properties(stream[:n]))
		stream = stream[n:]
	}
	if len(rows) < 2 || !strings.EqualFold(rows[0]["HEADER"], "Protel for Windows - Schematic Capture Binary File Version 5.0") {
		return nil, diagnostic.New("Unrecognized SchDoc header. Binary version 5.0 is supported.")
	}
	// OwnerIndex counts all objects starting at the sheet record, excluding the file header.
	for i, r := range rows[1:] {
		if _, err := strconv.Atoi(r["RECORD"]); err != nil {
			return nil, diagnostic.New("SchDoc object %@ has no valid type.", i)
		}
	}
	return rows[1:], nil
}
