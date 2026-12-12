import "package:entoli_app/app/profile_summary.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/profile.dart";
import "package:flutter_test/flutter_test.dart";

void main() {
  final today = DateTime(2026, 12, 3);

  test("each field is a line, the date of birth as an age", () {
    final s = ProfileSummary(
      const Profile(
        name: "Ada Lovelace",
        dateOfBirth: "1990-12-03",
        religion: "None",
        profession: "Mathematician",
      ),
      today: today,
      tr: AppLanguage.english.translations,
    );
    expect(s.name, (text: "Ada Lovelace", set: true));
    expect(s.age, (text: "36 years old", set: true));
    expect(s.religion, (text: "None", set: true));
    expect(s.profession, (text: "Mathematician", set: true));
  });

  test("an age turns over on the birthday, not before", () {
    String age(String dob) => ProfileSummary(
      Profile(dateOfBirth: dob),
      today: today,
      tr: AppLanguage.english.translations,
    ).age.text;
    expect(age("1990-12-04"), "35 years old");
    expect(age("2025-12-03"), "1 year old");
  });

  test("what is unset, or not a date in the past, reads as unset", () {
    final s = ProfileSummary(
      const Profile(dateOfBirth: "2030-01-01", religion: "  "),
      today: today,
      tr: AppLanguage.english.translations,
    );
    expect(s.name, (text: "Your name", set: false));
    expect(s.age, (text: "Age not set", set: false));
    expect(s.religion.set, isFalse);
    expect(
      ProfileSummary(
        null,
        today: today,
        tr: AppLanguage.english.translations,
      ).profession.set,
      isFalse,
    );
  });
}
