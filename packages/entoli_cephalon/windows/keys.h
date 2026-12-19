#ifndef ENTOLI_CEPHALON_KEYS_H_
#define ENTOLI_CEPHALON_KEYS_H_

#include <windows.h>

#include <optional>
#include <string>
#include <vector>

namespace entoli_cephalon {

// A key and the modifiers held with it, as virtual-key codes.
struct Chord {
  std::vector<WORD> modifiers;
  WORD key = 0;
};

// Reads names like `ctrl+alt+space`, `enter` or `shift+f5`. `cmd` is
// Control here, so a chord written for a Mac does the same thing.
std::optional<Chord> ParseChord(const std::string& text);

// The chord's modifiers as RegisterHotKey's MOD_ flags.
UINT HotkeyModifiers(const Chord& chord);

bool IsModifier(WORD key);

// Whether the key's scan code carries the extended (E0) prefix.
bool IsExtendedKey(WORD key);

}  // namespace entoli_cephalon

#endif  // ENTOLI_CEPHALON_KEYS_H_
