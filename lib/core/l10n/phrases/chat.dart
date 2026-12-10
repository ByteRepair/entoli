import "package:entoli_core/model/l10n/phrase.dart";

/// What the chat page says.
enum ChatPhrase with Phrase {
  chatFailed("Chat failed", greek: "Η συνομιλία απέτυχε"),
  theTurnFailed("The turn failed.", greek: "Ο γύρος απέτυχε."),
  labelAmountLeft(
    "{label}: {amount} left",
    greek: "{label}: απομένουν {amount}",
  ),
  percentUsed("{percent}% used", greek: "Χρησιμοποιήθηκε το {percent}%"),
  usedOfMax("{used} of {max}", greek: "{used} από {max}"),
  usedOfMaxRequests(
    "{used} of {max} requests",
    greek: "{used} από {max} αιτήματα",
  ),
  usedOfMaxTokens("{used} of {max} tokens", greek: "{used} από {max} tokens"),
  resetsWhen("resets {when}", greek: "επαναφορά {when}"),
  blankPage("blank page", greek: "κενή σελίδα"),
  browserWhere("Browser · {where}", greek: "Πρόγραμμα περιήγησης · {where}"),
  browserWhereHiddenFromThe(
    "Browser · {where} · hidden from the agent",
    greek: "Πρόγραμμα περιήγησης · {where} · κρυφό από τον πράκτορα",
  ),
  watchTheAgentsBrowser(
    "Watch the agent's browser",
    greek: "Παρακολούθηση του προγράμματος περιήγησης του πράκτορα",
  ),
  nBrowserRunning(
    "{n} browser running",
    greek: "{n} πρόγραμμα περιήγησης σε λειτουργία",
  ),
  nBrowsersRunning(
    "{n} browsers running",
    greek: "{n} προγράμματα περιήγησης σε λειτουργία",
  ),
  nBackgroundTaskRunning(
    "{n} background task running",
    greek: "{n} εργασία παρασκηνίου σε εκτέλεση",
  ),
  nBackgroundTasksRunning(
    "{n} background tasks running",
    greek: "{n} εργασίες παρασκηνίου σε εκτέλεση",
  ),
  nSubAgentRunning(
    "{n} sub-agent running",
    greek: "{n} υποπράκτορας σε εκτέλεση",
  ),
  nSubAgentsRunning(
    "{n} sub-agents running",
    greek: "{n} υποπράκτορες σε εκτέλεση",
  ),
  shareGoesToAnyoneWithLink(
    "The conversation and its sub-agents always go. Anyone with the link can read all of it.",
    greek:
        "Η συνομιλία και οι υποπράκτορές της περιλαμβάνονται πάντα. Όποιος έχει τον σύνδεσμο μπορεί να τη διαβάσει ολόκληρη.",
  ),
  shareGoesToAnyoneWithFile(
    "The conversation and its sub-agents always go. Anyone with the file can read all of it.",
    greek:
        "Η συνομιλία και οι υποπράκτορές της περιλαμβάνονται πάντα. Όποιος έχει το αρχείο μπορεί να τη διαβάσει ολόκληρη.",
  ),
  measuringTheLink("Measuring the link…", greek: "Μέτρηση του συνδέσμου…"),
  tooLongToShareAs(
    "Too long to share as a link, even with no files: {size} of {max}.",
    greek:
        "Πολύ μεγάλη για κοινοποίηση με σύνδεσμο, ακόμη και χωρίς αρχεία: {size} από {max}.",
  ),
  tooLongForALink(
    "Too long for a link: what is in red is left out. Untick something to keep the rest.",
    greek:
        "Πολύ μεγάλη για σύνδεσμο: ό,τι είναι με κόκκινο αφήνεται εκτός. Αποεπιλέξτε κάτι για να κρατήσετε τα υπόλοιπα.",
  ),
  sizeOfMaxOfLink(
    "{size} of {max} of link.",
    greek: "{size} από {max} του συνδέσμου.",
  ),
  measuringTheFile("Measuring the file…", greek: "Μέτρηση του αρχείου…"),
  sizeInAll("{size} in all.", greek: "{size} συνολικά."),
  editMessage("Edit message", greek: "Επεξεργασία μηνύματος"),
  message("Message", greek: "Μήνυμα"),
  temporaryChatExpired(
    "Temporary chat expired",
    greek: "Η προσωρινή συνομιλία έληξε",
  ),
  thisTemporaryChatHasPassed(
    "This temporary chat has passed its expiry. Turn temporary chat off to keep it, or delete it now.",
    greek:
        "Αυτή η προσωρινή συνομιλία έχει λήξει. Απενεργοποιήστε την προσωρινή συνομιλία για να την κρατήσετε ή διαγράψτε την τώρα.",
  ),
  keep("Keep", greek: "Διατήρηση"),
  chatSettings("Chat settings", greek: "Ρυθμίσεις συνομιλίας"),
  typeForCommandsForAgents(
    "Type / for commands, @ for agents.",
    greek: "Πληκτρολογήστε / για εντολές, @ για πράκτορες.",
  ),
  noMessagesYet("No messages yet", greek: "Κανένα μήνυμα ακόμη"),
  chatSettingsSaved(
    "Chat settings saved.",
    greek: "Οι ρυθμίσεις συνομιλίας αποθηκεύτηκαν.",
  ),
  chatSettingsTitle("Chat Settings", greek: "Ρυθμίσεις συνομιλίας"),
  couldNotReadTheSettings(
    "Could not read the settings: {error}",
    greek: "Δεν ήταν δυνατή η ανάγνωση των ρυθμίσεων: {error}",
  ),
  chatId("Chat ID", greek: "Αναγνωριστικό συνομιλίας"),
  copiedChatId("Copied chat ID", greek: "Το αναγνωριστικό αντιγράφηκε"),
  chatWorkspace("Chat workspace", greek: "Χώρος εργασίας συνομιλίας"),
  whatFillsTheModelsWindow(
    "What fills the model's window",
    greek: "Τι γεμίζει το παράθυρο του μοντέλου",
  ),
  aLinkAnyoneCanRead(
    "A link anyone can read it from",
    greek: "Σύνδεσμος από τον οποίο μπορεί να τη διαβάσει οποιοσδήποτε",
  ),
  deleteChat("Delete Chat", greek: "Διαγραφή συνομιλίας"),
  deleteChatQuestion("Delete chat?", greek: "Διαγραφή συνομιλίας;"),
  deleteThisChatAndAll(
    "Delete this chat and all its files? This cannot be undone.",
    greek:
        "Διαγραφή αυτής της συνομιλίας και όλων των αρχείων της; Η ενέργεια δεν αναιρείται.",
  ),
  projectMemoryIsOffIn(
    "Project memory is off in this project's settings.",
    greek:
        "Η μνήμη έργου είναι απενεργοποιημένη στις ρυθμίσεις αυτού του έργου.",
  ),
  model("Model", greek: "Μοντέλο"),
  llm("LLM", greek: "LLM"),
  agent("Agent", greek: "Πράκτορας"),
  offTheAgentReadsRecalls(
    "Off, the agent reads, recalls and keeps no memories in this chat.",
    greek:
        "Όταν είναι ανενεργό, ο πράκτορας δεν διαβάζει, δεν ανακαλεί και δεν κρατά μνήμες σε αυτή τη συνομιλία.",
  ),
  temporaryChat("Temporary chat", greek: "Προσωρινή συνομιλία"),
  thisChatIsPinnedAnd(
    "This chat is pinned and cannot be temporary.",
    greek:
        "Αυτή η συνομιλία είναι καρφιτσωμένη και δεν μπορεί να είναι προσωρινή.",
  ),
  deleteAfter("Delete after", greek: "Διαγραφή μετά από"),
  nothingMeasuredYet(
    "Nothing measured yet",
    greek: "Δεν έχει μετρηθεί τίποτα ακόμη",
  ),
  theContextIsMeasuredOn(
    "The context is measured on each request. Send a message to see it.",
    greek:
        "Τα συμφραζόμενα μετριούνται σε κάθε αίτημα. Στείλτε ένα μήνυμα για να τα δείτε.",
  ),
  theTotalIsTheProviders(
    "The total is the provider's count where it reports one. The split is estimated at four characters a token.",
    greek:
        "Το σύνολο είναι η καταμέτρηση του παρόχου, όταν την αναφέρει. Η κατανομή εκτιμάται σε τέσσερις χαρακτήρες ανά token.",
  ),
  autoCompactPercent(
    "Auto-compact {percent}%",
    greek: "Αυτόματη συμπύκνωση {percent}%",
  ),
  tokens("tokens", greek: "tokens"),
  systemPrompt("System prompt", greek: "Προτροπή συστήματος"),
  toolDefinitions("Tool definitions", greek: "Ορισμοί εργαλείων"),
  profile("Profile", greek: "Προφίλ"),
  shareLinkCopied(
    "Share link copied",
    greek: "Ο σύνδεσμος κοινοποίησης αντιγράφηκε",
  ),
  exportedName("Exported {name}", greek: "Εξήχθη το {name}"),
  couldNotExportThisChat(
    "Could not export this chat: {error}",
    greek: "Δεν ήταν δυνατή η εξαγωγή της συνομιλίας: {error}",
  ),
  couldNotShareThisChat(
    "Could not share this chat: {error}",
    greek: "Δεν ήταν δυνατή η κοινοποίηση της συνομιλίας: {error}",
  ),
  theFilesChangedWhilePicking(
    "The files changed while picking them. Try again.",
    greek: "Τα αρχεία άλλαξαν κατά την επιλογή. Δοκιμάστε ξανά.",
  ),
  secretOrBuildFolder(
    "Secret or build folder",
    greek: "Φάκελος με μυστικά ή build",
  ),
  secretOrBuildFile("Secret or build file", greek: "Αρχείο με μυστικά ή build"),
  chatAttachments("Chat Attachments", greek: "Συνημμένα συνομιλίας"),
  nFileSize("{n} file, {size}", greek: "{n} αρχείο, {size}"),
  nFilesSize("{n} files, {size}", greek: "{n} αρχεία, {size}"),
  hideAttachments("Hide attachments", greek: "Απόκρυψη συνημμένων"),
  showAttachments("Show attachments", greek: "Εμφάνιση συνημμένων"),
  searchFilesToShare(
    "Search files to share",
    greek: "Αναζήτηση αρχείων προς κοινοποίηση",
  ),
  noFileMatches("No file matches", greek: "Κανένα αρχείο δεν ταιριάζει"),
  runWithoutTheSandbox(
    "Run without the sandbox?",
    greek: "Εκτέλεση χωρίς το sandbox;",
  ),
  alwaysInChat("Always in chat", greek: "Πάντα στη συνομιλία"),
  alwaysInProject("Always in project", greek: "Πάντα στο έργο"),
  theAgentWantsToUploadFiles(
    "The agent wants to upload files",
    greek: "Ο πράκτορας θέλει να ανεβάσει αρχεία",
  ),
  theAgentWantsToUploadFilesTo(
    "The agent wants to upload files to {host}",
    greek: "Ο πράκτορας θέλει να ανεβάσει αρχεία στο {host}",
  ),
  theAgentWantsToUploadAFile(
    "The agent wants to upload a file",
    greek: "Ο πράκτορας θέλει να ανεβάσει ένα αρχείο",
  ),
  theAgentWantsToUploadAFileTo(
    "The agent wants to upload a file to {host}",
    greek: "Ο πράκτορας θέλει να ανεβάσει ένα αρχείο στο {host}",
  ),
  seeThePage("See the page", greek: "Προβολή σελίδας"),
  youChooseWhatIsSent(
    "You choose what is sent. Sending a message cancels it.",
    greek: "Εσείς επιλέγετε τι θα σταλεί. Η αποστολή μηνύματος το ακυρώνει.",
  ),
  upload("Upload", greek: "Ανέβασμα"),
  chooseFile("Choose file…", greek: "Επιλογή αρχείου…"),
  chooseAgain("Choose again…", greek: "Νέα επιλογή…"),
  typedIntoThePageBy(
    "Typed into the page by the app. The agent never sees it.",
    greek:
        "Πληκτρολογείται στη σελίδα από την εφαρμογή. Ο πράκτορας δεν το βλέπει ποτέ.",
  ),
  decline("Decline", greek: "Άρνηση"),
  cut("Cut", greek: "Αποκοπή"),
  selectAll("Select all", greek: "Επιλογή όλων"),
  forward("Forward", greek: "Επόμενη"),
  reload("Reload", greek: "Επαναφόρτωση"),
  closed("Closed", greek: "Κλειστό"),
  openInAWindow("Open in a window", greek: "Άνοιγμα σε παράθυρο"),
  hideFromAgent("Hide from agent", greek: "Απόκρυψη από τον πράκτορα"),
  giveBackToAgent("Give back to agent", greek: "Επιστροφή στον πράκτορα"),
  quitTheBrowser(
    "Quit the browser",
    greek: "Έξοδος από το πρόγραμμα περιήγησης",
  ),
  reasonTheAgentCanDo(
    "{reason}. The agent can do nothing in the browser until you give it back.",
    greek:
        "{reason}. Ο πράκτορας δεν μπορεί να κάνει τίποτα στο πρόγραμμα περιήγησης μέχρι να του το επιστρέψετε.",
  ),
  hiddenFromTheAgent("Hidden from the agent", greek: "Κρυφό από τον πράκτορα"),
  theBrowserHasClosed(
    "The browser has closed.",
    greek: "Το πρόγραμμα περιήγησης έκλεισε.",
  ),
  messageSentence("Message...", greek: "Μήνυμα..."),
  attachOrInsert("Attach or insert", greek: "Επισύναψη ή εισαγωγή"),
  voiceMode("Voice mode", greek: "Λειτουργία φωνής"),
  sendAfterThisTurnAlt(
    "Send after this turn (Alt+Enter)",
    greek: "Αποστολή μετά από αυτόν τον γύρο (Alt+Enter)",
  ),
  copiedWorkingDirectory(
    "Copied working directory",
    greek: "Ο κατάλογος εργασίας αντιγράφηκε",
  ),
  removeQuote("Remove quote", greek: "Αφαίρεση παράθεσης"),
  image("Image", greek: "Εικόνα"),
  camera("Camera", greek: "Κάμερα"),
  newGoal("New Goal", greek: "Νέος στόχος"),
  shellCommand("Shell command", greek: "Εντολή shell"),
  run("Run", greek: "Εκτέλεση"),
  sendNowReadAtIts(
    "Send now, read at its next step",
    greek: "Άμεση αποστολή, ανάγνωση στο επόμενο βήμα",
  ),
  compact("Compact", greek: "Συμπύκνωση"),
  setGoal("Set goal", greek: "Ορισμός στόχου"),
  resumeGoal("Resume goal", greek: "Συνέχιση στόχου"),
  pauseGoal("Pause goal", greek: "Παύση στόχου"),
  clearGoal("Clear goal", greek: "Διαγραφή στόχου"),
  showGoal("Show goal", greek: "Εμφάνιση στόχου"),
  pauseTheGoal("Pause the goal", greek: "Παύση του στόχου"),
  resumeTheGoal("Resume the goal", greek: "Συνέχιση του στόχου"),
  clearTheGoal("Clear the goal", greek: "Διαγραφή του στόχου"),
  couldNotEnableThisChat(
    "Could not enable this chat: {error}",
    greek: "Δεν ήταν δυνατή η ενεργοποίηση της συνομιλίας: {error}",
  ),
  thisConversationIsImportedAnd(
    "This conversation is imported, and is enabled on the device it is on.",
    greek:
        "Αυτή η συνομιλία έχει εισαχθεί και ενεργοποιείται στη συσκευή όπου βρίσκεται.",
  ),
  thisConversationIsImportedMake(
    "This conversation is imported, make sure you trust it before running it. Any previous message, thinking fragment, or file could be malicious.",
    greek:
        "Αυτή η συνομιλία έχει εισαχθεί· βεβαιωθείτε ότι την εμπιστεύεστε πριν την εκτελέσετε. Κάθε προηγούμενο μήνυμα, τμήμα σκέψης ή αρχείο μπορεί να είναι κακόβουλο.",
  ),
  enableChat("Enable Chat", greek: "Ενεργοποίηση συνομιλίας"),
  enableAndImport("Enable and Import", greek: "Ενεργοποίηση και εισαγωγή"),
  setupRequiredBeforeThisProject(
    "Setup required before this project can be used.",
    greek: "Απαιτείται ρύθμιση πριν χρησιμοποιηθεί αυτό το έργο.",
  ),
  deviceOffline("{device} · offline", greek: "{device} · εκτός σύνδεσης"),
  questionNOfTotal("Question {n} of {total}", greek: "Ερώτηση {n} από {total}"),
  somethingElseTypeYourOwn(
    "Something else — type your own answer",
    greek: "Κάτι άλλο — γράψτε τη δική σας απάντηση",
  ),
  unfinishedTurnFromAge(
    "Unfinished turn from {age}",
    greek: "Ημιτελής γύρος, {age}",
  ),
  atTheNextStep("at the next step", greek: "στο επόμενο βήμα"),
  sendAfterThisTurnInstead(
    "Send after this turn instead",
    greek: "Αποστολή μετά από αυτόν τον γύρο",
  ),
  takeBack("Take back", greek: "Ανάκληση"),
  hideTheTasks("Hide the tasks", greek: "Απόκρυψη εργασιών"),
  showTheTasks("Show the tasks", greek: "Εμφάνιση εργασιών"),
  offlineShowingWhatThisDevice(
    "Offline — showing what this device last had",
    greek:
        "Εκτός σύνδεσης — εμφανίζονται τα τελευταία δεδομένα αυτής της συσκευής",
  ),
  deviceIsOffline(
    "{device} is offline",
    greek: "Η συσκευή {device} είναι εκτός σύνδεσης",
  ),
  onDevice("On {device}", greek: "Στη συσκευή {device}"),
  deviceIsOfflineTheseSettings(
    "{device} is offline. These settings can be changed once it is back.",
    greek:
        "Η συσκευή {device} είναι εκτός σύνδεσης. Οι ρυθμίσεις αυτές μπορούν να αλλάξουν όταν επανέλθει.",
  ),
  thisProjectLivesOnDevice(
    "This project lives on {device}.",
    greek: "Αυτό το έργο βρίσκεται στη συσκευή {device}.",
  ),
  thisChatLivesOnDevice(
    "This chat lives on {device}.",
    greek: "Αυτή η συνομιλία βρίσκεται στη συσκευή {device}.",
  ),
  renameChat("Rename chat", greek: "Μετονομασία συνομιλίας"),
  chatTitle("Chat title", greek: "Τίτλος συνομιλίας"),
  deleteTitleThisCannotBe(
    "Delete \"{title}\"? This cannot be undone.",
    greek: "Διαγραφή της «{title}»; Η ενέργεια δεν αναιρείται.",
  ),
  couldNotOpenTheArtifact(
    "Could not open the artifact — the device it was made on is away, or it is no longer there.",
    greek:
        "Δεν ήταν δυνατό το άνοιγμα του artifact — η συσκευή όπου δημιουργήθηκε είναι μακριά ή δεν υπάρχει πια.",
  ),
  copyLink("Copy link", greek: "Αντιγραφή συνδέσμου"),
  copiedLink("Copied link", greek: "Ο σύνδεσμος αντιγράφηκε"),
  openInBrowser("Open in browser", greek: "Άνοιγμα στο πρόγραμμα περιήγησης"),
  failedToOpenTheArtifact(
    "Failed to open the artifact: {error}",
    greek: "Αποτυχία ανοίγματος του artifact: {error}",
  ),
  sharedWorkspace("Shared workspace", greek: "Κοινός χώρος εργασίας"),
  shareNFileTo("Share {n} File To", greek: "Κοινοποίηση {n} αρχείου σε"),
  shareNFilesTo("Share {n} Files To", greek: "Κοινοποίηση {n} αρχείων σε"),
  couldNotSaveError(
    "Could not save: {error}",
    greek: "Δεν ήταν δυνατή η αποθήκευση: {error}",
  ),
  savedNameToTitle(
    "Saved {name} to {title}",
    greek: "Το {name} αποθηκεύτηκε σε {title}",
  ),
  savedNFilesToTitle(
    "Saved {n} files to {title}",
    greek: "{n} αρχεία αποθηκεύτηκαν σε {title}",
  ),
  anImportedChatRunsNothing(
    "An imported chat runs nothing until it is enabled.",
    greek: "Μια εισαγμένη συνομιλία δεν εκτελεί τίποτα μέχρι να ενεργοποιηθεί.",
  ),
  voiceModeNeedsTwoModels(
    "Voice mode needs two models",
    greek: "Η φωνητική λειτουργία χρειάζεται δύο μοντέλα",
  ),
  oneToHearYouAnd(
    "One to hear you and one to answer, downloaded to this device. Settings has the list.",
    greek:
        "Ένα για να σας ακούει και ένα για να απαντά, κατεβασμένα σε αυτή τη συσκευή. Η λίστα βρίσκεται στις Ρυθμίσεις.",
  ),
  openSettings("Open settings", greek: "Άνοιγμα ρυθμίσεων"),
  voice("Voice", greek: "Φωνή"),
  talk("Talk", greek: "Ομιλία"),
  holdToTalk("Hold to talk", greek: "Κρατήστε πατημένο για ομιλία"),
  stopTheReply("Stop the reply", greek: "Διακοπή της απάντησης"),
  backToTyping("Back to typing", greek: "Επιστροφή στην πληκτρολόγηση"),
  ready("Ready", greek: "Έτοιμο"),
  paused("Paused", greek: "Σε παύση"),
  starting("Starting", greek: "Εκκίνηση"),
  listening("Listening", greek: "Ακρόαση"),
  speaking("Speaking", greek: "Ομιλία"),
  failed("Failed", greek: "Απέτυχε"),
  openTheMicrophone("Open the microphone", greek: "Άνοιγμα μικροφώνου"),
  shutTheMicrophone("Shut the microphone", greek: "Κλείσιμο μικροφώνου"),
  listen("Listen", greek: "Ακρόαση"),
  mute("Mute", greek: "Σίγαση"),
  noSpeechModelIsPicked(
    "No speech model is picked.",
    greek: "Δεν έχει επιλεγεί μοντέλο ομιλίας.",
  ),
  pickARecognitionModelAnd(
    "Pick a recognition model and a speech model in Settings first.",
    greek:
        "Επιλέξτε πρώτα μοντέλο αναγνώρισης και μοντέλο ομιλίας στις Ρυθμίσεις.",
  ),
  theMessageDidNotReach(
    "The message did not reach the other device.",
    greek: "Το μήνυμα δεν έφτασε στην άλλη συσκευή.",
  ),
  whereItsCardsWereMoved(
    "Where its cards were moved to",
    greek: "Πού μετακινήθηκαν οι κάρτες της",
  ),
  couldNotReadThisChat(
    "Could not read this chat: {error}",
    greek: "Δεν ήταν δυνατή η ανάγνωση της συνομιλίας: {error}",
  );

  const ChatPhrase(this.english, {this.greek});

  @override
  final String english;
  @override
  final String? greek;
}
