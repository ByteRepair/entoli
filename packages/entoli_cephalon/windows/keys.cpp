#include "keys.h"

#include <algorithm>
#include <cctype>
#include <map>

namespace entoli_cephalon {
namespace {

std::optional<WORD> ModifierOf(const std::string& name) {
  if (name == "ctrl" || name == "control" || name == "cmd" ||
      name == "command") {
    return static_cast<WORD>(VK_CONTROL);
  }
  if (name == "alt" || name == "option" || name == "opt") {
    return static_cast<WORD>(VK_MENU);
  }
  if (name == "shift") return static_cast<WORD>(VK_SHIFT);
  if (name == "win" || name == "windows" || name == "super" ||
      name == "meta") {
    return static_cast<WORD>(VK_LWIN);
  }
  return std::nullopt;
}

std::optional<WORD> KeyOf(const std::string& name,
                          std::vector<WORD>* modifiers) {
  static const std::map<std::string, int> kNamed = {
      {"enter", VK_RETURN},     {"return", VK_RETURN},
      {"tab", VK_TAB},          {"space", VK_SPACE},
      {"escape", VK_ESCAPE},    {"esc", VK_ESCAPE},
      {"backspace", VK_BACK},   {"delete", VK_DELETE},
      {"del", VK_DELETE},       {"insert", VK_INSERT},
      {"home", VK_HOME},        {"end", VK_END},
      {"pageup", VK_PRIOR},     {"page_up", VK_PRIOR},
      {"pgup", VK_PRIOR},       {"pagedown", VK_NEXT},
      {"page_down", VK_NEXT},   {"pgdn", VK_NEXT},
      {"up", VK_UP},            {"arrowup", VK_UP},
      {"down", VK_DOWN},        {"arrowdown", VK_DOWN},
      {"left", VK_LEFT},        {"arrowleft", VK_LEFT},
      {"right", VK_RIGHT},      {"arrowright", VK_RIGHT},
      {"capslock", VK_CAPITAL}, {"printscreen", VK_SNAPSHOT},
      {"menu", VK_APPS},        {"plus", VK_OEM_PLUS},
      {"minus", VK_OEM_MINUS},
  };
  if (auto named = kNamed.find(name); named != kNamed.end()) {
    return static_cast<WORD>(named->second);
  }
  if (name.size() >= 2 && name.size() <= 3 && name[0] == 'f') {
    int number = 0;
    for (size_t i = 1; i < name.size(); ++i) {
      if (!std::isdigit(static_cast<unsigned char>(name[i]))) {
        return std::nullopt;
      }
      number = number * 10 + (name[i] - '0');
    }
    if (number < 1 || number > 24) return std::nullopt;
    return static_cast<WORD>(VK_F1 + number - 1);
  }
  if (name.size() != 1) return std::nullopt;
  const char c = name[0];
  if (c >= 'a' && c <= 'z') return static_cast<WORD>('A' + (c - 'a'));
  if (c >= '0' && c <= '9') return static_cast<WORD>(c);
  const SHORT scan = VkKeyScanW(static_cast<WCHAR>(static_cast<unsigned char>(c)));
  if (scan == -1) return std::nullopt;
  const auto add = [modifiers](WORD modifier) {
    if (std::find(modifiers->begin(), modifiers->end(), modifier) ==
        modifiers->end()) {
      modifiers->push_back(modifier);
    }
  };
  if (scan & 0x100) add(VK_SHIFT);
  if (scan & 0x200) add(VK_CONTROL);
  if (scan & 0x400) add(VK_MENU);
  return static_cast<WORD>(scan & 0xFF);
}

}  // namespace

std::optional<Chord> ParseChord(const std::string& text) {
  std::string lower;
  for (char c : text) {
    if (c != ' ') {
      lower += static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    }
  }
  std::vector<std::string> parts;
  size_t start = 0;
  for (size_t plus = lower.find('+'); plus != std::string::npos;
       plus = lower.find('+', start)) {
    parts.push_back(lower.substr(start, plus - start));
    start = plus + 1;
  }
  parts.push_back(lower.substr(start));
  // A trailing `++` (or `+` alone) is the plus key itself.
  if (parts.size() >= 2 && parts.back().empty() &&
      parts[parts.size() - 2].empty()) {
    parts.pop_back();
    parts.back() = "+";
  }

  Chord chord;
  for (size_t i = 0; i < parts.size(); ++i) {
    const bool last = i + 1 == parts.size();
    if (auto modifier = ModifierOf(parts[i])) {
      if (last) {
        chord.key = *modifier;  // A modifier pressed on its own.
      } else {
        chord.modifiers.push_back(*modifier);
      }
      continue;
    }
    if (!last) return std::nullopt;
    auto key = KeyOf(parts[i], &chord.modifiers);
    if (!key) return std::nullopt;
    chord.key = *key;
  }
  if (chord.key == 0) return std::nullopt;
  return chord;
}

UINT HotkeyModifiers(const Chord& chord) {
  UINT flags = 0;
  for (WORD modifier : chord.modifiers) {
    switch (modifier) {
      case VK_CONTROL:
        flags |= MOD_CONTROL;
        break;
      case VK_MENU:
        flags |= MOD_ALT;
        break;
      case VK_SHIFT:
        flags |= MOD_SHIFT;
        break;
      case VK_LWIN:
        flags |= MOD_WIN;
        break;
    }
  }
  return flags;
}

bool IsModifier(WORD key) {
  switch (key) {
    case VK_CONTROL:
    case VK_LCONTROL:
    case VK_RCONTROL:
    case VK_MENU:
    case VK_LMENU:
    case VK_RMENU:
    case VK_SHIFT:
    case VK_LSHIFT:
    case VK_RSHIFT:
    case VK_LWIN:
    case VK_RWIN:
      return true;
  }
  return false;
}

bool IsExtendedKey(WORD key) {
  switch (key) {
    case VK_INSERT:
    case VK_DELETE:
    case VK_HOME:
    case VK_END:
    case VK_PRIOR:
    case VK_NEXT:
    case VK_UP:
    case VK_DOWN:
    case VK_LEFT:
    case VK_RIGHT:
    case VK_RCONTROL:
    case VK_RMENU:
    case VK_LWIN:
    case VK_RWIN:
    case VK_APPS:
    case VK_SNAPSHOT:
    case VK_DIVIDE:
    case VK_NUMLOCK:
      return true;
  }
  return false;
}

}  // namespace entoli_cephalon
