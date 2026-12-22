/// The user's profile, injected at the end of the system prompt; every field is
/// optional and null means unset, and what applies to every turn is the global
/// AGENTS.md at the data dir's root, not here.
class Profile {
  const Profile({this.name, this.dateOfBirth, this.religion, this.profession});

  final String? name;

  /// ISO `YYYY-MM-DD`, stored as a string so the file imposes no date format.
  final String? dateOfBirth;
  final String? religion;
  final String? profession;

  bool get isEmpty =>
      (name == null || name!.isEmpty) &&
      (dateOfBirth == null || dateOfBirth!.isEmpty) &&
      (religion == null || religion!.isEmpty) &&
      (profession == null || profession!.isEmpty);

  Map<String, dynamic> toJson() => {
    if (name != null && name!.isNotEmpty) "name": name,
    if (dateOfBirth != null && dateOfBirth!.isNotEmpty)
      "dateOfBirth": dateOfBirth,
    if (religion != null && religion!.isNotEmpty) "religion": religion,
    if (profession != null && profession!.isNotEmpty) "profession": profession,
  };

  static Profile? fromJson(Object? value) {
    if (value is! Map) return null;
    String? field(String key) {
      final v = value[key];
      return v is String && v.isNotEmpty ? v : null;
    }

    final profile = Profile(
      name: field("name"),
      dateOfBirth: field("dateOfBirth"),
      religion: field("religion"),
      profession: field("profession"),
    );
    return profile.isEmpty ? null : profile;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Profile &&
          name == other.name &&
          dateOfBirth == other.dateOfBirth &&
          religion == other.religion &&
          profession == other.profession;

  @override
  int get hashCode => Object.hash(name, dateOfBirth, religion, profession);
}
