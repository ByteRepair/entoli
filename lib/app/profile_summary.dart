import "package:entoli_core/model/profile.dart";

/// One line of the profile card: what it says, and whether the field it
/// reads is set, which is drawn quieter where it is not.
typedef ProfileLine = ({String text, bool set});

/// The profile as Settings' card reads it: name, age, religion and
/// profession, a placeholder where one is unset.
class ProfileSummary {
  ProfileSummary(Profile? profile, {required DateTime today})
    : name = _line(profile?.name, "Your name"),
      age = _line(_age(profile?.dateOfBirth, today), "Age not set"),
      religion = _line(profile?.religion, "Religion not set"),
      profession = _line(profile?.profession, "Profession not set");

  final ProfileLine name;
  final ProfileLine age;
  final ProfileLine religion;
  final ProfileLine profession;

  static ProfileLine _line(String? value, String unset) {
    final text = value?.trim() ?? "";
    return text.isEmpty ? (text: unset, set: false) : (text: text, set: true);
  }

  /// [dob], an ISO date, as an age on [today]; null where it is not a date
  /// in the past.
  static String? _age(String? dob, DateTime today) {
    final born = dob == null ? null : DateTime.tryParse(dob.trim());
    if (born == null || born.isAfter(today)) return null;
    final hadBirthday =
        today.month > born.month ||
        (today.month == born.month && today.day >= born.day);
    final years = today.year - born.year - (hadBirthday ? 0 : 1);
    return years == 1 ? "1 year old" : "$years years old";
  }
}
