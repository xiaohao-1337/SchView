package inputfile

import (
	"os"
	"path/filepath"
	"testing"
)

func TestReadRejectsDeviceLink(t *testing.T) {
	path := filepath.Join(t.TempDir(), "sheet.dsn")
	if err := os.Symlink(os.DevNull, path); err != nil {
		t.Fatal(err)
	}
	if _, err := Read(path); err == nil {
		t.Fatal("accepted a device as a sheet")
	}
}
