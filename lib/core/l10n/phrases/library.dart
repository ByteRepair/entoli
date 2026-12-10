import "package:entoli_core/model/l10n/phrase.dart";

/// What the skills, the agents and the marketplace say.
enum LibraryPhrase with Phrase {
  details("Details", greek: "Λεπτομέρειες"),
  editSkill("Edit skill", greek: "Επεξεργασία δεξιότητας"),
  theSkillPackageCouldNot(
    "The skill package could not be read. It may have been deleted with the chat.",
    greek:
        "Το πακέτο της δεξιότητας δεν μπόρεσε να διαβαστεί. Ίσως διαγράφηκε μαζί με τη συνομιλία.",
  ),
  theSkillsFilesCouldNot(
    "The skill's files could not be read. It may have been removed.",
    greek:
        "Τα αρχεία της δεξιότητας δεν μπόρεσαν να διαβαστούν. Ίσως έχει αφαιρεθεί.",
  ),
  fixItWithEditSkill(
    "Fix it with Edit skill.",
    greek: "Διορθώστε το με την «Επεξεργασία δεξιότητας».",
  ),
  fixTheSkillMdAnd(
    "Fix the SKILL.md and import the skill again.",
    greek: "Διορθώστε το SKILL.md και εισαγάγετε ξανά τη δεξιότητα.",
  ),
  doesNotConform("Does not conform", greek: "Δεν συμμορφώνεται"),
  theLoaderSkipsItUntil(
    "The loader skips it until its SKILL.md is fixed:",
    greek: "Ο φορτωτής την παραλείπει μέχρι να διορθωθεί το SKILL.md της:",
  ),
  license("License", greek: "Άδεια χρήσης"),
  compatibility("Compatibility", greek: "Συμβατότητα"),
  allowedTools("Allowed tools", greek: "Επιτρεπόμενα εργαλεία"),
  placeholderData("placeholder data", greek: "δεδομένα δοκιμής"),
  lowercaseLettersDigitsAndSingle(
    "Lowercase letters, digits and single hyphens, up to {n} characters.",
    greek: "Πεζά γράμματα, ψηφία και μονές παύλες, έως {n} χαρακτήρες.",
  ),
  thisProjectAlreadyHasA(
    "This project already has a skill called {name}.",
    greek: "Αυτό το έργο έχει ήδη δεξιότητα με το όνομα {name}.",
  ),
  upToNCharacters("Up to {n} characters.", greek: "Έως {n} χαρακτήρες."),
  aboutIt("About it", greek: "Σχετικά με αυτήν"),
  offeredAsNameInThe(
    "Offered as /name in the composer. The description is what the agent reads to decide when to load it.",
    greek:
        "Προσφέρεται ως /όνομα στο πεδίο σύνταξης. Η περιγραφή είναι αυτό που διαβάζει ο πράκτορας για να αποφασίσει πότε θα τη φορτώσει.",
  ),
  whatItDoesAndWhen(
    "What it does, and when the agent should use it",
    greek: "Τι κάνει και πότε πρέπει να τη χρησιμοποιεί ο πράκτορας",
  ),
  replaceName("Replace {name}?", greek: "Αντικατάσταση του {name};"),
  thisAgentCannotBeInstalledIts(
    "This agent cannot be installed: its name cannot be a file name.",
    greek:
        "Αυτός ο πράκτορας δεν μπορεί να εγκατασταθεί: το όνομά του δεν μπορεί να είναι όνομα αρχείου.",
  ),
  noInstallablePackageIsServed(
    "No installable package is served for this skill.",
    greek: "Δεν παρέχεται πακέτο προς εγκατάσταση για αυτή τη δεξιότητα.",
  ),
  thisLinkIsIncompleteIt(
    "This link is incomplete: it was cut short on its way here, so there is nothing to install. Ask for it again, or for the file.",
    greek:
        "Ο σύνδεσμος είναι ελλιπής: κόπηκε καθ' οδόν, οπότε δεν υπάρχει τίποτα προς εγκατάσταση. Ζητήστε τον ξανά ή ζητήστε το αρχείο.",
  ),
  theLinkNamesNoAgent(
    "The link names no agent.",
    greek: "Ο σύνδεσμος δεν κατονομάζει κάποιον πράκτορα.",
  ),
  marketplaceKind("Marketplace · {kind}", greek: "Κατάλογος · {kind}"),
  installAgent("Install agent", greek: "Εγκατάσταση πράκτορα"),
  thisAgentCannotBeInstalledThere(
    "This agent cannot be installed: there is no prompt in it.",
    greek:
        "Αυτός ο πράκτορας δεν μπορεί να εγκατασταθεί: δεν περιέχει προτροπή.",
  ),
  thisEntryShipsNoReadme(
    "This entry ships no README.",
    greek: "Αυτή η καταχώριση δεν περιλαμβάνει README.",
  ),
  theMarketplaceListsNoSkills(
    "The marketplace lists no skills yet.",
    greek: "Ο κατάλογος δεν περιέχει ακόμη δεξιότητες.",
  ),
  theMarketplaceListsNoAgents(
    "The marketplace lists no agents yet.",
    greek: "Ο κατάλογος δεν περιέχει ακόμη πράκτορες.",
  ),
  nothingMatchesQuery(
    "Nothing matches \"{query}\".",
    greek: "Δεν ταιριάζει τίποτα με «{query}».",
  ),
  collections("Collections", greek: "Συλλογές"),
  nothingMatchesHere(
    "Nothing matches here.",
    greek: "Εδώ δεν ταιριάζει τίποτα.",
  ),
  external("External", greek: "Εξωτερικό"),
  nSkill("{n} skill", greek: "{n} δεξιότητα"),
  nSkills("{n} skills", greek: "{n} δεξιότητες"),
  nAgent("{n} agent", greek: "{n} πράκτορας"),
  nAgents("{n} agents", greek: "{n} πράκτορες"),
  author("Author", greek: "Δημιουργός"),
  authors("Authors", greek: "Δημιουργοί"),
  version("Version", greek: "Έκδοση"),
  tags("Tags", greek: "Ετικέτες"),
  source("Source", greek: "Πηγή"),
  byName("by {name}", greek: "από {name}"),
  byNameAndNMore("by {name} and {n} more", greek: "από {name} και {n} ακόμη"),
  filterByTag("Filter by tag", greek: "Φιλτράρισμα ανά ετικέτα"),
  removeTag("Remove {tag}", greek: "Αφαίρεση του {tag}"),
  clear("Clear", greek: "Εκκαθάριση"),
  searchTags("Search tags", greek: "Αναζήτηση ετικετών"),
  noTagNarrowsThisList(
    "No tag narrows this list.",
    greek: "Καμία ετικέτα δεν περιορίζει αυτή τη λίστα.",
  ),
  noTagMatchesSearch(
    "No tag matches \"{search}\".",
    greek: "Καμία ετικέτα δεν ταιριάζει με «{search}».",
  ),
  couldNotReachTheMarketplace(
    "Could not reach the marketplace.",
    greek: "Δεν ήταν δυνατή η πρόσβαση στον κατάλογο.",
  ),
  deletedName("Deleted {name}.", greek: "Το {name} διαγράφηκε."),
  importedNAvatars("Imported {n} avatars.", greek: "Εισήχθησαν {n} avatars."),
  nameYours("{name} — yours", greek: "{name} — δικό σας"),
  deleteName("Delete {name}", greek: "Διαγραφή του {name}"),
  nameDefault("{name} (default)", greek: "{name} (προεπιλογή)"),
  customColour("Custom {colour}", greek: "Προσαρμοσμένο {colour}"),
  customColourLabel("Custom colour", greek: "Προσαρμοσμένο χρώμα"),
  resetToItsOwnColour(
    "Reset to its own colour, {ownName}",
    greek: "Επαναφορά στο δικό του χρώμα, {ownName}",
  ),
  importNewLooksUsingThe(
    "Import new looks using the {spec} spec. Add the bot-avatar-creator skill from the Entoli marketplace to let Entoli make one for you.",
    greek:
        "Εισαγάγετε νέες εμφανίσεις με την προδιαγραφή {spec}. Προσθέστε τη δεξιότητα bot-avatar-creator από τον κατάλογο του Entoli, για να δημιουργήσει το Entoli μία για εσάς.",
  ),
  installedNames("Installed {names}.", greek: "Εγκαταστάθηκαν: {names}."),
  use("Use", greek: "Χρήση"),
  bots("Bots", greek: "Bots"),
  botAvatar("Bot Avatar", greek: "Bot Avatar"),
  botAvatars("Bot Avatars", greek: "Bot Avatars"),
  installBotAvatar("Install Bot Avatar", greek: "Εγκατάσταση Bot Avatar"),
  hex("Hex", greek: "Hex"),
  hue("Hue", greek: "Απόχρωση"),
  saturation("Saturation", greek: "Κορεσμός"),
  brightness("Brightness", greek: "Φωτεινότητα"),
  newMemory("New memory", greek: "Νέα μνήμη"),
  aFactWorthKeepingA(
    "A fact worth keeping: a preference, a decision, a learned detail.",
    greek:
        "Ένα στοιχείο που αξίζει να κρατηθεί: μια προτίμηση, μια απόφαση, μια λεπτομέρεια που μάθατε.",
  ),
  deleteMemoryQuestion("Delete memory?", greek: "Διαγραφή της μνήμης;"),
  deleteShown("Delete \"{shown}\"?", greek: "Διαγραφή του «{shown}»;"),
  addAMemory("Add a memory", greek: "Προσθήκη μνήμης"),
  searchMemories("Search memories", greek: "Αναζήτηση μνημών"),
  noMemoriesYet("No memories yet", greek: "Δεν υπάρχουν ακόμη μνήμες"),
  noMemoriesMatch("No memories match", greek: "Καμία μνήμη δεν ταιριάζει"),
  factsTheAgentKeepsAnd(
    "Facts the agent keeps, and ones you add, land here.",
    greek:
        "Τα στοιχεία που κρατά ο πράκτορας και όσα προσθέτετε εμφανίζονται εδώ.",
  ),
  nothingTheStoreHoldsIs(
    "Nothing the store holds is about “{query}”.",
    greek: "Καμία από τις μνήμες δεν αφορά «{query}».",
  ),
  bylinePinned("{byline} · pinned", greek: "{byline} · καρφιτσωμένη"),
  pinInEveryTurn("Pin: in every turn", greek: "Καρφίτσωμα: σε κάθε γύρο"),
  deleteMemory("Delete memory", greek: "Διαγραφή μνήμης"),
  whenAddedByYou(
    "{when} · added by you",
    greek: "{when} · προστέθηκε από εσάς",
  ),
  whenKeptByTheAgent(
    "{when} · kept by the agent",
    greek: "{when} · κρατήθηκε από τον πράκτορα",
  ),
  theMemoryCouldNotBeSaved(
    "The memory could not be saved.",
    greek: "Δεν ήταν δυνατή η αποθήκευση της μνήμης.",
  ),
  fourIsTheMostThat(
    "Four is the most that can be pinned.",
    greek: "Μπορούν να καρφιτσωθούν το πολύ τέσσερις.",
  ),
  thePinCouldNotBe(
    "The pin could not be changed.",
    greek: "Δεν ήταν δυνατή η αλλαγή της καρφίτσας.",
  ),
  theMemoryCouldNotBeDeleted(
    "The memory could not be deleted.",
    greek: "Δεν ήταν δυνατή η διαγραφή της μνήμης.",
  ),
  unlink("Unlink", greek: "Αποσύνδεση"),
  linkFiles("Link files…", greek: "Σύνδεση αρχείων…"),
  notFoundPath("Not found: {path}", greek: "Δεν βρέθηκε: {path}"),
  profileSaved("Profile saved.", greek: "Το προφίλ αποθηκεύτηκε."),
  resetTheProfile("Reset the profile?", greek: "Επαναφορά του προφίλ;"),
  everyFieldIsEmptiedNothing(
    "Every field is emptied. Nothing is written until Save.",
    greek: "Όλα τα πεδία αδειάζουν. Τίποτα δεν γράφεται μέχρι την Αποθήκευση.",
  ),
  couldNotReadTheProfile(
    "Could not read the profile: {error}",
    greek: "Δεν ήταν δυνατή η ανάγνωση του προφίλ: {error}",
  ),
  projectInstructions("Project instructions", greek: "Οδηγίες του έργου"),
  aboutYou("About you", greek: "Σχετικά με εσάς"),
  inEveryTurnInEvery(
    "In every turn, in every project.",
    greek: "Σε κάθε γύρο, σε κάθε έργο.",
  ),
  dateOfBirth("Date of birth", greek: "Ημερομηνία γέννησης"),
  yyyyMmDd("YYYY-MM-DD", greek: "ΕΕΕΕ-ΜΜ-ΗΗ"),
  pickDate("Pick date", greek: "Επιλογή ημερομηνίας"),
  religion("Religion", greek: "Θρησκεία"),
  profession("Profession", greek: "Επάγγελμα"),
  numberedReferences("Numbered references", greek: "Αριθμημένες παραπομπές"),
  numberTheWebPagesA(
    "Number the web pages a reply used and list them at the end",
    greek:
        "Αριθμούνται οι ιστοσελίδες που χρησιμοποίησε μια απάντηση και παρατίθενται στο τέλος",
  ),
  howRepliesAreWorded(
    "How replies are worded",
    greek: "Πώς διατυπώνονται οι απαντήσεις",
  ),
  inEveryTurnAProject(
    "In every turn. A project can give its own answers.",
    greek: "Σε κάθε γύρο. Ένα έργο μπορεί να δώσει τις δικές του απαντήσεις.",
  ),
  inPlaceOfTheApps(
    "In place of the app's answer, in this project's chats.",
    greek:
        "Στη θέση της απάντησης της εφαρμογής, στις συνομιλίες αυτού του έργου.",
  ),
  tone("Tone", greek: "Ύφος"),
  readByEveryUserProjects(
    "Read by every user project's turns; the built-in projects run on the app's own note. Stored at the root of your data directory, where a conversation's commands cannot reach them.",
    greek:
        "Διαβάζονται από τους γύρους κάθε έργου του χρήστη· τα ενσωματωμένα έργα λειτουργούν με τη δική τους σημείωση της εφαρμογής. Αποθηκεύονται στη ρίζα του φακέλου δεδομένων σας, όπου δεν φτάνουν οι εντολές μιας συνομιλίας.",
  ),
  theAgentsMdAtThis(
    "The AGENTS.md at this project's workspace root, read by every chat's turn in it.",
    greek:
        "Το AGENTS.md στη ρίζα του χώρου εργασίας αυτού του έργου, που διαβάζεται σε κάθε γύρο κάθε συνομιλίας του.",
  ),
  standingRulesForTheAgent(
    "Standing rules for the agent, applied to every turn",
    greek: "Μόνιμοι κανόνες για τον πράκτορα, που ισχύουν σε κάθε γύρο",
  ),
  standingRulesForThisProjects(
    "Standing rules for this project's chats\n\nPull in a file from the project workspace with a line like:\n@docs/style.md",
    greek:
        "Μόνιμοι κανόνες για τις συνομιλίες αυτού του έργου\n\nΠροσθέστε ένα αρχείο από τον χώρο εργασίας του έργου με μια γραμμή όπως:\n@docs/style.md",
  ),
  linkedFiles("Linked files", greek: "Συνδεδεμένα αρχεία"),
  instructionFilesElsewhereOnThis(
    "Instruction files elsewhere on this computer, such as a CLAUDE.md, read after your general instructions in this order. Hold a row to move it.",
    greek:
        "Αρχεία οδηγιών αλλού σε αυτόν τον υπολογιστή, όπως ένα CLAUDE.md, που διαβάζονται μετά τις γενικές οδηγίες σας με αυτή τη σειρά. Κρατήστε πατημένη μια γραμμή για να τη μετακινήσετε.",
  ),
  instructionFiles("Instruction files", greek: "Αρχεία οδηγιών"),
  yourInstructionsAsThisProjects(
    "Your instructions, as this project's chats read them.",
    greek: "Οι οδηγίες σας, όπως τις διαβάζουν οι συνομιλίες αυτού του έργου.",
  ),
  aSkillWithThatName(
    "A skill with that name is already installed there. This one replaces it, files included.",
    greek:
        "Εκεί υπάρχει ήδη εγκατεστημένη δεξιότητα με αυτό το όνομα. Αυτή θα την αντικαταστήσει, μαζί με τα αρχεία της.",
  ),
  anAgentWithThatName(
    "An agent with that name is already installed. This one replaces it.",
    greek:
        "Υπάρχει ήδη εγκατεστημένος πράκτορας με αυτό το όνομα. Αυτός θα τον αντικαταστήσει.",
  ),
  installedName("Installed {name}.", greek: "Εγκαταστάθηκε: {name}."),
  installedNameToProject(
    "Installed {name} to {project}.",
    greek: "Εγκαταστάθηκε: {name} στο έργο {project}.",
  ),
  importedNameToProject(
    "Imported {name} to {project}.",
    greek: "Εισήχθη: {name} στο έργο {project}.",
  ),
  sharedSkill("Shared skill", greek: "Κοινόχρηστη δεξιότητα"),
  sharedAgent("Shared agent", greek: "Κοινόχρηστος πράκτορας");

  const LibraryPhrase(this.english, {this.greek});

  @override
  final String english;
  @override
  final String? greek;
}
