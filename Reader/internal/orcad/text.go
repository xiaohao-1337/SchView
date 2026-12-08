package orcad

import "schview/internal/inputfile"

func decodeText(b []byte) string { return inputfile.Decode(b) }
