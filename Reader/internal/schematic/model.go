// Package schematic defines the format-independent document emitted to SchView.
package schematic

import "schview/internal/diagnostic"

type XY [2]float64

type Item struct {
	Image       []byte `json:",omitempty"`
	Kind        string
	Points      []XY
	Text        string  `json:",omitempty"`
	Ref         string  `json:",omitempty"`
	Number      string  `json:",omitempty"`
	Net         int     `json:",omitempty"`
	Members     []int   `json:",omitempty"`
	Status      string  `json:",omitempty"`
	Height      int64   `json:",omitempty"`
	Turns       int     `json:",omitempty"`
	Align       string  `json:",omitempty"`
	FillColor   *int    `json:",omitempty"`
	Filled      bool    `json:",omitempty"`
	Layer       int     `json:",omitempty"`
	StrokeWidth float64 `json:",omitempty"`
	Angle       float64 `json:",omitempty"`
	Mirrored    bool    `json:",omitempty"`
	Hole        float64 `json:",omitempty"`
}
type BoardLayer struct {
	InitiallyHidden bool `json:",omitempty"`
	ID              int  `json:"id"`
	Name            string
}
type Sheet struct {
	BoardOrigin                *XY `json:",omitempty"`
	Name, Folder, Path, Source string
	Width, Height              float64
	Items                      []Item
	Warnings                   []*diagnostic.Message
	Layers                     []BoardLayer `json:",omitempty"`
	warningKeys                map[string]struct{}
}
type Document struct {
	Format, Parser string
	Pages          []*Sheet
	Nets           map[int]string
	Files          map[string]string
	FileTargets    map[string]string `json:",omitempty"`
}

func (s *Sheet) Add(kind string, pts ...XY) *Item {
	s.Items = append(s.Items, Item{Kind: kind, Points: pts})
	return &s.Items[len(s.Items)-1]
}
func (s *Sheet) Warn(reason *diagnostic.Message) {
	if s.warningKeys == nil {
		s.warningKeys = make(map[string]struct{})
		for _, w := range s.Warnings {
			s.warningKeys[w.Error()] = struct{}{}
		}
	}
	key := reason.Error()
	if _, exists := s.warningKeys[key]; exists {
		return
	}
	s.warningKeys[key] = struct{}{}
	s.Warnings = append(s.Warnings, reason)
}
