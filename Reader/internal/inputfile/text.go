package inputfile

/*
#cgo darwin LDFLAGS: -liconv
#include <iconv.h>
#include <stdlib.h>
static size_t convert(const char *code, char *src, size_t len, char *dst, size_t cap) {
    iconv_t cd = iconv_open("UTF-8", code);
    if (cd == (iconv_t)-1) return 0;
    size_t left = cap;
    size_t ret = iconv(cd, &src, &len, &dst, &left);
    iconv_close(cd);
    return ret == (size_t)-1 || len ? 0 : cap-left;
}
*/
import "C"
import (
	"strings"
	"unicode/utf8"
	"unsafe"
)

// Legacy strings can lack an explicit code page. The worker processes one design per run.
var CodePage = "GB18030"

func Decode(b []byte) string {
	if utf8.Valid(b) {
		return string(b)
	}
	for _, enc := range []string{CodePage, "WINDOWS-1252"} {
		code := C.CString(enc)
		dst := make([]byte, 4*len(b)+1)
		n := C.convert(code, (*C.char)(unsafe.Pointer(&b[0])), C.size_t(len(b)), (*C.char)(unsafe.Pointer(&dst[0])), C.size_t(len(dst)))
		C.free(unsafe.Pointer(code))
		if n > 0 {
			return string(dst[:n])
		}
	}
	return strings.ToValidUTF8(string(b), "�")
}
