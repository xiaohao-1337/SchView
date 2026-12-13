package cfb

import (
	"bytes"
	"testing"
)

func TestChainBounds(t *testing.T) {
	for _, mini := range []bool{false, true} {
		table := []uint32{1, cfbEnd}
		f := File{sector: 4, mini: 4, b: []byte("----abcdefgh"), ministream: []byte("abcdefgh"), fat: table, minifat: table}
		read := f.chain
		if mini {
			read = f.miniChain
		}
		if data, err := read(0, 5); err != nil || !bytes.Equal(data, []byte("abcde")) {
			t.Fatalf("mini=%v padded stream: %q %v", mini, data, err)
		}
		if _, err := read(0, 9); err == nil {
			t.Fatalf("mini=%v accepted truncated stream", mini)
		}
		if _, err := read(2, 1); err == nil {
			t.Fatalf("mini=%v accepted invalid sector", mini)
		}
		table[1] = 0
		if _, err := read(0, 8); err == nil {
			t.Fatalf("mini=%v accepted a cycle", mini)
		}
		if !mini {
			if _, err := read(0, -1); err == nil {
				t.Fatal("accepted directory cycle")
			}
		}
	}
}
