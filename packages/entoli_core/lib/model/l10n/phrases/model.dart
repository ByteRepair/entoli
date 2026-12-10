import "../phrase.dart";

/// What the labels of the model say: themes, tones, dates.
enum ModelPhrase with Phrase {
  free("Free", greek: "Δωρεάν"),
  inputInOutputOutM(
    "{input} in · {output} out /M",
    greek: "{input} είσοδος · {output} έξοδος /M",
  ),
  aMomentAgo("a moment ago", greek: "πριν από λίγο"),
  nMinuteAgo("{n} minute ago", greek: "πριν από {n} λεπτό"),
  nMinutesAgo("{n} minutes ago", greek: "πριν από {n} λεπτά"),
  nHourAgo("{n} hour ago", greek: "πριν από {n} ώρα"),
  nHoursAgo("{n} hours ago", greek: "πριν από {n} ώρες"),
  nDayAgo("{n} day ago", greek: "πριν από {n} ημέρα"),
  nDaysAgo("{n} days ago", greek: "πριν από {n} ημέρες"),
  expiring("expiring", greek: "λήγει"),
  nMinuteLeft("{n} minute left", greek: "απομένει {n} λεπτό"),
  nMinutesLeft("{n} minutes left", greek: "απομένουν {n} λεπτά"),
  nHourLeft("{n} hour left", greek: "απομένει {n} ώρα"),
  nHoursLeft("{n} hours left", greek: "απομένουν {n} ώρες"),
  nDayLeft("{n} day left", greek: "απομένει {n} ημέρα"),
  nDaysLeft("{n} days left", greek: "απομένουν {n} ημέρες"),
  now("now", greek: "τώρα"),
  inNMinute("in {n} minute", greek: "σε {n} λεπτό"),
  inNMinutesWord("in {n} minutes", greek: "σε {n} λεπτά"),
  inNHour("in {n} hour", greek: "σε {n} ώρα"),
  inNHoursWord("in {n} hours", greek: "σε {n} ώρες"),
  inNDay("in {n} day", greek: "σε {n} ημέρα"),
  inNDays("in {n} days", greek: "σε {n} ημέρες"),
  today("Today", greek: "Σήμερα"),
  tomorrow("Tomorrow", greek: "Αύριο"),
  am("AM", greek: "π.μ."),
  pm("PM", greek: "μ.μ."),
  mon("Mon", greek: "Δευ"),
  tue("Tue", greek: "Τρί"),
  wed("Wed", greek: "Τετ"),
  thu("Thu", greek: "Πέμ"),
  fri("Fri", greek: "Παρ"),
  sat("Sat", greek: "Σάβ"),
  sun("Sun", greek: "Κυρ"),
  jan("Jan", greek: "Ιαν"),
  feb("Feb", greek: "Φεβ"),
  mar("Mar", greek: "Μαρ"),
  apr("Apr", greek: "Απρ"),
  jun("Jun", greek: "Ιουν"),
  jul("Jul", greek: "Ιουλ"),
  aug("Aug", greek: "Αυγ"),
  sep("Sep", greek: "Σεπ"),
  oct("Oct", greek: "Οκτ"),
  nov("Nov", greek: "Νοε"),
  dec("Dec", greek: "Δεκ"),
  inNSeconds("In {n} seconds", greek: "Σε {n} δευτερόλεπτα"),
  inNMinutes("In {n} minutes", greek: "Σε {n} λεπτά"),
  inNMinSSec("In {n} min {s} sec", greek: "Σε {n} λ. {s} δ."),
  inNHours("In {n} hours", greek: "Σε {n} ώρες"),
  inNHMMin("In {n} h {m} min", greek: "Σε {n} ω. {m} λ."),
  doesNotRepeat("Does not repeat", greek: "Δεν επαναλαμβάνεται"),
  hourly("Hourly", greek: "Ωριαία"),
  daily("Daily", greek: "Ημερήσια"),
  weekly("Weekly", greek: "Εβδομαδιαία"),
  monthly("Monthly", greek: "Μηνιαία"),
  created("Created", greek: "Δημιουργήθηκε"),
  changed("Changed", greek: "Άλλαξε"),
  deleted("Deleted", greek: "Διαγράφηκε"),
  moved("Moved", greek: "Μετακινήθηκε"),
  chatView("Chat view", greek: "Προβολή συνομιλίας"),
  voiceView("Voice view", greek: "Προβολή φωνής"),
  direct("Direct", greek: "Άμεσος"),
  kind("Kind", greek: "Ευγενικός"),
  formal("Formal", greek: "Επίσημος"),
  auto("Auto", greek: "Αυτόμ."),
  light("Light", greek: "Φωτεινό"),
  dark("Dark", greek: "Σκούρο"),
  inherit("Inherit", greek: "Κληρονομείται"),
  hours24("24 hours", greek: "24 ώρες"),
  days7("7 days", greek: "7 ημέρες"),
  month1("1 month", greek: "1 μήνας"),
  year1("1 year", greek: "1 έτος"),
  low("Low", greek: "Χαμηλή"),
  medium("Medium", greek: "Μέτρια"),
  high("High", greek: "Υψηλή"),
  askBeforeEveryCommand(
    "Ask before every command",
    greek: "Ερώτηση πριν από κάθε εντολή",
  ),
  autoRunWhatTheClassifier(
    "Auto: run what the classifier rates safe, ask on the rest",
    greek:
        "Αυτόματο: εκτέλεση όσων ο ταξινομητής θεωρεί ασφαλή, ερώτηση για τα υπόλοιπα",
  ),
  runEverythingWithoutAskingDangerous(
    "Run everything without asking (DANGEROUS)",
    greek: "Εκτέλεση όλων χωρίς ερώτηση (ΕΠΙΚΙΝΔΥΝΟ)",
  ),
  sequential("Sequential", greek: "Διαδοχική"),
  crossfire("Crossfire", greek: "Crossfire"),
  relay("Relay", greek: "Relay"),
  membersRunOneAfterAnother(
    "Members run one after another, in the order the message names them.",
    greek:
        "Τα μέλη εκτελούνται το ένα μετά το άλλο, με τη σειρά που τα αναφέρει το μήνυμα.",
  ),
  membersRunAtTheSame(
    "Members run at the same time, each writes their own reply, in whatever order they finish.",
    greek:
        "Τα μέλη εκτελούνται ταυτόχρονα, κάθε μέλος γράφει τη δική του απάντηση, με όποια σειρά ολοκληρώσουν.",
  ),
  membersStartAsSoonAs(
    "Members start as soon as they are named, without waiting for the room to settle.",
    greek:
        "Τα μέλη ξεκινούν μόλις αναφερθούν, χωρίς να περιμένουν να ολοκληρωθεί ο γύρος.",
  ),
  anon("Anon", greek: "Ανώνυμο"),
  myTeam("My Team", greek: "Η ομάδα μου"),
  whatWouldYouLikeToDiscuss(
    "What would you like to discuss?",
    greek: "Τι θα θέλατε να συζητήσουμε;",
  ),
  whatWouldYouLikeToDiscussAnonymously(
    "What would you like to discuss anonymously?",
    greek: "Τι θα θέλατε να συζητήσετε ανώνυμα;",
  ),
  speakToATeamOf(
    "Speak to a team of collaborating agents. Use @ to converse.",
    greek:
        "Μιλήστε με μια ομάδα πρακτόρων που συνεργάζονται. Χρησιμοποιήστε το @ για να συνομιλήσετε.",
  ),
  whatWouldYouLikeToVerify(
    "What would you like to verify?",
    greek: "Τι θα θέλατε να επαληθεύσετε;",
  ),
  private("Private", greek: "Ιδιωτικό"),
  optInDataCollection(
    "Opt-in data collection",
    greek: "Συλλογή δεδομένων με συγκατάθεση",
  ),
  optOutDataCollection("Opt-out data collection"),
  paid("Paid", greek: "Επί πληρωμή"),
  idle("Idle", greek: "Αδράνεια"),
  happy("Happy", greek: "Χαρά"),
  clearSky("Clear sky", greek: "Αίθριος"),
  partlyCloudy("Partly cloudy", greek: "Μερικώς νεφελώδης"),
  cloudy("Cloudy", greek: "Νεφελώδης"),
  fog("Fog", greek: "Ομίχλη"),
  drizzle("Drizzle", greek: "Ψιχάλες"),
  rain("Rain", greek: "Βροχή"),
  snow("Snow", greek: "Χιόνι"),
  showers("Showers", greek: "Μπόρες"),
  thunderstorm("Thunderstorm", greek: "Καταιγίδα"),
  attachments("Attachments", greek: "Συνημμένα"),
  artifacts("Artifacts", greek: "Artifacts"),
  workspace("Workspace", greek: "Χώρος εργασίας"),
  cards("Cards", greek: "Κάρτες"),
  skills("Skills", greek: "Δεξιότητες"),
  agents("Agents", greek: "Πράκτορες"),
  systemTempFolders(
    "System temp folders",
    greek: "Προσωρινοί φάκελοι συστήματος",
  ),
  tmpAndYourUsersTemp(
    "/tmp and your user's temp folder, for tools that ignore TMPDIR.",
    greek:
        "Ο /tmp και ο προσωρινός φάκελος του χρήστη σας, για εργαλεία που αγνοούν το TMPDIR.",
  ),
  packageAndBuildCaches("Package and build caches"),
  cacheNpmPubCacheCargo(
    "~/.cache, ~/.npm, ~/.pub-cache, Cargo, Gradle, Xcode's DerivedData and the like.",
    greek:
        "~/.cache, ~/.npm, ~/.pub-cache, Cargo, Gradle, το DerivedData του Xcode και τα παρόμοια.",
  ),
  languageToolchains("Language toolchains", greek: "Εργαλειοθήκες γλωσσών"),
  whereUvKeepsThePythons(
    "Where uv keeps the Pythons it downloads and rustup its toolchains. Nothing on your PATH.",
    greek:
        "Όπου το uv φυλάσσει τα Python που κατεβάζει και το rustup τις εργαλειοθήκες του. Τίποτα στο PATH σας.",
  ),
  gitRepositories("Git repositories", greek: "Αποθετήρια Git"),
  theGitFolderOfA(
    "The .git folder of a repository a command works in, so a commit lands. Auto mode asks before a command changes its hooks or config.",
    greek:
        "Ο φάκελος .git ενός αποθετηρίου όπου εργάζεται μια εντολή, ώστε να καταγράφεται ένα commit. Ο αυτόματος τρόπος ρωτά πριν μια εντολή αλλάξει τα hooks ή τις ρυθμίσεις του.",
  ),
  madeByYiannisCharalambous(
    "Made by Yiannis Charalambous",
    greek: "Δημιουργία: Yiannis Charalambous",
  ),
  reminder("Reminder", greek: "Υπενθύμιση"),
  finished("Finished.", greek: "Ολοκληρώθηκε."),
  ranLateFinished(
    "Ran late. Finished.",
    greek: "Εκτελέστηκε με καθυστέρηση. Ολοκληρώθηκε.",
  ),
  ranLateSnippet(
    "Ran late.\n\n{snippet}",
    greek: "Εκτελέστηκε με καθυστέρηση.\n\n{snippet}",
  ),
  theTaskFailed("The task failed.", greek: "Η εργασία απέτυχε."),
  ranLateTheTaskFailed(
    "Ran late. The task failed.",
    greek: "Εκτελέστηκε με καθυστέρηση. Η εργασία απέτυχε.",
  ),
  theTaskWasStopped("The task was stopped.", greek: "Η εργασία διακόπηκε."),
  theChatThisTriggerRuns(
    "The chat this trigger runs in no longer exists, so it was switched off.",
    greek:
        "Η συνομιλία στην οποία εκτελείται αυτό το έναυσμα δεν υπάρχει πια, οπότε απενεργοποιήθηκε.",
  ),
  thatIsNotAFolder(
    "That is not a folder on this device.",
    greek: "Αυτό δεν είναι φάκελος σε αυτή τη συσκευή.",
  ),
  theWholeDiskCannotBe(
    "The whole disk cannot be granted.",
    greek: "Δεν μπορεί να δοθεί πρόσβαση σε ολόκληρο τον δίσκο.",
  ),
  yourHomeFolderOrOne(
    "Your home folder, or one holding it, cannot be granted.",
    greek:
        "Δεν μπορεί να δοθεί πρόσβαση στον προσωπικό σας φάκελο ή σε φάκελο που τον περιέχει.",
  ),
  thatFolderHoldsTheApps(
    "That folder holds the app's own data, so it cannot be granted.",
    greek:
        "Αυτός ο φάκελος περιέχει τα δεδομένα της εφαρμογής, οπότε δεν μπορεί να δοθεί πρόσβαση.",
  ),
  thatFolderHoldsTheProjects(
    "That folder holds the project's workspace, which is already writable.",
    greek:
        "Αυτός ο φάκελος περιέχει τον χώρο εργασίας του έργου, που είναι ήδη εγγράψιμος.",
  ),
  missingOnThisDevice(
    "Missing on this device",
    greek: "Λείπει από αυτή τη συσκευή",
  ),
  theWholeDiskSoIt(
    "The whole disk, so it grants nothing",
    greek: "Ολόκληρος ο δίσκος, οπότε δεν δίνει πρόσβαση",
  ),
  yourHomeFolderOrAbove(
    "Your home folder or above it, so it grants nothing",
    greek: "Ο προσωπικός σας φάκελος ή ανώτερος, οπότε δεν δίνει πρόσβαση",
  ),
  holdsTheAppsOwnData(
    "Holds the app's own data, so it grants nothing",
    greek: "Περιέχει τα δεδομένα της εφαρμογής, οπότε δεν δίνει πρόσβαση",
  ),
  holdsTheProjectsWorkspaceSo(
    "Holds the project's workspace, so it grants nothing",
    greek: "Περιέχει τον χώρο εργασίας του έργου, οπότε δεν δίνει πρόσβαση",
  ),
  nothingToImportYet(
    "Nothing to import yet.",
    greek: "Δεν υπάρχει ακόμη κάτι για εισαγωγή.",
  ),
  pasteTheJsonAModel(
    "Paste the JSON a model returned for the avatar.",
    greek: "Επικολλήστε το JSON που επέστρεψε ένα μοντέλο για το avatar.",
  ),
  theListIsEmpty("The list is empty.", greek: "Η λίστα είναι κενή."),
  pasteOneDefinitionObjectOr(
    "Paste one definition object, or a list of them.",
    greek: "Επικολλήστε ένα αντικείμενο ορισμού ή μια λίστα από αυτά.",
  ),
  sendTheseErrorsBackTo(
    "Send these errors back to the model that wrote it and ask for a corrected definition.",
    greek:
        "Στείλτε αυτά τα σφάλματα στο μοντέλο που το έγραψε και ζητήστε διορθωμένο ορισμό.",
  ),
  keepGeometryOnlyOneBody(
    "Keep geometry only: one body path and the eye pair. Colours and animation are applied here.",
    greek:
        "Κρατήστε μόνο τη γεωμετρία: ένα περίγραμμα σώματος και το ζεύγος ματιών. Τα χρώματα και η κίνηση εφαρμόζονται εδώ.",
  ),
  usedTheJsonInsideThe(
    "Used the JSON inside the code fence.",
    greek: "Χρησιμοποιήθηκε το JSON μέσα στο μπλοκ κώδικα.",
  ),
  ignoredTextOutsideTheJson(
    "Ignored text outside the JSON.",
    greek: "Το κείμενο έξω από το JSON αγνοήθηκε.",
  ),
  removeTrailingCommasBeforeOr(
    "Remove trailing commas before } or ].",
    greek: "Αφαιρέστε τα κόμματα πριν από } ή ].",
  ),
  useDoubleQuotesForKeys(
    "Use double quotes for keys and strings.",
    greek: "Χρησιμοποιήστε διπλά εισαγωγικά για κλειδιά και κείμενα.",
  ),
  removeCommentsJsonDoesNot(
    "Remove comments — JSON does not allow them.",
    greek: "Αφαιρέστε τα σχόλια — το JSON δεν τα επιτρέπει.",
  ),
  theReplyLooksCutOff(
    "The reply looks cut off; ask the model for the complete definition.",
    greek:
        "Η απάντηση φαίνεται κομμένη· ζητήστε από το μοντέλο τον πλήρη ορισμό.",
  ),
  pasteTheModelsReplyExactly(
    "Paste the model's reply exactly as returned.",
    greek: "Επικολλήστε την απάντηση του μοντέλου ακριβώς όπως επιστράφηκε.",
  ),
  untitled("(untitled)", greek: "(χωρίς τίτλο)"),
  theModelProviderIdId(
    "The {model} provider (id: '{id}') is not found. Please pick another model.",
    greek:
        "Ο πάροχος «{model}» (αναγνωριστικό: «{id}») δεν βρέθηκε. Επιλέξτε άλλο μοντέλο.",
  ),
  statusObjective("{status}: {objective}", greek: "{status}: {objective}"),
  white("White", greek: "Λευκό"),
  brown("Brown", greek: "Καφέ"),
  red("Red", greek: "Κόκκινο"),
  orange("Orange", greek: "Πορτοκαλί"),
  amber("Amber", greek: "Κεχριμπαρί"),
  green("Green", greek: "Πράσινο"),
  teal("Teal", greek: "Τιρκουάζ"),
  blue("Blue", greek: "Μπλε"),
  purple("Purple", greek: "Μοβ"),
  pink("Pink", greek: "Ροζ"),
  gray("Gray", greek: "Γκρι"),
  may("May", greek: "Μάιος"),
  whatANewChatIn(
    "What a new chat in this project asks.",
    greek: "Αυτό που ρωτά μια νέα συνομιλία σε αυτό το έργο.",
  ),
  thumbsUp("thumbs up", greek: "μου αρέσει"),
  thumbsDown("thumbs down", greek: "δεν μου αρέσει"),
  fire("fire", greek: "φωτιά"),
  anger("anger", greek: "θυμός"),
  sadness("sadness", greek: "λύπη"),
  thoughtful("thinking", greek: "σκέψη"),
  entoliBackup("Entoli backup", greek: "Αντίγραφο Entoli"),
  entoliChat("Entoli chat", greek: "Συνομιλία Entoli"),
  nDownloads("{n} downloads", greek: "{n} λήψεις"),
  fileManager("File Manager", greek: "Διαχείριση αρχείων"),
  filesApp("Files", greek: "Αρχεία");

  const ModelPhrase(this.english, {this.greek});

  @override
  final String english;
  @override
  final String? greek;
}
