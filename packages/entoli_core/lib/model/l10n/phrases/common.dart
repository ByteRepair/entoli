import "../phrase.dart";

/// What the whole interface says: its buttons and its states.
enum CommonPhrase with Phrase {
  cancel("Cancel", greek: "Άκυρο"),
  close("Close", greek: "Κλείσιμο"),
  done("Done", greek: "Τέλος"),
  ok("OK", greek: "OK"),
  save("Save", greek: "Αποθήκευση"),
  delete("Delete", greek: "Διαγραφή"),
  remove("Remove", greek: "Αφαίρεση"),
  rename("Rename", greek: "Μετονομασία"),
  edit("Edit", greek: "Επεξεργασία"),
  add("Add", greek: "Προσθήκη"),
  copy("Copy", greek: "Αντιγραφή"),
  paste("Paste", greek: "Επικόλληση"),
  open("Open", greek: "Άνοιγμα"),
  back("Back", greek: "Πίσω"),
  next("Next", greek: "Επόμενο"),
  search("Search", greek: "Αναζήτηση"),
  retry("Retry", greek: "Νέα προσπάθεια"),
  tryAgain("Try again", greek: "Δοκιμάστε ξανά"),
  reset("Reset", greek: "Επαναφορά"),
  undo("Undo", greek: "Αναίρεση"),
  stop("Stop", greek: "Διακοπή"),
  continueLabel("Continue", greek: "Συνέχεια"),
  install("Install", greek: "Εγκατάσταση"),
  download("Download", greek: "Λήψη"),
  update("Update", greek: "Ενημέρωση"),
  export("Export", greek: "Εξαγωγή"),
  import("Import", greek: "Εισαγωγή"),
  share("Share", greek: "Κοινοποίηση"),
  send("Send", greek: "Αποστολή"),
  allow("Allow", greek: "Να επιτραπεί"),
  deny("Deny", greek: "Απόρριψη"),
  nameLabel("Name", greek: "Όνομα"),
  description("Description", greek: "Περιγραφή"),
  defaultLabel("Default", greek: "Προεπιλογή"),
  none("None", greek: "Κανένα"),
  on("On", greek: "Ενεργό"),
  off("Off", greek: "Ανενεργό"),
  settings("Settings", greek: "Ρυθμίσεις"),
  system("System", greek: "Σύστημα");

  const CommonPhrase(this.english, {this.greek});

  @override
  final String english;
  @override
  final String? greek;
}
