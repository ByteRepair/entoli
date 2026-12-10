import "../phrase.dart";

/// What the core's widgets say.
enum ViewPhrase with Phrase {
  thisChatHasNoPlan(
    "This chat has no plan.",
    greek: "Αυτή η συνομιλία δεν έχει πλάνο.",
  ),
  planDoneOfTotalDone(
    "Plan, {done} of {total} done",
    greek: "Πλάνο, {done} από {total} ολοκληρώθηκαν",
  ),
  expandActivities("Expand activities", greek: "Ανάπτυξη δραστηριοτήτων"),
  collapseActivities("Collapse activities", greek: "Σύμπτυξη δραστηριοτήτων"),
  openThePlan("Open the plan", greek: "Άνοιγμα πλάνου"),
  feelsFeelsWindWindUnit(
    "Feels {feels} · Wind {wind} {unit} · Humidity {humidity}%",
    greek: "Αίσθηση {feels} · Άνεμος {wind} {unit} · Υγρασία {humidity}%",
  ),
  rainChanceOfRain(
    "{rain}% chance of rain",
    greek: "{rain}% πιθανότητα βροχής",
  ),
  timer("Timer", greek: "Χρονόμετρο"),
  thisButtonIsntHookedUp(
    "This button isn't hooked up to anything",
    greek: "Αυτό το κουμπί δεν είναι συνδεδεμένο με τίποτα",
  ),
  showHiddenMore("Show {hidden} more", greek: "Εμφάνιση {hidden} ακόμη"),
  nMore("{n} more", greek: "{n} ακόμη"),
  allDay("All day", greek: "Ολοήμερο"),
  react("React", greek: "Αντίδραση"),
  jumpToLatest("Jump to latest", greek: "Μετάβαση στο τελευταίο"),
  messageCopied("Message copied", greek: "Το μήνυμα αντιγράφηκε"),
  markdownCopied("Markdown copied", greek: "Το Markdown αντιγράφηκε"),
  previousThread("Previous thread", greek: "Προηγούμενο νήμα"),
  nextThread("Next thread", greek: "Επόμενο νήμα"),
  copyMessage("Copy message", greek: "Αντιγραφή μηνύματος"),
  copyRawMarkdown(
    "Copy raw markdown",
    greek: "Αντιγραφή ακατέργαστου Markdown",
  ),
  reply("Reply", greek: "Απάντηση"),
  stopReading("Stop reading", greek: "Διακοπή ανάγνωσης"),
  readAloud("Read aloud", greek: "Ανάγνωση φωναχτά"),
  regenerate("Regenerate", greek: "Αναδημιουργία"),
  previewNThreadsBranchHere(
    "{preview}\n{n} threads branch here",
    greek: "{preview}\nΕδώ διακλαδίζονται {n} νήματα",
  ),
  exitCodeCode("Exit code: {code}", greek: "Κωδικός εξόδου: {code}"),
  noOutput("no output", greek: "καμία έξοδος"),
  copyCode("Copy code", greek: "Αντιγραφή κώδικα"),
  codeCopied("Code copied", greek: "Ο κώδικας αντιγράφηκε"),
  newFolder("New folder", greek: "Νέος φάκελος"),
  newFile("New file", greek: "Νέο αρχείο"),
  create("Create", greek: "Δημιουργία"),
  deleteName("Delete \"{name}\"?", greek: "Διαγραφή του «{name}»;"),
  deleteNItems("Delete {n} items?", greek: "Διαγραφή {n} στοιχείων;"),
  aFolderGoesWithEverything(
    "A folder goes with everything in it. This cannot be undone.",
    greek:
        "Ο φάκελος θα διαγραφεί μαζί με όλο το περιεχόμενό του. Η ενέργεια δεν μπορεί να αναιρεθεί.",
  ),
  thisCannotBeUndone(
    "This cannot be undone.",
    greek: "Η ενέργεια δεν μπορεί να αναιρεθεί.",
  ),
  noFileOpen("No file open", greek: "Κανένα ανοιχτό αρχείο"),
  pickAFileInThe(
    "Pick a file in the sidebar to open it here.",
    greek: "Επιλέξτε ένα αρχείο στην πλαϊνή στήλη για να το ανοίξετε εδώ.",
  ),
  thatFolderCouldNotBe(
    "That folder could not be read",
    greek: "Δεν ήταν δυνατή η ανάγνωση αυτού του φακέλου",
  ),
  nothingHereYet("Nothing here yet", greek: "Δεν υπάρχει τίποτα εδώ ακόμη"),
  theAgentsFilesLandHereShare(
    "The agent's files land here. Share files to Entoli to add your own.",
    greek:
        "Τα αρχεία του πράκτορα εμφανίζονται εδώ. Κοινοποιήστε αρχεία στο Entoli για να προσθέσετε δικά σας.",
  ),
  theAgentsFilesLandHere(
    "The agent's files land here.",
    greek: "Τα αρχεία του πράκτορα εμφανίζονται εδώ.",
  ),
  select("Select", greek: "Επιλογή"),
  cancelSelection("Cancel selection", greek: "Ακύρωση επιλογής"),
  pickEntries("Pick entries", greek: "Επιλέξτε στοιχεία"),
  nSelected("{n} selected", greek: "Επιλεγμένα: {n}"),
  openInAnotherApp("Open in another app", greek: "Άνοιγμα σε άλλη εφαρμογή"),
  newFolderItem("New folder…", greek: "Νέος φάκελος…"),
  newFileItem("New file…", greek: "Νέο αρχείο…"),
  showInFileManager(
    "Show in {fileManager}",
    greek: "Εμφάνιση στο {fileManager}",
  ),
  rename("Rename…", greek: "Μετονομασία…"),
  share("Share…", greek: "Κοινοποίηση…"),
  more("More", greek: "Περισσότερα"),
  couldNotBeRead("Could not be read", greek: "Δεν ήταν δυνατή η ανάγνωση"),
  filenameIsNotHere(
    "{filename} is not here",
    greek: "Το {filename} δεν υπάρχει εδώ",
  ),
  discardYourChanges(
    "Discard your changes?",
    greek: "Να απορριφθούν οι αλλαγές σας;",
  ),
  nameHasEditsThatHave(
    "{name} has edits that have not been saved.",
    greek: "Το {name} έχει αλλαγές που δεν έχουν αποθηκευτεί.",
  ),
  itIsNotAText("It is not a text file.", greek: "Δεν είναι αρχείο κειμένου."),
  savedName("Saved {name}", greek: "Το {name} αποθηκεύτηκε"),
  copiedName("Copied {name}", greek: "Το {name} αντιγράφηκε"),
  insert("Insert", greek: "Εισαγωγή"),
  preview("Preview", greek: "Προεπισκόπηση"),
  wrapLines("Wrap lines", greek: "Αναδίπλωση γραμμών"),
  textSize("Text size", greek: "Μέγεθος κειμένου"),
  thatFileCouldNotBe(
    "That file could not be read",
    greek: "Δεν ήταν δυνατή η ανάγνωση αυτού του αρχείου",
  ),
  tooLargeToShowHere(
    "Too large to show here",
    greek: "Πολύ μεγάλο για εμφάνιση εδώ",
  ),
  filesOverSizeOpenIn(
    "Files over {size} open in another app.",
    greek: "Τα αρχεία άνω των {size} ανοίγουν σε άλλη εφαρμογή.",
  ),
  copyText("Copy text", greek: "Αντιγραφή κειμένου"),
  moveToProject("Move to project", greek: "Μετακίνηση σε έργο"),
  showSidebar("Show sidebar", greek: "Εμφάνιση πλαϊνής στήλης"),
  thatDidNotWorkError(
    "That did not work: {error}",
    greek: "Δεν λειτούργησε: {error}",
  ),
  discardChanges("Discard changes", greek: "Απόρριψη αλλαγών"),
  throwAwayTheseEdits(
    "Throw away these edits?",
    greek: "Να απορριφθούν αυτές οι αλλαγές;",
  ),
  discard("Discard", greek: "Απόρριψη"),
  thisFileIsEmpty("This file is empty", greek: "Αυτό το αρχείο είναι κενό"),
  files("Files", greek: "Αρχεία"),
  noFilesWereShared("No files were shared", greek: "Δεν κοινοποιήθηκαν αρχεία"),
  theChatWasSharedWithout(
    "The chat was shared without its workspace.",
    greek: "Η συνομιλία κοινοποιήθηκε χωρίς τον χώρο εργασίας της.",
  );

  const ViewPhrase(this.english, {this.greek});

  @override
  final String english;
  @override
  final String? greek;
}
