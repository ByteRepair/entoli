#ifndef ENTOLI_CEPHALON_WIN_UTIL_H_
#define ENTOLI_CEPHALON_WIN_UTIL_H_

#include <windows.h>

#include <string>

// Windows SDKs older than 10.0.19041 lack it.
#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

namespace entoli_cephalon {

// This DLL's instance, which owns the window classes it registers.
HINSTANCE ModuleInstance();

// Whether [window] belongs to this process, Entoli's.
bool IsOwnWindow(HWND window);

std::wstring Widen(const std::string& utf8);
std::string Narrow(const std::wstring& wide);

}  // namespace entoli_cephalon

#endif  // ENTOLI_CEPHALON_WIN_UTIL_H_
