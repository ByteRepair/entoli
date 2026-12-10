import "package:entoli_core/model/l10n/phrase.dart";

/// What the sidebar, the menus and the first run say.
enum ShellPhrase with Phrase {
  newChat("New Chat", greek: "Νέα συνομιλία"),
  newAnonymousChat("New Anonymous Chat", greek: "Νέα ανώνυμη συνομιλία"),
  newOmadaChat("New Omada Chat", greek: "Νέα συνομιλία Omada"),
  pinChat("Pin Chat", greek: "Καρφίτσωμα συνομιλίας"),
  renameChat("Rename Chat…", greek: "Μετονομασία συνομιλίας…"),
  moveChatToProject(
    "Move Chat to Project…",
    greek: "Μετακίνηση συνομιλίας σε έργο…",
  ),
  shareChat("Share Chat…", greek: "Κοινοποίηση συνομιλίας…"),
  deleteChat("Delete Chat…", greek: "Διαγραφή συνομιλίας…"),
  stopTurn("Stop Turn", greek: "Διακοπή γύρου"),
  aboutEntoli("About Entoli", greek: "Σχετικά με το Entoli"),
  settings("Settings…", greek: "Ρυθμίσεις…"),
  marketplaceItem("Marketplace…", greek: "Κατάλογος…"),
  backUp("Back Up…", greek: "Δημιουργία αντιγράφου ασφαλείας…"),
  welcomeTour("Welcome Tour", greek: "Ξενάγηση καλωσορίσματος"),
  keyboardShortcuts("Keyboard Shortcuts", greek: "Συντομεύσεις πληκτρολογίου"),
  switchProjectItem("Switch Project…", greek: "Αλλαγή έργου…"),
  toggleSidebar("Toggle Sidebar", greek: "Εναλλαγή πλαϊνής στήλης"),
  chatSettings("Chat Settings…", greek: "Ρυθμίσεις συνομιλίας…"),
  showPlan("Show Plan", greek: "Εμφάνιση πλάνου"),
  voiceMode("Voice Mode", greek: "Φωνητική λειτουργία"),
  memories("Memories", greek: "Μνήμες"),
  projectSettingsItem("Project Settings…", greek: "Ρυθμίσεις έργου…"),
  unpinChat("Unpin Chat", greek: "Ξεκαρφίτσωμα συνομιλίας"),
  hideSidebar("Hide Sidebar", greek: "Απόκρυψη πλαϊνής στήλης"),
  showSidebar("Show Sidebar", greek: "Εμφάνιση πλαϊνής στήλης"),
  file("File", greek: "Αρχείο"),
  chat("Chat", greek: "Συνομιλία"),
  project("Project", greek: "Έργο"),
  view("View", greek: "Προβολή"),
  help("Help", greek: "Βοήθεια"),
  aPageIsOpenOver(
    "A page is open over the chat.",
    greek: "Μια σελίδα είναι ανοιχτή πάνω από τη συνομιλία.",
  ),
  noChatIsOpen("No chat is open.", greek: "Δεν υπάρχει ανοιχτή συνομιλία."),
  noTurnIsRunning(
    "No turn is running.",
    greek: "Δεν εκτελείται κάποιος γύρος.",
  ),
  thisProjectHasNoWorkspace(
    "This project has no workspace.",
    greek: "Αυτό το έργο δεν έχει χώρο εργασίας.",
  ),
  thisProjectKeepsNoMemories(
    "This project keeps no memories.",
    greek: "Αυτό το έργο δεν κρατά μνήμες.",
  ),
  thisProjectHasNoSettings(
    "This project has no settings.",
    greek: "Αυτό το έργο δεν έχει ρυθμίσεις.",
  ),
  aPairedDevicesChatIsMoved(
    "A paired device's chat is moved on that device.",
    greek:
        "Η συνομιλία μιας συζευγμένης συσκευής μετακινείται σε εκείνη τη συσκευή.",
  ),
  aPairedDevicesChatIsShared(
    "A paired device's chat is shared from that device.",
    greek:
        "Η συνομιλία μιας συζευγμένης συσκευής κοινοποιείται από εκείνη τη συσκευή.",
  ),
  pinned("Pinned", greek: "Καρφιτσωμένες"),
  yesterday("Yesterday", greek: "Χθες"),
  previous7Days("Previous 7 days", greek: "Προηγούμενες 7 ημέρες"),
  previous30Days("Previous 30 days", greek: "Προηγούμενες 30 ημέρες"),
  january("January", greek: "Ιανουάριος"),
  february("February", greek: "Φεβρουάριος"),
  march("March", greek: "Μάρτιος"),
  april("April", greek: "Απρίλιος"),
  june("June", greek: "Ιούνιος"),
  july("July", greek: "Ιούλιος"),
  august("August", greek: "Αύγουστος"),
  september("September", greek: "Σεπτέμβριος"),
  october("October", greek: "Οκτώβριος"),
  november("November", greek: "Νοέμβριος"),
  december("December", greek: "Δεκέμβριος"),
  projectWorkspace("{project} workspace", greek: "Χώρος εργασίας: {project}"),
  projectSettings("Project settings", greek: "Ρυθμίσεις έργου"),
  marketplace("Marketplace", greek: "Κατάλογος"),
  noChatsTitleMatchesThat(
    "No chat's title matches that.",
    greek: "Κανένας τίτλος συνομιλίας δεν ταιριάζει.",
  ),
  newChatLabel("New chat", greek: "Νέα συνομιλία"),
  clearSearch("Clear search", greek: "Εκκαθάριση αναζήτησης"),
  searchChats("Search chats", greek: "Αναζήτηση συνομιλιών"),
  noChatsInThisProject(
    "No chats in this project yet.",
    greek: "Δεν υπάρχουν ακόμη συνομιλίες σε αυτό το έργο.",
  ),
  errorE("Error: {e}", greek: "Σφάλμα: {e}"),
  nothingMirroredFromThisDevice(
    "Nothing mirrored from this device yet.",
    greek: "Δεν έχει συγχρονιστεί ακόμη τίποτα από αυτή τη συσκευή.",
  ),
  offline("offline", greek: "εκτός σύνδεσης"),
  pin("Pin", greek: "Καρφίτσωμα"),
  unpin("Unpin", greek: "Ξεκαρφίτσωμα"),
  moveToProject("Move to project…", greek: "Μετακίνηση σε έργο…"),
  switchProject("Switch project", greek: "Αλλαγή έργου"),
  couldNotStartAChat(
    "Could not start a chat.",
    greek: "Δεν ήταν δυνατή η έναρξη της συνομιλίας.",
  ),
  otherDevices("Other devices", greek: "Άλλες συσκευές"),
  projects("Projects", greek: "Έργα"),
  nothingMatchesThat("Nothing matches that.", greek: "Δεν ταιριάζει τίποτα."),
  searchProjectsAndChats(
    "Search projects and chats",
    greek: "Αναζήτηση έργων και συνομιλιών",
  ),
  newProject("New Project", greek: "Νέο έργο"),
  newProjectLabel("New project", greek: "Νέο έργο"),
  theProjectCouldNotBe(
    "The project could not be created.",
    greek: "Δεν ήταν δυνατή η δημιουργία του έργου.",
  ),
  savedAsDir("Saved as {dir}", greek: "Θα αποθηκευτεί ως {dir}"),
  notANameAProject(
    "Not a name a project can have",
    greek: "Αυτό το όνομα δεν επιτρέπεται για έργο",
  ),
  teamChatsOmada("Team chats (Omada)", greek: "Ομαδικές συνομιλίες (Omada)"),
  severalNamedAgentsTakePartInThis(
    "Several named agents take part in this project's chats.",
    greek:
        "Αρκετοί επώνυμοι πράκτορες συμμετέχουν στις συνομιλίες αυτού του έργου.",
  ),
  projectSettingsTitle("Project Settings", greek: "Ρυθμίσεις έργου"),
  thisProjectIsNoLonger(
    "This project is no longer on that device.",
    greek: "Αυτό το έργο δεν βρίσκεται πια σε εκείνη τη συσκευή.",
  ),
  theDevice("The device", greek: "Η συσκευή"),
  projectName("Project name", greek: "Όνομα έργου"),
  copiedProjectName(
    "Copied project name",
    greek: "Το όνομα του έργου αντιγράφηκε",
  ),
  path("Path", greek: "Διαδρομή"),
  copiedProjectPath(
    "Copied project path",
    greek: "Η διαδρομή του έργου αντιγράφηκε",
  ),
  browseFiles("Browse files", greek: "Περιήγηση αρχείων"),
  projectWorkspaceLabel("Project workspace", greek: "Χώρος εργασίας του έργου"),
  chats("Chats", greek: "Συνομιλίες"),
  whatItsTurnsAreTold(
    "What its turns are told",
    greek: "Τι λέγεται στους γύρους του",
  ),
  commands("Commands", greek: "Εντολές"),
  browseAddPinDelete(
    "Browse, add, pin, delete",
    greek: "Περιήγηση, προσθήκη, καρφίτσωμα, διαγραφή",
  ),
  projectMemories("Project memories", greek: "Μνήμες του έργου"),
  rounds("Rounds", greek: "Γύροι"),
  severalNamedAgentsTakePartInA(
    "Several named agents take part in a chat's replies, alongside the main one.",
    greek:
        "Αρκετοί επώνυμοι πράκτορες συμμετέχουν στις απαντήσεις μιας συνομιλίας, μαζί με τον κύριο.",
  ),
  maxStepsPerTurn("Max steps per turn", greek: "Μέγιστα βήματα ανά γύρο"),
  temporaryChats("Temporary chats", greek: "Προσωρινές συνομιλίες"),
  deleteChatsAfter("Delete chats after", greek: "Διαγραφή συνομιλιών μετά από"),
  deleteProject("Delete Project", greek: "Διαγραφή έργου"),
  deleteProjectQuestion("Delete project?", greek: "Διαγραφή του έργου;"),
  deleteProjectItsNChat(
    "Delete \"{project}\", its {n} chat and its shared workspace? This cannot be undone.",
    greek:
        "Διαγραφή του «{project}», της {n} συνομιλίας του και του κοινόχρηστου χώρου εργασίας του; Η ενέργεια δεν αναιρείται.",
  ),
  deleteProjectItsNChats(
    "Delete \"{project}\", its {n} chats and its shared workspace? This cannot be undone.",
    greek:
        "Διαγραφή του «{project}», των {n} συνομιλιών του και του κοινόχρηστου χώρου εργασίας του; Η ενέργεια δεν αναιρείται.",
  ),
  theProjectWasNotDeleted(
    "The project was not deleted there.",
    greek: "Το έργο δεν διαγράφηκε εκεί.",
  ),
  empty("Empty", greek: "Κενό"),
  theDefaultQuestion("the default question", greek: "προεπιλεγμένη ερώτηση"),
  off("off", greek: "ανενεργό"),
  on("on", greek: "ενεργό"),
  set("Set", greek: "Ορίστηκε"),
  notSet("Not set", greek: "Δεν έχει οριστεί"),
  projectMemory("Project memory", greek: "Μνήμη έργου"),
  shared("Shared", greek: "Κοινή"),
  own("Own", greek: "Δική του"),
  keepMemoriesIsOffIn(
    "Keep memories is off in Settings > Memory.",
    greek: "Η διατήρηση μνημών είναι απενεργοποιημένη στις Ρυθμίσεις > Μνήμη.",
  ),
  thisProjectsChatsHaveNo(
    "This project's chats have no memory.",
    greek: "Οι συνομιλίες αυτού του έργου δεν έχουν μνήμη.",
  ),
  thisProjectsChatsShareThe(
    "This project's chats share the default project's memories.",
    greek:
        "Οι συνομιλίες αυτού του έργου μοιράζονται τις μνήμες του προεπιλεγμένου έργου.",
  ),
  thisProjectKeepsMemoriesOf(
    "This project keeps memories of its own.",
    greek: "Αυτό το έργο κρατά δικές του μνήμες.",
  ),
  projectFolder("Project folder", greek: "Φάκελος του έργου"),
  theFolderThisProjectsWork(
    "The folder this project's work is in. Chats work on a git repository in a worktree of their own, removed with the chat, unless asked to work in it directly.",
    greek:
        "Ο φάκελος όπου βρίσκεται η δουλειά αυτού του έργου. Οι συνομιλίες εργάζονται σε αποθετήριο git μέσα σε δικό τους worktree, που αφαιρείται μαζί με τη συνομιλία, εκτός αν τους ζητηθεί να εργαστούν απευθείας σε αυτό.",
  ),
  noFolderYet("No folder yet.", greek: "Δεν υπάρχει ακόμη φάκελος."),
  chooseFolder("Choose Folder…", greek: "Επιλογή φακέλου…"),
  changeFolder("Change Folder…", greek: "Αλλαγή φακέλου…"),
  workFolders("Work folders", greek: "Φάκελοι εργασίας"),
  foldersOutsideTheWorkspaceThat(
    "Folders outside the workspace that this project's commands may write to, with nothing to approve.",
    greek:
        "Φάκελοι εκτός του χώρου εργασίας στους οποίους μπορούν να γράφουν οι εντολές αυτού του έργου, χωρίς να χρειάζεται έγκριση.",
  ),
  noFoldersYet("No folders yet.", greek: "Δεν υπάρχουν ακόμη φάκελοι."),
  addFolder("Add Folder…", greek: "Προσθήκη φακέλου…"),
  removeFolder("Remove {folder}", greek: "Αφαίρεση του {folder}"),
  choose("Choose", greek: "Επιλογή");

  const ShellPhrase(this.english, {this.greek});

  @override
  final String english;
  @override
  final String? greek;
}
