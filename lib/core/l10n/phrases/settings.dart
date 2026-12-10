import "package:entoli_core/model/l10n/phrase.dart";

/// What Settings says.
enum SettingsPhrase with Phrase {
  about("About", greek: "Σχετικά"),
  versionVersion("Version {version}", greek: "Έκδοση {version}"),
  sourceOnGitHub("Source on GitHub", greek: "Πηγαίος κώδικας στο GitHub"),
  privacyPolicy("Privacy policy", greek: "Πολιτική απορρήτου"),
  openSourceLibraries(
    "Open source libraries",
    greek: "Βιβλιοθήκες ανοικτού κώδικα",
  ),
  everythingEntoliIsBuiltOn(
    "Everything Entoli is built on, and its licence.",
    greek: "Ό,τι χρησιμοποιεί το Entoli και η άδειά του.",
  ),
  keyboardShortcuts("Keyboard shortcuts", greek: "Συντομεύσεις πληκτρολογίου"),
  titleIsAnAdvancedSetting(
    "{title} is an advanced setting. It is back to its default and hidden; "
    "Settings > General > Advanced Settings shows it.",
    greek:
        "Η ρύθμιση «{title}» είναι προηγμένη. Επανήλθε στην προεπιλογή και "
        "κρύφτηκε· εμφανίζεται από τις Ρυθμίσεις > Γενικά > Προηγμένες "
        "ρυθμίσεις.",
  ),
  savedName("Saved {name}.", greek: "Αποθηκεύτηκε το «{name}»."),
  removeNameQuestion("Remove {name}?", greek: "Αφαίρεση του «{name}»;"),
  theAgentIsDeletedA(
    "The agent is deleted. A bundled agent of the same name, if there is "
    "one, is back the next time the library loads.",
    greek:
        "Ο πράκτορας διαγράφεται. Ένας ενσωματωμένος πράκτορας με το ίδιο "
        "όνομα, αν υπάρχει, επανέρχεται την επόμενη φορά που θα φορτωθεί η "
        "βιβλιοθήκη.",
  ),
  removedName("Removed {name}.", greek: "Αφαιρέθηκε το «{name}»."),
  importedName("Imported {name}.", greek: "Εισήχθη το «{name}»."),
  replace("Replace", greek: "Αντικατάσταση"),
  agentsOfProject(
    "System prompts a message can address as @name in this project. Shown "
    "read-only: the entries are this project's, the default project's, or "
    "the app's own.",
    greek:
        "Προτροπές συστήματος που ένα μήνυμα μπορεί να απευθύνει ως @όνομα "
        "σε αυτό το έργο. Εμφανίζονται μόνο για ανάγνωση: οι καταχωρίσεις "
        "ανήκουν σε αυτό το έργο, στο προεπιλεγμένο έργο ή στην ίδια την "
        "εφαρμογή.",
  ),
  agentsNoneInstalled(
    "System prompts a message can address as @name. None are installed yet.",
    greek:
        "Προτροπές συστήματος που ένα μήνυμα μπορεί να απευθύνει ως @όνομα. "
        "Δεν έχει εγκατασταθεί καμία ακόμη.",
  ),
  agentsDescription(
    "System prompts a message can address as @name. The bundled ones ship "
    "with the app; the rest are yours.",
    greek:
        "Προτροπές συστήματος που ένα μήνυμα μπορεί να απευθύνει ως @όνομα. "
        "Οι ενσωματωμένες συνοδεύουν την εφαρμογή· οι υπόλοιπες είναι δικές "
        "σας.",
  ),
  somethingInTheAgentsDirectory(
    "Something in the agents directory is not loadable — a .md file with no "
    "body in it.",
    greek:
        "Κάτι στον κατάλογο των πρακτόρων δεν φορτώνεται: ένα αρχείο .md "
        "χωρίς περιεχόμενο.",
  ),
  addAgent("Add agent", greek: "Προσθήκη πράκτορα"),
  importAgent("Import agent", greek: "Εισαγωγή πράκτορα"),
  viewBotAvatars("View Bot Avatars", greek: "Προβολή Bot Avatar"),
  thePictureIsSavedAs(
    "The picture is saved as a .png — pick a PNG image.",
    greek: "Η εικόνα αποθηκεύεται ως .png. Επιλέξτε εικόνα PNG.",
  ),
  aNameIsRequired("A name is required.", greek: "Απαιτείται όνομα."),
  thatNameCannotBeA(
    "That name cannot be a file name.",
    greek: "Αυτό το όνομα δεν μπορεί να είναι όνομα αρχείου.",
  ),
  anAgentWithThatName(
    "An agent with that name already exists.",
    greek: "Υπάρχει ήδη πράκτορας με αυτό το όνομα.",
  ),
  writeTheSystemPromptFirst(
    "Write the system prompt first.",
    greek: "Γράψτε πρώτα την προτροπή συστήματος.",
  ),
  descriptionNotSwitchedOnOn(
    "{description} Not switched on on this device.",
    greek: "{description} Δεν είναι ενεργοποιημένο σε αυτή τη συσκευή.",
  ),
  changeTheProfilePicture(
    "Change the profile picture",
    greek: "Αλλαγή εικόνας προφίλ",
  ),
  uploadPhoto("Upload photo", greek: "Μεταφόρτωση φωτογραφίας"),
  editBotAvatar("Edit Bot Avatar", greek: "Επεξεργασία Bot Avatar"),
  useBotAvatar("Use Bot Avatar", greek: "Χρήση Bot Avatar"),
  noPictureTapTheCircle(
    "No picture. Tap the circle to upload a photo or choose a Bot Avatar, "
    "shown beside the agent's name in the list and in chat.",
    greek:
        "Καμία εικόνα. Πατήστε τον κύκλο για να μεταφορτώσετε φωτογραφία ή "
        "να επιλέξετε Bot Avatar, που εμφανίζεται δίπλα στο όνομα του "
        "πράκτορα στη λίστα και στη συνομιλία.",
  ),
  theAgentsPicture("The agent's picture.", greek: "Η εικόνα του πράκτορα."),
  theAgentsBotAvatarName(
    "The agent's Bot Avatar, {name}.",
    greek: "Το Bot Avatar του πράκτορα, «{name}».",
  ),
  thePictureIsRemovedOn(
    "The picture is removed on save.",
    greek: "Η εικόνα αφαιρείται με την αποθήκευση.",
  ),
  aNewPictureIsSet(
    "A new picture is set on save.",
    greek: "Νέα εικόνα ορίζεται με την αποθήκευση.",
  ),
  nameIsSetAsThe(
    "{name} is set as the Bot Avatar on save.",
    greek: "Το «{name}» ορίζεται ως Bot Avatar με την αποθήκευση.",
  ),
  throwAwayTheEditsTo(
    "Throw away the edits to this agent?",
    greek: "Απόρριψη των αλλαγών σε αυτόν τον πράκτορα;",
  ),
  editName("Edit {name}", greek: "Επεξεργασία του «{name}»"),
  whatNameWillAddressThis(
    "What @name will address this agent",
    greek: "Το @όνομα με το οποίο θα απευθύνεστε σε αυτόν τον πράκτορα",
  ),
  shownInTheAgentMenu(
    "Shown in the @agent menu",
    greek: "Εμφανίζεται στο μενού @πράκτορα",
  ),
  theSystemPromptTheAgent(
    "The system prompt the agent runs under.",
    greek: "Η προτροπή συστήματος με την οποία τρέχει ο πράκτορας.",
  ),
  tools("Tools", greek: "Εργαλεία"),
  whatThisAgentCanUse(
    "What this agent can use when it runs as a sub-agent or a team member. A "
    "tool this device cannot run stays off whatever is set here.",
    greek:
        "Τι μπορεί να χρησιμοποιεί αυτός ο πράκτορας όταν τρέχει ως "
        "υποπράκτορας ή μέλος ομάδας. Ένα εργαλείο που η συσκευή δεν μπορεί "
        "να εκτελέσει μένει ανενεργό, ό,τι κι αν οριστεί εδώ.",
  ),
  whatOfTheDeviceThis(
    "What of the device this agent may reach. An integration reaches nothing "
    "on a device where it is not switched on under Settings > Integrations.",
    greek:
        "Σε τι μπορεί να έχει πρόσβαση αυτός ο πράκτορας στη συσκευή. Μια "
        "ενσωμάτωση δεν φτάνει σε τίποτα σε συσκευή όπου δεν είναι "
        "ενεργοποιημένη από τις Ρυθμίσεις > Ενσωματώσεις.",
  ),
  agentBrowser("Agent browser", greek: "Πρόγραμμα περιήγησης του πράκτορα"),
  aBrowserWindowTheAgent(
    "A browser window the agent opens pages in, clicks and types into, for "
    "pages that need JavaScript or a login. It runs with a profile of its "
    "own, so what it logs into stays logged in and your own browser's "
    "profile is never touched.",
    greek:
        "Ένα παράθυρο περιήγησης όπου ο πράκτορας ανοίγει σελίδες, κάνει "
        "κλικ και πληκτρολογεί, για σελίδες που χρειάζονται JavaScript ή "
        "σύνδεση. Τρέχει με δικό του προφίλ, οπότε οι συνδέσεις του "
        "παραμένουν και το προφίλ του δικού σας προγράμματος περιήγησης δεν "
        "αγγίζεται ποτέ.",
  ),
  letTheAgentUseA(
    "Let the agent use a browser",
    greek: "Να χρησιμοποιεί ο πράκτορας πρόγραμμα περιήγησης",
  ),
  aWebViewKeptOffScreen(
    "A WebView kept off screen. The chat's browser card shows its page.",
    greek:
        "Ένα WebView εκτός οθόνης. Η κάρτα προγράμματος περιήγησης της "
        "συνομιλίας δείχνει τη σελίδα του.",
  ),
  showTheBrowserWindow(
    "Show the browser window",
    greek: "Εμφάνιση του παραθύρου περιήγησης",
  ),
  offItRunsHiddenThe(
    "Off, it runs hidden. The agent can still open a window when it needs "
    "you to finish a check.",
    greek:
        "Όταν είναι ανενεργό, τρέχει κρυφά. Ο πράκτορας μπορεί και πάλι να "
        "ανοίξει παράθυρο όταν χρειάζεται να ολοκληρώσετε έναν έλεγχο.",
  ),
  beforeTheAgentActs(
    "Before the agent acts",
    greek: "Πριν ενεργήσει ο πράκτορας",
  ),
  openingAPageClickingTyping(
    "Opening a page, clicking, typing and dragging. A site you have denied "
    "in a permission rule stays denied.",
    greek:
        "Άνοιγμα σελίδας, κλικ, πληκτρολόγηση και μεταφορά. Ένας ιστότοπος "
        "που έχετε απορρίψει με κανόνα άδειας παραμένει απορριμμένος.",
  ),
  fileUploads("File uploads", greek: "Μεταφορτώσεις αρχείων"),
  whoPicksAFileThe(
    "Who picks a file the agent uploads to a page. Apart from the setting "
    "above: take uploads from the agent and leave it the rest.",
    greek:
        "Ποιος επιλέγει ένα αρχείο που ο πράκτορας μεταφορτώνει σε μια "
        "σελίδα. Ξεχωριστά από την παραπάνω ρύθμιση: αναλαμβάνετε τις "
        "μεταφορτώσεις και αφήνετε στον πράκτορα τα υπόλοιπα.",
  ),
  dontAsk("Don't ask", greek: "Χωρίς ερώτηση"),
  letTheClassifierDecide(
    "Let the classifier decide",
    greek: "Απόφαση από τον ταξινομητή",
  ),
  askEveryTime("Ask every time", greek: "Ερώτηση κάθε φορά"),
  iChooseTheFile("I choose the file", greek: "Επιλέγω εγώ το αρχείο"),
  browserData("Browser data", greek: "Δεδομένα προγράμματος περιήγησης"),
  theCookiesLoginsAndHistory(
    "The cookies, logins and history of the browser's own profile, whichever "
    "browser is picked.",
    greek:
        "Τα cookies, οι συνδέσεις και το ιστορικό του προφίλ του "
        "προγράμματος περιήγησης, όποιο κι αν έχει επιλεγεί.",
  ),
  embeddedBrowser(
    "Embedded browser",
    greek: "Ενσωματωμένο πρόγραμμα περιήγησης",
  ),
  heliumAChromiumBrowserThat(
    "Helium, a Chromium browser that ships with uBlock Origin: the pages the "
    "agent opens come without ads or trackers, and with fewer scripts that "
    "try to talk it into something. Downloaded from Helium's GitHub releases.",
    greek:
        "Το Helium, ένα πρόγραμμα περιήγησης Chromium που περιλαμβάνει το "
        "uBlock Origin: οι σελίδες που ανοίγει ο πράκτορας έρχονται χωρίς "
        "διαφημίσεις ή ιχνηλάτες και με λιγότερα σενάρια που προσπαθούν να "
        "τον παραπείσουν. Λήψη από τις εκδόσεις του Helium στο GitHub.",
  ),
  deleteBrowserData(
    "Delete browser data?",
    greek: "Διαγραφή δεδομένων προγράμματος περιήγησης;",
  ),
  theBrowserQuitsAndIts(
    "The browser quits, and its cookies, logins, history and site data are "
    "deleted. Every site the agent signed into is signed out.",
    greek:
        "Το πρόγραμμα περιήγησης κλείνει και διαγράφονται τα cookies, οι "
        "συνδέσεις, το ιστορικό και τα δεδομένα ιστότοπων. Γίνεται "
        "αποσύνδεση από κάθε ιστότοπο στον οποίο είχε συνδεθεί ο πράκτορας.",
  ),
  browserDataDeleted(
    "Browser data deleted.",
    greek: "Τα δεδομένα προγράμματος περιήγησης διαγράφηκαν.",
  ),
  couldNotDeleteBrowserData(
    "Could not delete browser data: {error}",
    greek: "Αδυναμία διαγραφής δεδομένων προγράμματος περιήγησης: {error}",
  ),
  startingItToCheckIt(
    "Starting it to check it can be driven…",
    greek: "Εκκίνηση για έλεγχο ότι μπορεί να χειριστεί…",
  ),
  offTheAgentHasNo(
    "Off: the agent has no browser tools.",
    greek: "Ανενεργό: ο πράκτορας δεν έχει εργαλεία περιήγησης.",
  ),
  onlyChromiumFamilyBrowsersCan(
    "Only Chromium-family browsers can be driven.",
    greek:
        "Μόνο προγράμματα περιήγησης της οικογένειας Chromium μπορούν να "
        "χειριστούν.",
  ),
  embeddedHeliumInstalled(
    "Embedded (Helium {installed})",
    greek: "Ενσωματωμένο (Helium {installed})",
  ),
  chooseABrowser(
    "Choose a browser…",
    greek: "Επιλογή προγράμματος περιήγησης…",
  ),
  useThisBrowser(
    "Use this browser",
    greek: "Χρήση αυτού του προγράμματος περιήγησης",
  ),
  browserProcess("Browser process", greek: "Διεργασία προγράμματος περιήγησης"),
  runningItQuitsByItself(
    "Running. It quits by itself after ten idle minutes.",
    greek: "Σε λειτουργία. Κλείνει μόνο του μετά από δέκα λεπτά αδράνειας.",
  ),
  notRunningItStartsWhen(
    "Not running. It starts when the agent opens a page.",
    greek: "Δεν λειτουργεί. Ξεκινά όταν ο πράκτορας ανοίξει μια σελίδα.",
  ),
  notRunning("Not running.", greek: "Δεν λειτουργεί."),
  quit("Quit", greek: "Έξοδος"),
  helium("Helium", greek: "Helium"),
  notDownloaded("Not downloaded", greek: "Δεν έχει γίνει λήψη"),
  deleteHelium("Delete Helium?", greek: "Διαγραφή του Helium;"),
  theAgentHasNoEmbedded(
    "The agent has no embedded browser until it is downloaded again.",
    greek:
        "Ο πράκτορας δεν έχει ενσωματωμένο πρόγραμμα περιήγησης μέχρι να "
        "γίνει ξανά λήψη του.",
  ),
  esbmcBinary("ESBMC binary", greek: "Εκτελέσιμο ESBMC"),
  byteRepair("Byte Repair", greek: "Byte Repair"),
  installsEsbmcAndSupportingTooling(
    "Installs ESBMC and supporting tooling for formal verification of C "
    "code. Runs through the configured terminal environment, so it needs one "
    "with a package manager.",
    greek:
        "Εγκαθιστά το ESBMC και τα βοηθητικά εργαλεία για τυπική επαλήθευση "
        "κώδικα C. Εκτελείται μέσω του ρυθμισμένου περιβάλλοντος τερματικού, "
        "οπότε χρειάζεται ένα με διαχειριστή πακέτων.",
  ),
  runSetup("Run Setup", greek: "Εκτέλεση εγκατάστασης"),
  importEsbmc("Import ESBMC", greek: "Εισαγωγή ESBMC"),
  deleteByteRepairData(
    "Delete Byte Repair Data",
    greek: "Διαγραφή δεδομένων Byte Repair",
  ),
  deleteByteRepairEnvironment(
    "Delete Byte Repair environment?",
    greek: "Διαγραφή του περιβάλλοντος Byte Repair;",
  ),
  checking("Checking…", greek: "Έλεγχος…"),
  notInstalled("Not installed", greek: "Δεν είναι εγκατεστημένο"),
  byteRepairDoesNotWork(
    "Byte Repair does not work on this platform: there is nowhere to install "
    "the tools it sets up.",
    greek:
        "Το Byte Repair δεν λειτουργεί σε αυτή την πλατφόρμα: δεν υπάρχει "
        "μέρος για να εγκατασταθούν τα εργαλεία του.",
  ),
  byteRepairNeedsALinux(
    "Byte Repair needs a Linux to run in, and this device has none "
    "installed. Please install one from the Terminal settings.",
    greek:
        "Το Byte Repair χρειάζεται ένα Linux για να τρέξει και αυτή η "
        "συσκευή δεν έχει εγκατεστημένο. Εγκαταστήστε ένα από τις ρυθμίσεις "
        "του Τερματικού.",
  ),
  onThisMacRunSetup(
    "On this Mac, Run Setup uses Homebrew to install whichever of make, "
    "GitHub CLI, Python and ESBMC are missing. They are installed into the "
    "system, not the app, so deleting the Byte Repair data leaves them "
    "installed.",
    greek:
        "Σε αυτό το Mac, η εκτέλεση της εγκατάστασης χρησιμοποιεί το "
        "Homebrew για να εγκαταστήσει όσα από τα make, GitHub CLI, Python "
        "και ESBMC λείπουν. Εγκαθίστανται στο σύστημα και όχι στην εφαρμογή, "
        "οπότε η διαγραφή των δεδομένων του Byte Repair τα αφήνει "
        "εγκατεστημένα.",
  ),
  homebrewIsNotInstalledPaste(
    "Homebrew is not installed. Paste this into a terminal and run it, then "
    "press Run Setup:",
    greek:
        "Το Homebrew δεν είναι εγκατεστημένο. Επικολλήστε αυτό σε ένα "
        "τερματικό και εκτελέστε το, και μετά πατήστε «Εκτέλεση "
        "εγκατάστασης»:",
  ),
  copyInstallLinkForName(
    "Copy install link for {name}",
    greek: "Αντιγραφή συνδέσμου εγκατάστασης για το «{name}»",
  ),
  exportName("Export {name}", greek: "Εξαγωγή του «{name}»"),
  nameIsTooBigFor(
    "{name} is too big for a link. Export it as a file instead.",
    greek:
        "Το «{name}» είναι πολύ μεγάλο για σύνδεσμο. Εξαγάγετέ το ως αρχείο.",
  ),
  copiedAnInstallLinkFor(
    "Copied an install link for {name}.",
    greek: "Αντιγράφηκε σύνδεσμος εγκατάστασης για το «{name}».",
  ),
  removeName("Remove {name}", greek: "Αφαίρεση του «{name}»"),
  bundled("Bundled", greek: "Ενσωματωμένο"),
  inherited("Inherited", greek: "Κληρονομημένο"),
  thatFileCannotBeImportedThere(
    "That file cannot be imported: there is no prompt in it.",
    greek: "Αυτό το αρχείο δεν μπορεί να εισαχθεί: δεν περιέχει προτροπή.",
  ),
  thatFileCannotBeImportedIts(
    "That file cannot be imported: its name cannot be a file name.",
    greek:
        "Αυτό το αρχείο δεν μπορεί να εισαχθεί: το όνομά του δεν μπορεί να "
        "είναι όνομα αρχείου.",
  ),
  appearance("Appearance", greek: "Εμφάνιση"),
  howTheAppLooks("How the app looks.", greek: "Πώς φαίνεται η εφαρμογή."),
  theme("Theme", greek: "Θέμα"),
  appLanguage("App Language", greek: "Γλώσσα εφαρμογής"),
  showCommandChipsInStart(
    "Show command chips in start page",
    greek: "Εμφάνιση chip εντολών στην αρχική σελίδα",
  ),
  namesTheCommandsAndAgents(
    "Names the commands and agents a new chat can start with, under its "
    "question. Off, typing / or @ in the composer is what shows them.",
    greek:
        "Δείχνει τις εντολές και τους πράκτορες με τους οποίους μπορεί να "
        "ξεκινήσει μια νέα συνομιλία, κάτω από την ερώτησή της. Όταν είναι "
        "ανενεργό, εμφανίζονται πληκτρολογώντας / ή @ στο πεδίο σύνταξης.",
  ),
  omada("Omada", greek: "Omada"),
  teamChatsSeveralNamedAgents(
    "Team chats: several named agents take part in a project's replies, "
    "alongside the main one.",
    greek:
        "Ομαδικές συνομιλίες: αρκετοί επώνυμοι πράκτορες συμμετέχουν στις "
        "απαντήσεις ενός έργου, μαζί με τον κύριο.",
  ),
  onByDefaultForNew(
    "On by default for new projects",
    greek: "Ενεργό από προεπιλογή για νέα έργα",
  ),
  theNewProjectDialogStarts(
    "The new-project dialog starts with team chats switched on. Existing "
    "projects are untouched.",
    greek:
        "Το παράθυρο νέου έργου ξεκινά με ενεργές τις ομαδικές συνομιλίες. "
        "Τα υπάρχοντα έργα δεν αλλάζουν.",
  ),
  defaultRoundOrder("Default round order", greek: "Προεπιλεγμένη σειρά γύρου"),
  maxGenerationsPerRound(
    "Max generations per round",
    greek: "Μέγιστες γενιές ανά γύρο",
  ),
  howManyWavesOfAgent(
    "How many waves of agent-to-agent work one round may run before it stops "
    "for you — your message starts the round, and a member handing off to "
    "another starts the next wave. A project can set its own.",
    greek:
        "Πόσα κύματα εργασίας μεταξύ πρακτόρων μπορεί να τρέξει ένας γύρος "
        "πριν σταματήσει για εσάς. Το μήνυμά σας ξεκινά τον γύρο και ένα "
        "μέλος που παραδίδει σε άλλο ξεκινά το επόμενο κύμα. Ένα έργο μπορεί "
        "να ορίσει δικό του.",
  ),
  chatsThatAreHiddenAnd(
    "Chats that are hidden and then deleted after a delay from when their "
    "TTL was enabled. A project or an individual chat can override this.",
    greek:
        "Συνομιλίες που κρύβονται και στη συνέχεια διαγράφονται μετά από "
        "καθυστέρηση από τη στιγμή που ενεργοποιήθηκε το TTL τους. Ένα έργο "
        "ή μια μεμονωμένη συνομιλία μπορεί να το παρακάμψει.",
  ),
  environment("Environment", greek: "Περιβάλλον"),
  passedToEveryCommandThe(
    "Passed to every command the agent runs. A command already running keeps "
    "what it started with.",
    greek:
        "Περνά σε κάθε εντολή που εκτελεί ο πράκτορας. Μια εντολή που ήδη "
        "τρέχει κρατά ό,τι είχε όταν ξεκίνησε.",
  ),
  advancedSettings("Advanced Settings", greek: "Προηγμένες ρυθμίσεις"),
  settingsWhoseDefaultsSuitAlmost(
    "Settings whose defaults suit almost everyone. Hidden, one you changed "
    "is still shown until you reset it.",
    greek:
        "Ρυθμίσεις των οποίων οι προεπιλογές ταιριάζουν σχεδόν σε όλους. "
        "Όταν είναι κρυφές, μια ρύθμιση που αλλάξατε εξακολουθεί να "
        "εμφανίζεται μέχρι να την επαναφέρετε.",
  ),
  show("Show", greek: "Εμφάνιση"),
  checkedWhenTheAppStarts(
    "Checked when the app starts: if the latest release is newer than this "
    "build, that one is downloaded and put in its place.",
    greek:
        "Ελέγχεται κατά την εκκίνηση της εφαρμογής: αν η τελευταία έκδοση "
        "είναι νεότερη από αυτήν, γίνεται λήψη της και αντικαθιστά την "
        "τρέχουσα.",
  ),
  automaticallyUpdate("Automatically update", greek: "Αυτόματη ενημέρωση"),
  lookForANewerRelease(
    "Look for a newer release on startup and replace this build. Linux and "
    "macOS run it on the next launch; Windows installs it when the app "
    "quits, with the installer's usual prompt.",
    greek:
        "Αναζήτηση νεότερης έκδοσης κατά την εκκίνηση και αντικατάσταση "
        "αυτής της έκδοσης. Σε Linux και macOS τρέχει στην επόμενη εκκίνηση· "
        "στα Windows εγκαθίσταται όταν κλείσει η εφαρμογή, με το συνηθισμένο "
        "μήνυμα του προγράμματος εγκατάστασης.",
  ),
  dangerZone("Danger Zone", greek: "Επικίνδυνη ζώνη"),
  deleteAllChats("Delete all chats", greek: "Διαγραφή όλων των συνομιλιών"),
  deleteAllChatsQuestion(
    "Delete all chats?",
    greek: "Διαγραφή όλων των συνομιλιών;",
  ),
  thisPermanentlyRemovesEveryChat(
    "This permanently removes every chat.",
    greek: "Αυτό αφαιρεί μόνιμα κάθε συνομιλία.",
  ),
  thereAreNoChatsTo(
    "There are no chats to delete.",
    greek: "Δεν υπάρχουν συνομιλίες για διαγραφή.",
  ),
  deleteAll("Delete all", greek: "Διαγραφή όλων"),
  thisPermanentlyRemovesNChat(
    "This permanently removes {n} chat, including their workspaces. It "
    "cannot be undone.",
    greek:
        "Αυτό αφαιρεί μόνιμα {n} συνομιλία, μαζί με τους χώρους εργασίας "
        "της. Δεν μπορεί να αναιρεθεί.",
  ),
  thisPermanentlyRemovesNChats(
    "This permanently removes {n} chats, including their workspaces. It "
    "cannot be undone.",
    greek:
        "Αυτό αφαιρεί μόνιμα {n} συνομιλίες, μαζί με τους χώρους εργασίας "
        "τους. Δεν μπορεί να αναιρεθεί.",
  ),
  titleLlm("Title LLM", greek: "LLM τίτλων"),
  namesAChatFromIts(
    "Names a chat from its first message. Off, chats stay \"New chat\" until "
    "you rename them.",
    greek:
        "Δίνει όνομα σε μια συνομιλία από το πρώτο της μήνυμα. Όταν είναι "
        "ανενεργό, οι συνομιλίες μένουν «Νέα συνομιλία» μέχρι να τις "
        "μετονομάσετε.",
  ),
  newChats("New chats", greek: "Νέες συνομιλίες"),
  howLongAModelThat(
    "How long a model that reasons thinks before it answers; longer is "
    "slower and costs more. Models that do not reason are sent nothing.",
    greek:
        "Πόση ώρα σκέφτεται ένα μοντέλο με συλλογισμό πριν απαντήσει· "
        "περισσότερη ώρα σημαίνει πιο αργά και μεγαλύτερο κόστος. Τα μοντέλα "
        "χωρίς συλλογισμό δεν λαμβάνουν τίποτα.",
  ),
  imageGeneration("Image generation", greek: "Δημιουργία εικόνων"),
  imageLlm("Image LLM", greek: "LLM εικόνων"),
  letsTheAgentMakeImages(
    "Lets the agent make images, shown in the chat. Each one is a paid "
    "request to the image model. OpenAI, Google and OpenRouter have defaults.",
    greek:
        "Επιτρέπει στον πράκτορα να δημιουργεί εικόνες, που εμφανίζονται στη "
        "συνομιλία. Καθεμία είναι επί πληρωμή αίτημα προς το μοντέλο "
        "εικόνων. Οι OpenAI, Google και OpenRouter έχουν προεπιλογές.",
  ),
  quality("Quality", greek: "Ποιότητα"),
  higherCostsMoreAndTakes(
    "Higher costs more and takes longer. Some providers may not accept a "
    "quality setting, and it may have no effect.",
    greek:
        "Η υψηλότερη κοστίζει περισσότερο και διαρκεί περισσότερο. Ορισμένοι "
        "πάροχοι μπορεί να μην δέχονται ρύθμιση ποιότητας και να μην έχει "
        "καμία επίδραση.",
  ),
  theBuiltInAgentRunning(
    "The built-in agent, running inside Entoli. It calls the model itself "
    "and runs its commands in the chat's workspace.",
    greek:
        "Ο ενσωματωμένος πράκτορας, που τρέχει μέσα στο Entoli. Καλεί ο "
        "ίδιος το μοντέλο και εκτελεί τις εντολές του στον χώρο εργασίας της "
        "συνομιλίας.",
  ),
  classifierLlm("Classifier LLM", greek: "LLM ταξινόμησης"),
  classifiesCommandsAsSafeDangerous(
    "Classifies commands as safe, dangerous, or uncertain. Off, auto mode "
    "asks for every command.",
    greek:
        "Ταξινομεί τις εντολές ως ασφαλείς, επικίνδυνες ή αβέβαιες. Όταν "
        "είναι ανενεργό, η αυτόματη λειτουργία ρωτά για κάθε εντολή.",
  ),
  runningCommands("Running commands", greek: "Εκτέλεση εντολών"),
  noClassifierModelSetAuto(
    "No classifier model set — auto mode will ask for every command.",
    greek:
        "Δεν έχει οριστεί μοντέλο ταξινόμησης: η αυτόματη λειτουργία θα ρωτά "
        "για κάθε εντολή.",
  ),
  theClassifierCanAlsoRefuse(
    "The classifier can also refuse a command outright, without asking you. "
    "Reads and writes inside the chat's workspace pass; anything past it "
    "waits for you. After several escalations in a turn, the rest of the "
    "turn asks.",
    greek:
        "Ο ταξινομητής μπορεί επίσης να αρνηθεί εντελώς μια εντολή, χωρίς να "
        "σας ρωτήσει. Οι αναγνώσεις και οι εγγραφές μέσα στον χώρο εργασίας "
        "της συνομιλίας περνούν· ό,τι ξεπερνά τον χώρο περιμένει εσάς. Μετά "
        "από αρκετές κλιμακώσεις σε έναν γύρο, ο υπόλοιπος γύρος ρωτά.",
  ),
  turns("Turns", greek: "Γύροι"),
  retryFailedTurns("Retry failed turns", greek: "Επανάληψη αποτυχημένων γύρων"),
  automaticRetry("Automatic retry", greek: "Αυτόματη επανάληψη"),
  offAFailedTurnWaits(
    "Off, a failed turn waits for you to press Continue.",
    greek:
        "Όταν είναι ανενεργό, ένας αποτυχημένος γύρος περιμένει να πατήσετε "
        "«Συνέχεια».",
  ),
  carriedOnAutomaticallyUpToNTime(
    "Carried on automatically up to {n} time when a connection drops or the "
    "provider fails.",
    greek:
        "Συνεχίζεται αυτόματα έως {n} φορά όταν διακοπεί η σύνδεση ή "
        "αποτύχει ο πάροχος.",
  ),
  carriedOnAutomaticallyUpToNTimes(
    "Carried on automatically up to {n} times when a connection drops or the "
    "provider fails.",
    greek:
        "Συνεχίζεται αυτόματα έως {n} φορές όταν διακοπεί η σύνδεση ή "
        "αποτύχει ο πάροχος.",
  ),
  totalContext("Total Context", greek: "Συνολικό πλαίσιο"),
  theMostContextAChat(
    "The most context a chat grows to before it compacts, in tokens",
    greek:
        "Το μέγιστο πλαίσιο στο οποίο φτάνει μια συνομιλία πριν συμπτυχθεί, "
        "σε tokens",
  ),
  autoCompact("Auto-compact", greek: "Αυτόματη σύμπτυξη"),
  summarizeLongConversations(
    "Summarize long conversations",
    greek: "Σύνοψη μεγάλων συνομιλιών",
  ),
  compactAt("Compact at", greek: "Σύμπτυξη στο"),
  whenAChatsContextReaches(
    "When a chat's context reaches {percent}% of {total} tokens — the Total "
    "Context above — the earlier part of it is summarized for the model; the "
    "conversation you read is unchanged. /compact does it by hand.",
    greek:
        "Όταν το πλαίσιο μιας συνομιλίας φτάσει το {percent}% των {total} "
        "tokens (το Συνολικό πλαίσιο παραπάνω), το προηγούμενο μέρος του "
        "συνοψίζεται για το μοντέλο· η συνομιλία που διαβάζετε δεν αλλάζει. "
        "Η εντολή /compact το κάνει χειροκίνητα.",
  ),
  offALongChatGrows(
    "Off, a long chat grows until the provider refuses it. /compact still "
    "summarizes it by hand.",
    greek:
        "Όταν είναι ανενεργή, μια μεγάλη συνομιλία μεγαλώνει μέχρι να την "
        "αρνηθεί ο πάροχος. Η εντολή /compact τη συνοψίζει και πάλι "
        "χειροκίνητα.",
  ),
  maximumResponseLength(
    "Maximum response length",
    greek: "Μέγιστο μήκος απάντησης",
  ),
  applyAMaximumResponseLength(
    "Apply a maximum response length",
    greek: "Εφαρμογή μέγιστου μήκους απάντησης",
  ),
  tokensAtLeastMin(
    "Tokens, at least {min}",
    greek: "Tokens, τουλάχιστον {min}",
  ),
  everyReplyIsCutOff(
    "Every reply is cut off at {length} tokens, whatever the model could "
    "write. Not applied to Codex CLI, which sets its own.",
    greek:
        "Κάθε απάντηση κόβεται στα {length} tokens, όσα κι αν μπορούσε να "
        "γράψει το μοντέλο. Δεν εφαρμόζεται στο Codex CLI, που ορίζει το "
        "δικό του.",
  ),
  eachModelWritesUpTo(
    "Each model writes up to its own limit. {length} tokens is used for a "
    "model whose limit isn't known.",
    greek:
        "Κάθε μοντέλο γράφει έως το δικό του όριο. Τα {length} tokens "
        "χρησιμοποιούνται για μοντέλο με άγνωστο όριο.",
  ),
  countTokens("{count} tokens", greek: "{count} tokens"),
  tapToChange("Tap to change", greek: "Πατήστε για αλλαγή"),
  textIsNotANumber(
    "\"{text}\" is not a number.",
    greek: "Το «{text}» δεν είναι αριθμός.",
  ),
  theAgentsMdFilesAre(
    "The AGENTS.md files are read into every turn: yours, at the root of the "
    "data directory, and the project's, in its workspace: rules the user "
    "wrote down once. The rows below reach further than those two, or keep "
    "one of them out.",
    greek:
        "Τα αρχεία AGENTS.md διαβάζονται σε κάθε γύρο: το δικό σας, στη ρίζα "
        "του καταλόγου δεδομένων, και του έργου, στον χώρο εργασίας του. "
        "Είναι κανόνες που γράφει ο χρήστης μία φορά. Οι παρακάτω γραμμές "
        "φτάνουν πέρα από αυτά τα δύο ή αφήνουν ένα από αυτά έξω.",
  ),
  followFileImports(
    "Follow @file imports",
    greek: "Ακολούθηση εισαγωγών @αρχείου",
  ),
  anPathInsideAnAgents(
    "An @path inside an AGENTS.md pulls in the file it names.",
    greek: "Ένα @διαδρομή μέσα σε ένα AGENTS.md φέρνει το αρχείο που ονομάζει.",
  ),
  nestedAgentsMd("Nested AGENTS.md", greek: "Εμφωλευμένα AGENTS.md"),
  readingAFilePullsIn(
    "Reading a file pulls in the AGENTS.md of every directory above it.",
    greek:
        "Η ανάγνωση ενός αρχείου φέρνει το AGENTS.md κάθε καταλόγου πάνω από "
        "αυτό.",
  ),
  excludedFiles("Excluded files", greek: "Εξαιρούμενα αρχεία"),
  clearExclusions("Clear exclusions", greek: "Εκκαθάριση εξαιρέσεων"),
  oneGlobPerLineSpans(
    "One glob per line. ** spans directories, * and ? do not; a pattern "
    "without a / matches a file name.",
    greek:
        "Ένα μοτίβο glob ανά γραμμή. Το ** καλύπτει καταλόγους, τα * και ? "
        "όχι· ένα μοτίβο χωρίς / ταιριάζει με όνομα αρχείου.",
  ),
  autoMemory("Auto memory", greek: "Αυτόματη μνήμη"),
  aPerProjectStoreOf(
    "A per-project store of short facts the agent reads into relevant turns "
    "and writes from finished ones.",
    greek:
        "Ένας χώρος ανά έργο με σύντομα στοιχεία που ο πράκτορας διαβάζει σε "
        "σχετικούς γύρους και γράφει από ολοκληρωμένους.",
  ),
  keepMemories("Keep memories", greek: "Διατήρηση μνημών"),
  offTheAgentKeepsNo(
    "Off, the agent keeps no memories and recalls none.",
    greek:
        "Όταν είναι ανενεργό, ο πράκτορας δεν κρατά αναμνήσεις και δεν "
        "ανακαλεί καμία.",
  ),
  recallRelevantMemories(
    "Recall relevant memories",
    greek: "Ανάκληση σχετικών αναμνήσεων",
  ),
  eachTurnIsOfferedThe(
    "Each turn is offered the memories its prompt is about.",
    greek:
        "Σε κάθε γύρο προσφέρονται οι αναμνήσεις που αφορούν την προτροπή "
        "του.",
  ),
  writeMemoriesAfterATurn(
    "Write memories after a turn",
    greek: "Εγγραφή αναμνήσεων μετά από γύρο",
  ),
  aBackgroundModelKeepsThe(
    "A background model keeps the facts a finished turn leaves behind. Needs "
    "a model below.",
    greek:
        "Ένα μοντέλο παρασκηνίου κρατά τα στοιχεία που αφήνει πίσω ένας "
        "ολοκληρωμένος γύρος. Χρειάζεται μοντέλο παρακάτω.",
  ),
  memoryTools("Memory tools", greek: "Εργαλεία μνήμης"),
  theAgentCanSaveA(
    "The agent can save a memory it judges worth keeping, and search the "
    "store while a turn runs.",
    greek:
        "Ο πράκτορας μπορεί να αποθηκεύει μια ανάμνηση που κρίνει άξια "
        "διατήρησης και να αναζητά στον χώρο ενώ τρέχει ένας γύρος.",
  ),
  memoryLlm("Memory LLM", greek: "LLM μνήμης"),
  whatWritesMemoriesInThe(
    "What writes memories in the background. Off, extraction is inert and "
    "the store only ever holds what the agent or you saved.",
    greek:
        "Ό,τι γράφει αναμνήσεις στο παρασκήνιο. Όταν είναι ανενεργό, η "
        "εξαγωγή δεν κάνει τίποτα και ο χώρος κρατά μόνο ό,τι αποθήκευσαν ο "
        "πράκτορας ή εσείς.",
  ),
  permissions("Permissions", greek: "Άδειες"),
  removeRule("Remove rule", greek: "Αφαίρεση κανόνα"),
  addRule("Add rule", greek: "Προσθήκη κανόνα"),
  editRule("Edit rule", greek: "Επεξεργασία κανόνα"),
  appliesTo("Applies to", greek: "Ισχύει για"),
  beforeItRuns("Before it runs", greek: "Πριν εκτελεστεί"),
  whatItCanWriteTo("What it can write to", greek: "Πού μπορεί να γράψει"),
  separateFoldersWithCommas(
    "Separate folders with commas.",
    greek: "Χωρίστε τους φακέλους με κόμματα.",
  ),
  addAtLeastOneFolder(
    "Add at least one folder, or pick another option.",
    greek: "Προσθέστε τουλάχιστον έναν φάκελο ή επιλέξτε άλλη επιλογή.",
  ),
  shellCommandsBash("Shell commands (bash)", greek: "Εντολές κελύφους (bash)"),
  podmanToolboxAnyArgumentsA(
    "{podman,toolbox} *   (* any arguments, {a,b} either)",
    greek:
        "{podman,toolbox} *   (* οποιαδήποτε ορίσματα, {a,b} το ένα ή το "
        "άλλο)",
  ),
  readingFilesRead("Reading files (read)", greek: "Ανάγνωση αρχείων (read)"),
  fileOrFolder("File or folder", greek: "Αρχείο ή φάκελος"),
  projectsX("~/Projects/x", greek: "~/Projects/x"),
  writingFilesWrite("Writing files (write)", greek: "Εγγραφή αρχείων (write)"),
  editingFilesEdit("Editing files (edit)", greek: "Επεξεργασία αρχείων (edit)"),
  webFetchesWebfetch(
    "Web fetches (webfetch)",
    greek: "Λήψεις από τον ιστό (webfetch)",
  ),
  domain("Domain", greek: "Τομέας"),
  exampleComSubdomainsIncluded(
    "example.com   (subdomains included)",
    greek: "example.com   (περιλαμβάνονται οι υποτομείς)",
  ),
  everyTool("Every tool (*)", greek: "Κάθε εργαλείο (*)"),
  pattern("Pattern", greek: "Μοτίβο"),
  aCommandAPathOr(
    "a command, a path or a domain",
    greek: "μια εντολή, μια διαδρομή ή ένας τομέας",
  ),
  command("Command", greek: "Εντολή"),
  defaultTheApprovalModeDecides(
    "Default (the approval mode decides)",
    greek: "Προεπιλογή (αποφασίζει η λειτουργία έγκρισης)",
  ),
  thisRuleDoesntChangeItTheApproval(
    "This rule doesn't change it: the approval mode in Settings decides, as "
    "for any other command (ask every time, let the classifier decide, or "
    "run everything). Pick this when the rule is only about what the command "
    "can write to.",
    greek:
        "Αυτός ο κανόνας δεν το αλλάζει: αποφασίζει η λειτουργία έγκρισης "
        "στις Ρυθμίσεις, όπως για κάθε άλλη εντολή (ερώτηση κάθε φορά, "
        "απόφαση από τον ταξινομητή ή εκτέλεση όλων). Επιλέξτε το όταν ο "
        "κανόνας αφορά μόνο το πού μπορεί να γράψει η εντολή.",
  ),
  runWithoutAsking("Run without asking", greek: "Εκτέλεση χωρίς ερώτηση"),
  runsStraightAwayWithoutThe(
    "Runs straight away, without the approval banner or the classifier.",
    greek: "Εκτελείται αμέσως, χωρίς το banner έγκρισης ή τον ταξινομητή.",
  ),
  askMeFirst("Ask me first", greek: "Ερώτηση πρώτα"),
  alwaysShowsTheApprovalBanner(
    "Always shows the approval banner, even where the classifier or another "
    "rule would have let it through.",
    greek:
        "Εμφανίζει πάντα το banner έγκρισης, ακόμη κι αν ο ταξινομητής ή "
        "άλλος κανόνας θα το άφηνε να περάσει.",
  ),
  blockIt("Block it", greek: "Αποκλεισμός"),
  neverRunsTheAgentIs(
    "Never runs. The agent is told the call was blocked by a rule.",
    greek:
        "Δεν εκτελείται ποτέ. Ο πράκτορας ενημερώνεται ότι η κλήση "
        "αποκλείστηκε από κανόνα.",
  ),
  defaultWorkspacesOnly(
    "Default (workspaces only)",
    greek: "Προεπιλογή (μόνο χώροι εργασίας)",
  ),
  thisRuleDoesntChangeItTheCommand(
    "This rule doesn't change it: the command can write inside the chat and "
    "project workspaces and the project's writable directories. Everywhere "
    "else is read-only. Reading is never blocked.",
    greek:
        "Αυτός ο κανόνας δεν το αλλάζει: η εντολή μπορεί να γράφει μέσα "
        "στους χώρους εργασίας της συνομιλίας και του έργου και στους "
        "εγγράψιμους καταλόγους του έργου. Παντού αλλού είναι μόνο για "
        "ανάγνωση. Η ανάγνωση δεν αποκλείεται ποτέ.",
  ),
  workspacesAndTheseFolders(
    "Workspaces and these folders",
    greek: "Χώροι εργασίας και αυτοί οι φάκελοι",
  ),
  theDefaultPlusTheFolders(
    "The default, plus the folders below, for the commands this rule matches "
    "only.",
    greek:
        "Η προεπιλογή, συν οι παρακάτω φάκελοι, μόνο για τις εντολές που "
        "ταιριάζουν με αυτόν τον κανόνα.",
  ),
  anywhereNoSandbox(
    "Anywhere (no sandbox)",
    greek: "Οπουδήποτε (χωρίς sandbox)",
  ),
  runsWithYourFullUser(
    "Runs with your full user permissions, as in your own terminal. For "
    "tools like podman or toolbox that write to system or runtime folders.",
    greek:
        "Εκτελείται με όλα τα δικαιώματα του χρήστη σας, όπως στο δικό σας "
        "τερματικό. Για εργαλεία όπως το podman ή το toolbox που γράφουν σε "
        "φακέλους συστήματος ή εκτέλεσης.",
  ),
  alsoWritesToFolders(
    "Also writes to: {folders}",
    greek: "Γράφει επίσης σε: {folders}",
  ),
  noSandbox("No sandbox", greek: "Χωρίς sandbox"),
  withBothOnDefaultThis(
    "With both on Default, this rule would change nothing.",
    greek:
        "Με και τα δύο στην Προεπιλογή, αυτός ο κανόνας δεν θα άλλαζε τίποτα.",
  ),
  onDefaultThisRuleWould(
    "On Default, this rule would change nothing.",
    greek: "Στην Προεπιλογή, αυτός ο κανόνας δεν θα άλλαζε τίποτα.",
  ),
  standingRulesConsultedBeforeThe(
    "Standing rules, consulted before the classifier and the banner. A deny "
    "outranks an ask, which outranks an allow; a command with segments a "
    "rule does not cover still waits.",
    greek:
        "Μόνιμοι κανόνες, που εξετάζονται πριν από τον ταξινομητή και το "
        "banner. Η απόρριψη υπερισχύει της ερώτησης, που υπερισχύει της "
        "άδειας· μια εντολή με τμήματα που δεν καλύπτει κανένας κανόνας "
        "περιμένει και πάλι.",
  ),
  takeTheWelcomeTour("Take the Welcome Tour", greek: "Ξενάγηση καλωσορίσματος"),
  thatFileCannotBeImportedWhy(
    "That file cannot be imported: {why}.",
    greek: "Αυτό το αρχείο δεν μπορεί να εισαχθεί: {why}.",
  ),
  theSkillAndItsFiles(
    "The skill and its files are deleted. A bundled skill of the same name, "
    "if there is one, is back the next time the library loads.",
    greek:
        "Η δεξιότητα και τα αρχεία της διαγράφονται. Μια ενσωματωμένη "
        "δεξιότητα με το ίδιο όνομα, αν υπάρχει, επανέρχεται την επόμενη "
        "φορά που θα φορτωθεί η βιβλιοθήκη.",
  ),
  namedProceduresTheAgentCanLoadIn(
    "Named procedures the agent can load in this project, offered as /name "
    "in the composer. Shown read-only: the entries are this project's, the "
    "default project's, or the app's own.",
    greek:
        "Επώνυμες διαδικασίες που ο πράκτορας μπορεί να φορτώσει σε αυτό το "
        "έργο, διαθέσιμες ως /όνομα στο πεδίο σύνταξης. Εμφανίζονται μόνο "
        "για ανάγνωση: οι καταχωρίσεις ανήκουν σε αυτό το έργο, στο "
        "προεπιλεγμένο έργο ή στην ίδια την εφαρμογή.",
  ),
  skillsNoneInstalled(
    "Named procedures the agent can load, offered as /name in the composer. "
    "None are installed yet.",
    greek:
        "Επώνυμες διαδικασίες που ο πράκτορας μπορεί να φορτώσει, διαθέσιμες "
        "ως /όνομα στο πεδίο σύνταξης. Δεν έχει εγκατασταθεί καμία ακόμη.",
  ),
  skillsDescription(
    "Named procedures the agent can load, offered as /name in the composer. "
    "The bundled ones ship with the app; the rest are yours.",
    greek:
        "Επώνυμες διαδικασίες που ο πράκτορας μπορεί να φορτώσει, διαθέσιμες "
        "ως /όνομα στο πεδίο σύνταξης. Οι ενσωματωμένες συνοδεύουν την "
        "εφαρμογή· οι υπόλοιπες είναι δικές σας.",
  ),
  newSkill("New skill", greek: "Νέα δεξιότητα"),
  importSkill("Import skill", greek: "Εισαγωγή δεξιότητας"),
  notLoaded("Not loaded", greek: "Δεν φορτώθηκε"),
  driver("Driver", greek: "Πρόγραμμα οδήγησης"),
  thisPlatformHasNoTerminal(
    "This platform has no terminal, so the agent has no commands to run.",
    greek:
        "Αυτή η πλατφόρμα δεν έχει τερματικό, οπότε ο πράκτορας δεν έχει "
        "εντολές να εκτελέσει.",
  ),
  driverDescriptionNote(
    "What driver to use when running commands. Determines the environment "
    "commands will run in. Commands run in a Linux installed below; with "
    "none, the agent has no terminal.",
    greek:
        "Ποιο πρόγραμμα οδήγησης θα χρησιμοποιείται για την εκτέλεση "
        "εντολών. Καθορίζει το περιβάλλον στο οποίο θα τρέχουν οι εντολές. "
        "Οι εντολές τρέχουν σε ένα Linux που εγκαθίσταται παρακάτω· χωρίς "
        "κανένα, ο πράκτορας δεν έχει τερματικό.",
  ),
  driverDescription(
    "What driver to use when running commands. Determines the environment "
    "commands will run in.",
    greek:
        "Ποιο πρόγραμμα οδήγησης θα χρησιμοποιείται για την εκτέλεση "
        "εντολών. Καθορίζει το περιβάλλον στο οποίο θα τρέχουν οι εντολές.",
  ),
  commandsRunOn("Commands run on", greek: "Οι εντολές τρέχουν σε"),
  host("Host", greek: "Κεντρικό σύστημα"),
  thisEnvironmentDoesNotSupport(
    "This environment does not support sandboxing. Sandbox is not enforced.",
    greek:
        "Αυτό το περιβάλλον δεν υποστηρίζει sandbox. Το sandbox δεν "
        "επιβάλλεται.",
  ),
  thisEnvironmentSupportsSandboxingBut(
    "This environment supports sandboxing, but it is disabled. Enable it in "
    "Settings > Terminal > Sandbox.",
    greek:
        "Αυτό το περιβάλλον υποστηρίζει sandbox, αλλά είναι "
        "απενεργοποιημένο. Ενεργοποιήστε το από τις Ρυθμίσεις > Τερματικό > "
        "Sandbox.",
  ),
  sandboxingIsEnforced(
    "Sandboxing is enforced.",
    greek: "Το sandbox επιβάλλεται.",
  ),
  commandsMayWriteOnlyTo(
    "Commands may write only to the workspaces and the directories granted. "
    "A project can override this.",
    greek:
        "Οι εντολές μπορούν να γράφουν μόνο στους χώρους εργασίας και στους "
        "καταλόγους που έχουν δοθεί. Ένα έργο μπορεί να το παρακάμψει.",
  ),
  offThisChatsCommandsWrite(
    "Off: this chat's commands write wherever you can.",
    greek:
        "Ανενεργό: οι εντολές αυτής της συνομιλίας γράφουν όπου μπορείτε κι "
        "εσείς.",
  ),
  offCommandsWriteWhereverYou(
    "Off: commands write wherever you can.",
    greek: "Ανενεργό: οι εντολές γράφουν όπου μπορείτε κι εσείς.",
  ),
  available("Available", greek: "Διαθέσιμα"),
  downloadedOnceAndKeptOutside(
    "Downloaded once and kept outside the app's data, so a backup does not "
    "carry it and a restore does not delete it.",
    greek:
        "Γίνεται λήψη μία φορά και φυλάσσεται εκτός των δεδομένων της "
        "εφαρμογής, οπότε ένα αντίγραφο ασφαλείας δεν το περιλαμβάνει και "
        "μια επαναφορά δεν το διαγράφει.",
  ),
  noBuildForThisDevice(
    "No build for this device",
    greek: "Δεν υπάρχει έκδοση για αυτή τη συσκευή",
  ),
  archSizeToDownloadManager(
    "{arch} · {size} to download · {manager} for everything else",
    greek: "{arch} · {size} προς λήψη · {manager} για όλα τα υπόλοιπα",
  ),
  deleteName("Delete {name}?", greek: "Διαγραφή του «{name}»;"),
  everythingInstalledInItGoesWithItAnd(
    "Everything installed in it goes with it, and the agent has no terminal "
    "until a Linux is installed again.",
    greek:
        "Ό,τι έχει εγκατασταθεί σε αυτό διαγράφεται μαζί του και ο πράκτορας "
        "δεν έχει τερματικό μέχρι να εγκατασταθεί ξανά ένα Linux.",
  ),
  everythingInstalledInItGoesWithIt(
    "Everything installed in it goes with it.",
    greek: "Ό,τι έχει εγκατασταθεί σε αυτό διαγράφεται μαζί του.",
  ),
  whatListensAndWhatSpeaks(
    "What listens and what speaks. A model on this device keeps what is said "
    "here; a provider's is sent the recording, or the reply, to turn into "
    "the other.",
    greek:
        "Τι ακούει και τι μιλά. Ένα μοντέλο σε αυτή τη συσκευή κρατά ό,τι "
        "λέγεται εδώ· σε ένα μοντέλο παρόχου στέλνεται η ηχογράφηση ή η "
        "απάντηση για να μετατραπεί στο άλλο.",
  ),
  recognitionModel("Recognition model", greek: "Μοντέλο αναγνώρισης"),
  nothingToListenWithVoice(
    "Nothing to listen with: voice mode stays off. Read-aloud needs only a "
    "speech model.",
    greek:
        "Τίποτα για να ακούσει: η λειτουργία φωνής μένει ανενεργή. Η "
        "ανάγνωση φωναχτά χρειάζεται μόνο μοντέλο ομιλίας.",
  ),
  speechModel("Speech model", greek: "Μοντέλο ομιλίας"),
  nothingToSpeakWithReplies(
    "Nothing to speak with: replies are not read out.",
    greek: "Τίποτα για να μιλήσει: οι απαντήσεις δεν διαβάζονται φωναχτά.",
  ),
  touchToSpeak("Touch to speak", greek: "Πατήστε για να μιλήσετε"),
  openTheMicrophoneOnlyWhile(
    "Open the microphone only while the Talk button is held, instead of "
    "listening the whole time. For noisy rooms, where anything loud enough "
    "is transcribed and answered.",
    greek:
        "Το μικρόφωνο ανοίγει μόνο όσο κρατάτε πατημένο το κουμπί ομιλίας, "
        "αντί να ακούει συνεχώς. Για θορυβώδεις χώρους, όπου ό,τι ακούγεται "
        "αρκετά δυνατά μεταγράφεται και απαντάται.",
  ),
  hearThisVoice("Hear this voice", greek: "Ακρόαση αυτής της φωνής"),
  noneSent("None sent", greek: "Δεν στέλνεται καμία"),
  theProvidersOwnNameFor(
    "The provider's own name for one, such as alloy for OpenAI. Some "
    "providers refuse a request without one.",
    greek:
        "Το όνομα που δίνει ο πάροχος σε μια φωνή, όπως το alloy για την "
        "OpenAI. Ορισμένοι πάροχοι αρνούνται αίτημα χωρίς φωνή.",
  ),
  asTheProviderNamesIt(
    "As the provider names it",
    greek: "Όπως την ονομάζει ο πάροχος",
  ),
  thisDeviceHasNothingToHear(
    "This device has nothing to hear with. Android gives a recognizer the "
    "microphone only where it is the one set as the system's voice-input "
    "service — set one there (Settings → Apps → Default apps → Digital "
    "assistant app → Voice input), or download a model in Settings > "
    "On-device.",
    greek:
        "Αυτή η συσκευή δεν έχει τίποτα για να ακούσει. Το Android δίνει το "
        "μικρόφωνο σε έναν αναγνωριστή μόνο όταν αυτός είναι ορισμένος ως η "
        "υπηρεσία φωνητικής εισαγωγής του συστήματος. Ορίστε έναν εκεί "
        "(Ρυθμίσεις → Εφαρμογές → Προεπιλεγμένες εφαρμογές → Εφαρμογή "
        "ψηφιακού βοηθού → Φωνητική εισαγωγή) ή κάντε λήψη ενός μοντέλου "
        "στις Ρυθμίσεις > Στη συσκευή.",
  ),
  thisDeviceHasNothingToSpeak(
    "This device has nothing to speak with. Voice mode uses the engines the "
    "platform provides, and one without the usual speech apps may have none "
    "installed. Either of these adds one, and works for every app rather "
    "than only this one:",
    greek:
        "Αυτή η συσκευή δεν έχει τίποτα για να μιλήσει. Η λειτουργία φωνής "
        "χρησιμοποιεί τις μηχανές που παρέχει η πλατφόρμα και μια συσκευή "
        "χωρίς τις συνηθισμένες εφαρμογές ομιλίας μπορεί να μην έχει καμία. "
        "Καθεμία από αυτές προσθέτει μία και λειτουργεί για κάθε εφαρμογή, "
        "όχι μόνο για αυτή:",
  ),
  rHVoiceSpeechSynthesis(
    "RHVoice — speech synthesis",
    greek: "RHVoice — σύνθεση ομιλίας",
  ),
  futoVoiceInputSpeechRecognition(
    "FUTO Voice Input — speech recognition",
    greek: "FUTO Voice Input — αναγνώριση ομιλίας",
  ),
  voiceN("Voice {n}", greek: "Φωνή {n}"),
  language("Language", greek: "Γλώσσα"),
  deviceLanguage("Device language", greek: "Γλώσσα συσκευής"),
  assistant("Assistant", greek: "Βοηθός"),
  androidsAssistantGestureOpensEntoli(
    "Android's assistant gesture opens Entoli on a new chat, once Entoli is "
    "picked as the assistant in the system's settings. Nothing else uses "
    "these.",
    greek:
        "Η χειρονομία βοηθού του Android ανοίγει το Entoli σε μια νέα "
        "συνομιλία, αφού το Entoli επιλεγεί ως βοηθός στις ρυθμίσεις του "
        "συστήματος. Τίποτα άλλο δεν τις χρησιμοποιεί.",
  ),
  opens("Opens", greek: "Ανοίγει"),
  deletingNChatInThe(
    "Deleting {n} chat in the project",
    greek: "Διαγραφή {n} συνομιλίας στο έργο",
  ),
  deletingNChatsInThe(
    "Deleting {n} chats in the project",
    greek: "Διαγραφή {n} συνομιλιών στο έργο",
  ),
  generalInstructions("General instructions", greek: "Γενικές οδηγίες"),
  theDateOfBirthIs(
    "The date of birth is written YYYY-MM-DD.",
    greek: "Η ημερομηνία γέννησης γράφεται ΕΕΕΕ-ΜΜ-ΗΗ.",
  ),
  yourName("Your name", greek: "Το όνομά σας"),
  ageNotSet("Age not set", greek: "Δεν έχει οριστεί ηλικία"),
  religionNotSet("Religion not set", greek: "Δεν έχει οριστεί θρήσκευμα"),
  professionNotSet("Profession not set", greek: "Δεν έχει οριστεί επάγγελμα"),
  nYearOld("{n} year old", greek: "{n} έτους"),
  nYearsOld("{n} years old", greek: "{n} ετών"),
  general("General", greek: "Γενικά"),
  providers("Providers", greek: "Πάροχοι"),
  llms("LLMs", greek: "LLM"),
  imageGenerationTitle("Image Generation", greek: "Δημιουργία εικόνων"),
  terminal("Terminal", greek: "Τερματικό"),
  agentBrowserTitle("Agent Browser", greek: "Πρόγραμμα περιήγησης πράκτορα"),
  sync("Sync", greek: "Συγχρονισμός"),
  data("Data", greek: "Δεδομένα"),
  welcome("Welcome", greek: "Καλώς ήρθατε"),
  shortcuts("Shortcuts", greek: "Συντομεύσεις"),
  resetToTheDefault("Reset to the default", greek: "Επαναφορά στην προεπιλογή"),
  resetToTheDefaultValue(
    "Reset to the default ({value})",
    greek: "Επαναφορά στην προεπιλογή ({value})",
  ),
  it("It", greek: "Η ρύθμιση"),
  titleIsBackToTheDefault(
    "{title} is back to the default.",
    greek: "{title}: επαναφορά στην προεπιλογή.",
  ),
  titleIsBackToTheDefaultValue(
    "{title} is back to the default ({value}).",
    greek: "{title}: επαναφορά στην προεπιλογή ({value}).",
  ),
  theApps("the app's", greek: "της εφαρμογής"),
  theDefaultProjects(
    "the default project's",
    greek: "του προεπιλεγμένου έργου",
  ),
  theProjects("the project's", greek: "του έργου"),
  theChats("the chat's", greek: "της συνομιλίας"),
  useOwnerSetting("Use {owner} setting", greek: "Χρήση της ρύθμισης {owner}"),
  useOwnerSettingValue(
    "Use {owner} setting ({value})",
    greek: "Χρήση της ρύθμισης {owner} ({value})",
  ),
  titleFollowsOwnerSettingAgain(
    "{title} follows {owner} setting again.",
    greek: "{title}: ακολουθεί ξανά τη ρύθμιση {owner}.",
  ),
  titleFollowsOwnerSettingValue(
    "{title} follows {owner} setting ({value}) again.",
    greek: "{title}: ακολουθεί ξανά τη ρύθμιση {owner} ({value}).",
  ),
  resetToName("Reset to {label}", greek: "Επαναφορά σε {label}"),
  titleIsBackToName(
    "{title} is back to {label}.",
    greek: "{title}: επαναφορά σε {label}.",
  ),
  editLabel("Edit {label}", greek: "Επεξεργασία: {label}"),
  log("Log", greek: "Αρχείο καταγραφής"),
  collapseTitle("Collapse {title}", greek: "Σύμπτυξη: {title}"),
  expandTitle("Expand {title}", greek: "Ανάπτυξη: {title}"),
  addVariable("Add variable", greek: "Προσθήκη μεταβλητής"),
  value("Value", greek: "Τιμή"),
  defaultInherited("Default ({inherited})", greek: "Προεπιλογή ({inherited})"),
  optionDefault("{option} · default", greek: "{option} · προεπιλογή"),
  partlyOn("Partly on", greek: "Μερικώς ενεργό"),
  thisDeletesTheByteRepair(
    "This deletes the Byte Repair workspace (cloned repos, scratch files) and all chats in the project.",
    greek:
        "Διαγράφονται ο χώρος εργασίας του Byte Repair (κλωνοποιημένα αποθετήρια, "
        "πρόχειρα αρχεία) και όλες οι συνομιλίες του έργου.",
  ),
  thisDeletesEnvironmentTheByte(
    "This deletes {environment}, the Byte Repair workspace (cloned repos, scratch files), and all chats in the project.",
    greek:
        "Διαγράφονται {environment}, ο χώρος εργασίας του Byte Repair "
        "(κλωνοποιημένα αποθετήρια, πρόχειρα αρχεία) και όλες οι συνομιλίες του "
        "έργου.",
  ),
  theLinksTheSetupMade(
    "the links the setup made to Homebrew's tools (Homebrew keeps what it installed)",
    greek:
        "οι σύνδεσμοι που δημιούργησε η εγκατάσταση προς τα εργαλεία του Homebrew "
        "(το Homebrew κρατά ό,τι εγκατέστησε)",
  ),
  theToolsTheSetupFetched(
    "the tools the setup fetched into the app's cache directory",
    greek:
        "τα εργαλεία που κατέβασε η εγκατάσταση στον φάκελο προσωρινών αρχείων "
        "της εφαρμογής",
  ),
  theToolsStayInstalledIn(
    "The tools stay installed in the Linux, which other projects share.",
    greek:
        "Τα εργαλεία παραμένουν εγκατεστημένα στο Linux, που το μοιράζονται και "
        "άλλα έργα.",
  ),
  runSetupToUseByte(
    "Run Setup to use Byte Repair again.",
    greek:
        "Εκτελέστε την εγκατάσταση για να χρησιμοποιήσετε ξανά το Byte Repair.",
  );

  const SettingsPhrase(this.english, {this.greek});

  @override
  final String english;
  @override
  final String? greek;
}
