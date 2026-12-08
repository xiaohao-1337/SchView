// Package diagnostic keeps reader messages separate from names and text in the design.
// The English key is also the command-line fallback. The app translates it at display time.
package diagnostic

import (
	"errors"
	"fmt"
	"io/fs"
	"strings"
	"syscall"
)

type Message struct {
	Key   string   `json:"key"`
	Args  []string `json:"args,omitempty"`
	Cause *Message `json:"cause,omitempty"`
}

func New(key string, args ...any) *Message {
	m := &Message{Key: key}
	for _, arg := range args {
		m.Args = append(m.Args, fmt.Sprint(arg))
	}
	return m
}

func Wrap(key string, cause error, args ...any) *Message {
	m := New(key, args...)
	m.Cause = FromError(cause)
	return m
}

func (m *Message) Error() string {
	var b strings.Builder
	for i, part := range strings.Split(m.Key, "%@") {
		if i > 0 && i <= len(m.Args) {
			b.WriteString(m.Args[i-1])
		}
		b.WriteString(part)
	}
	if m.Cause != nil {
		b.WriteString(" · ")
		b.WriteString(m.Cause.Error())
	}
	return b.String()
}

func FromError(err error) *Message {
	switch e := err.(type) {
	case *Message:
		return e
	case *fs.PathError:
		return Wrap("%@", e.Err, e.Path)
	}
	switch {
	case errors.Is(err, fs.ErrNotExist):
		return New("File or directory not found.")
	case errors.Is(err, fs.ErrPermission):
		return New("Permission denied.")
	default:
		var code syscall.Errno
		if errors.As(err, &code) {
			return New("File system error %@.", int(code))
		}
		return New("The reader could not process the file.")
	}
}
