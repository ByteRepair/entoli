import "package:entoli_core/model/l10n/app_language.dart";
import "package:entoli_core/model/l10n/greek/greek.dart";
import "package:entoli_core/model/l10n/translation.dart";

/// The viewer's translations: the core's catalogues with its own on top.
final viewerTranslations = Translations({
  AppLanguage.greek: [coreGreek, _greek],
});

const _greek = <String, String>{
  "Open in Entoli": "Άνοιγμα στο Entoli",
  "Get Entoli": "Λήψη του Entoli",
  "Read a chat someone exported from Entoli. Choose its .{chatFileExtension} file, or drop it anywhere on this page. It is opened here, in your browser, and sent nowhere.": "Διαβάστε μια συνομιλία που εξήγαγε κάποιος από το Entoli. Επιλέξτε το αρχείο της .{chatFileExtension} ή σύρετέ το οπουδήποτε σε αυτή τη σελίδα. Ανοίγει εδώ, στο πρόγραμμα περιήγησής σας, και δεν στέλνεται πουθενά.",
  "Choose a chat file": "Επιλογή αρχείου συνομιλίας",
  "A skill opens in Entoli.": "Μια δεξιότητα ανοίγει στο Entoli.",
  "An integration opens in Entoli.": "Μια ενσωμάτωση ανοίγει στο Entoli.",
  "The agent's browser opens in Entoli.":
      "Το πρόγραμμα περιήγησης του πράκτορα ανοίγει στο Entoli.",
  "This link is incomplete or not a shared chat.":
      "Αυτός ο σύνδεσμος είναι ελλιπής ή δεν είναι κοινοποιημένη συνομιλία.",
  "That file is incomplete or not a chat exported from Entoli.": "Αυτό το αρχείο είναι ελλιπές ή δεν είναι συνομιλία που εξήχθη από το Entoli.",
};
