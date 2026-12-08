package inputfile

import (
	"os"
	"path/filepath"
	"strings"

	"schview/internal/diagnostic"
)

// EDA projects store Windows paths; case-sensitive Mac volumes also need a component-wise match.
func MatchCase(path string) (string, error) {
	if _, err := os.Stat(path); err == nil {
		return path, nil
	}
	parent := filepath.Dir(path)
	if parent == path {
		return "", os.ErrNotExist
	}
	parent, err := MatchCase(parent)
	if err != nil {
		return "", err
	}
	entries, err := os.ReadDir(parent)
	if err != nil {
		return "", err
	}
	match := ""
	for _, entry := range entries {
		if strings.EqualFold(entry.Name(), filepath.Base(path)) {
			if match != "" {
				return "", diagnostic.New("ambiguous path: %@", path)
			}
			match = entry.Name()
		}
	}
	if match == "" {
		return "", os.ErrNotExist
	}
	return filepath.Join(parent, match), nil
}
