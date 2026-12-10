import "package:entoli_core/model/l10n/phrases.dart";
import "package:entoli_core/model/l10n/phrase.dart";

/// What the shared-chat viewer says beside what the core does.
enum ViewerPhrase with Phrase {
  openInEntoli("Open in Entoli", greek: "Άνοιγμα στο Entoli"),
  getEntoli("Get Entoli", greek: "Λήψη του Entoli"),
  readAChatSomeoneExported(
    "Read a chat someone exported from Entoli. Choose its .{chatFileExtension} file, or drop it anywhere on this page. It is opened here, in your browser, and sent nowhere.",
    greek: "Διαβάστε μια συνομιλία που εξήγαγε κάποιος από το Entoli. Επιλέξτε το αρχείο της .{chatFileExtension} ή σύρετέ το οπουδήποτε σε αυτή τη σελίδα. Ανοίγει εδώ, στο πρόγραμμα περιήγησής σας, και δεν στέλνεται πουθενά.",
  ),
  chooseAChatFile("Choose a chat file", greek: "Επιλογή αρχείου συνομιλίας"),
  aSkillOpensInEntoli(
    "A skill opens in Entoli.",
    greek: "Μια δεξιότητα ανοίγει στο Entoli.",
  ),
  anIntegrationOpensInEntoli(
    "An integration opens in Entoli.",
    greek: "Μια ενσωμάτωση ανοίγει στο Entoli.",
  ),
  theAgentsBrowserOpensIn(
    "The agent's browser opens in Entoli.",
    greek: "Το πρόγραμμα περιήγησης του πράκτορα ανοίγει στο Entoli.",
  ),
  thisLinkIsIncompleteOr(
    "This link is incomplete or not a shared chat.",
    greek:
        "Αυτός ο σύνδεσμος είναι ελλιπής ή δεν είναι κοινοποιημένη συνομιλία.",
  ),
  thatFileIsIncompleteOr(
    "That file is incomplete or not a chat exported from Entoli.",
    greek: "Αυτό το αρχείο είναι ελλιπές ή δεν είναι συνομιλία που εξήχθη από το Entoli.",
  );

  const ViewerPhrase(this.english, {this.greek});

  @override
  final String english;
  @override
  final String? greek;
}
