package main

/*
#cgo LDFLAGS: -framework CoreFoundation
#include <CoreFoundation/CoreFoundation.h>
*/
import "C"

func systemPreferredLanguages() []string {
	languages := C.CFLocaleCopyPreferredLanguages()
	if languages == 0 {
		return nil
	}
	defer C.CFRelease(C.CFTypeRef(languages))

	count := C.CFArrayGetCount(languages)
	preferred := make([]string, 0, int(count))
	for i := C.CFIndex(0); i < count; i++ {
		language := C.CFStringRef(C.CFArrayGetValueAtIndex(languages, i))
		var identifier [128]C.char
		if C.CFStringGetCString(language, &identifier[0], C.CFIndex(len(identifier)), C.kCFStringEncodingUTF8) != 0 {
			preferred = append(preferred, C.GoString(&identifier[0]))
		}
	}
	return preferred
}
