import "package:entoli_core/model/l10n/phrase.dart";

/// What the model and provider pages say.
enum ModelsPhrase with Phrase {
  llmSettings("LLM settings", greek: "Ρυθμίσεις LLM"),
  hardwareContextAndCaching(
    "Hardware, context and caching",
    greek: "Υλικό, συμφραζόμενα και προσωρινή αποθήκευση",
  ),
  textModels("Text models", greek: "Μοντέλα κειμένου"),
  thisBuildCarriesNoModel(
    "This build carries no model server. Run tool/linux/build-llama.sh and build again, and the catalog below is bundled into the app. Until then the better answer is already there: add Ollama or LM Studio under Providers, and everything they serve appears in the pickers.",
    greek:
        "Αυτή η έκδοση δεν περιλαμβάνει διακομιστή μοντέλων. Εκτελέστε το tool/linux/build-llama.sh και κάντε ξανά τη δόμηση, και ο παρακάτω κατάλογος θα ενσωματωθεί στην εφαρμογή. Μέχρι τότε υπάρχει ήδη μια καλύτερη λύση: προσθέστε το Ollama ή το LM Studio στους Παρόχους και ό,τι εξυπηρετούν εμφανίζεται στους επιλογείς.",
  ),
  runningModels("Running models", greek: "Μοντέλα σε λειτουργία"),
  sizeInMemory("{size} in memory", greek: "{size} στη μνήμη"),
  nothingLoaded("Nothing loaded", greek: "Δεν έχει φορτωθεί τίποτα"),
  theFirstChatToAsk(
    "The first chat to ask for one loads it.",
    greek: "Η πρώτη συνομιλία που θα ζητήσει ένα, το φορτώνει.",
  ),
  unloadAll("Unload all", greek: "Εκφόρτωση όλων"),
  freesWhatEveryLoadedModel(
    "Frees what every loaded model holds.",
    greek: "Ελευθερώνει όσα κρατά κάθε φορτωμένο μοντέλο.",
  ),
  modelLimitSize("Model limit {size}", greek: "Όριο μοντέλων {size}"),
  sharedRuntime("Shared runtime", greek: "Κοινό περιβάλλον εκτέλεσης"),
  ram("RAM", greek: "RAM"),
  graphicsMemory("Graphics memory", greek: "Μνήμη γραφικών"),
  appHeadroom("App headroom", greek: "Περιθώριο εφαρμογής"),
  prefillingName("Prefilling {name}…", greek: "Προφόρτωση {name}…"),
  warmingItsSystemPromptSo(
    "Warming its system prompt so the first chat starts sooner{pct}",
    greek:
        "Προθέρμανση της προτροπής συστήματος ώστε η πρώτη συνομιλία να ξεκινήσει πιο γρήγορα{pct}",
  ),
  unloadName("Unload {name}", greek: "Εκφόρτωση {name}"),
  loadingName("Loading {name}…", greek: "Φόρτωση {name}…"),
  aChatSentBeforeThis(
    "A chat sent before this finishes waits for it.",
    greek: "Μια συνομιλία που θα σταλεί πριν ολοκληρωθεί αυτό, περιμένει.",
  ),
  nTokensOfContext("{n} tokens of context", greek: "{n} token συμφραζομένων"),
  nTokensCached("{n} tokens cached", greek: "{n} token στην κρυφή μνήμη"),
  nameWouldNotLoad("{name} would not load", greek: "Το {name} δεν φορτώθηκε"),
  runLanguageModelsOfflineOn(
    "Run language models offline, on this device. Downloaded models appear under On-device in every model picker. They are stored outside the app's data and are not included in backups.",
    greek:
        "Εκτελέστε γλωσσικά μοντέλα χωρίς σύνδεση, σε αυτή τη συσκευή. Τα μοντέλα που έχετε κατεβάσει εμφανίζονται στην ενότητα «Στη συσκευή» κάθε επιλογέα μοντέλου. Αποθηκεύονται εκτός των δεδομένων της εφαρμογής και δεν περιλαμβάνονται στα αντίγραφα ασφαλείας.",
  ),
  noModelsFitThisDevices(
    "No models fit this device's hardware requirements",
    greek:
        "Κανένα μοντέλο δεν ταιριάζει στις απαιτήσεις υλικού αυτής της συσκευής",
  ),
  theSmallestNeedsSmallestThis(
    "The smallest needs {smallest}; this device allowed {allowed} when the app started.",
    greek:
        "Το μικρότερο χρειάζεται {smallest}· αυτή η συσκευή επέτρεψε {allowed} κατά την εκκίνηση της εφαρμογής.",
  ),
  addModel("Add model", greek: "Προσθήκη μοντέλου"),
  sizeToDownloadAgainIf(
    "{size} to download again if you want it back.",
    greek: "{size} για να το κατεβάσετε ξανά αν το θελήσετε πίσω.",
  ),
  multilingual("Multilingual", greek: "Πολύγλωσσο"),
  maxLLMsRunning(
    "Max LLMs running",
    greek: "Μέγιστος αριθμός LLM σε λειτουργία",
  ),
  oneAtATime("One at a time", greek: "Ένα κάθε φορά"),
  twoASmallModelNaming(
    "Two — a small model naming chats beside a large one answering them",
    greek:
        "Δύο — ένα μικρό μοντέλο που ονομάζει τις συνομιλίες δίπλα σε ένα μεγάλο που τις απαντά",
  ),
  context("Context", greek: "Συμφραζόμενα"),
  perModel("Per model", greek: "Ανά μοντέλο"),
  nTokens("{n} tokens", greek: "{n} token"),
  prefillThePrompt("Prefill the prompt", greek: "Προφόρτωση της προτροπής"),
  warmTheDefaultModelsSystem(
    "Warm the default model's system prompt in the background so the first chat starts sooner. Costs a few minutes of the processor when the model is set, and shows a notification while it runs.",
    greek:
        "Προθερμαίνει στο παρασκήνιο την προτροπή συστήματος του προεπιλεγμένου μοντέλου, ώστε η πρώτη συνομιλία να ξεκινά πιο γρήγορα. Κοστίζει λίγα λεπτά επεξεργαστή όταν οριστεί το μοντέλο και εμφανίζει ειδοποίηση όσο εκτελείται.",
  ),
  cachedPrompts("Cached prompts", greek: "Προτροπές στην κρυφή μνήμη"),
  keptAcrossEveryChatAnd(
    "Kept across every chat, and a turn writes one for each step it takes. The disk budget behind this may allow fewer.",
    greek:
        "Διατηρούνται σε όλες τις συνομιλίες και κάθε γύρος γράφει μία για κάθε βήμα του. Ο προϋπολογισμός δίσκου μπορεί να επιτρέπει λιγότερες.",
  ),
  nPrompts("{n} prompts", greek: "{n} προτροπές"),
  runsOn("Runs on", greek: "Εκτελείται σε"),
  looking("Looking…", greek: "Αναζήτηση…"),
  theCpuThisBuildFound(
    "The CPU. This build found no accelerator on this device.",
    greek: "Η CPU. Αυτή η έκδοση δεν βρήκε επιταχυντή σε αυτή τη συσκευή.",
  ),
  cpuCores("CPU cores", greek: "Πυρήνες CPU"),
  allN("all {n}", greek: "όλοι οι {n}"),
  allNCoresFewerIs(
    "All {n} cores. Fewer is slower but easier on the battery.",
    greek:
        "Όλοι οι {n} πυρήνες. Λιγότεροι σημαίνει πιο αργά αλλά πιο ήπια για την μπαταρία.",
  ),
  chosenOfNCores("{chosen} of {n} cores.", greek: "{chosen} από {n} πυρήνες."),
  link("Link", greek: "Σύνδεσμος"),
  toAGgufFileE(
    "To a .gguf file, e.g. a Hugging Face \"resolve\" link",
    greek: "Προς αρχείο .gguf, π.χ. σύνδεσμος «resolve» του Hugging Face",
  ),
  emptyTakesTheOneInside(
    "Empty takes the one inside the file",
    greek: "Αν μείνει κενό, χρησιμοποιείται αυτό μέσα στο αρχείο",
  ),
  parameters("Parameters", greek: "Παράμετροι"),
  asThePublisherWritesIt(
    "As the publisher writes it, e.g. 4B",
    greek: "Όπως το γράφει ο εκδότης, π.χ. 4B",
  ),
  licence("Licence", greek: "Άδεια χρήσης"),
  checkedBeforeTheFileIs(
    "Checked before the file is kept, where given",
    greek: "Ελέγχεται πριν διατηρηθεί το αρχείο, όταν δίνεται",
  ),
  saveAnyway("Save anyway", greek: "Αποθήκευση παρ' όλα αυτά"),
  whatTheModelListCalls(
    "What the model list calls it",
    greek: "Πώς το ονομάζει η λίστα μοντέλων",
  ),
  entoliNeedsAnAccessKey(
    "Entoli needs an access key from your {service} account to talk to it. Create one on {service}'s website, copy it, and paste it below.",
    greek:
        "Το Entoli χρειάζεται ένα κλειδί πρόσβασης από τον λογαριασμό σας στο {service} για να επικοινωνεί μαζί του. Δημιουργήστε ένα στον ιστότοπο του {service}, αντιγράψτε το και επικολλήστε το παρακάτω.",
  ),
  getAKeyFromService(
    "Get a key from {service}",
    greek: "Λήψη κλειδιού από το {service}",
  ),
  accessKey("Access key", greek: "Κλειδί πρόσβασης"),
  leaveEmptyToKeepTheKey(
    "Leave empty to keep the key you saved",
    greek: "Αφήστε κενό για να κρατήσετε το κλειδί που αποθηκεύσατε",
  ),
  keptPrivateOnThisDevice(
    "Kept private on this device",
    greek: "Παραμένει ιδιωτικό σε αυτή τη συσκευή",
  ),
  serviceSPrivacyPolicy(
    "{service}'s privacy policy",
    greek: "Πολιτική απορρήτου του {service}",
  ),
  serviceRunsOnThisComputer(
    "{service} runs on this computer, so there is nothing to type. Start {service} before you chat.",
    greek:
        "Το {service} εκτελείται σε αυτόν τον υπολογιστή, οπότε δεν χρειάζεται να πληκτρολογήσετε τίποτα. Ξεκινήστε το {service} πριν συνομιλήσετε.",
  ),
  api("API", greek: "API"),
  openAICompatible("OpenAI-compatible", greek: "Συμβατό με OpenAI"),
  anthropic("Anthropic", greek: "Anthropic"),
  removeSavedKey("Remove saved key", greek: "Αφαίρεση αποθηκευμένου κλειδιού"),
  advanced("Advanced", greek: "Για προχωρημένους"),
  osKeyring("OS keyring", greek: "Κλειδοθήκη του λειτουργικού"),
  appSecretStore("app secret store", greek: "αποθήκη μυστικών της εφαρμογής"),
  baseUrl("Base URL", greek: "Βασική διεύθυνση URL"),
  theVersionedRootEG(
    "The versioned root, e.g. https://api.openai.com/v1",
    greek: "Η ρίζα με έκδοση, π.χ. https://api.openai.com/v1",
  ),
  apiKey("API key", greek: "Κλειδί API"),
  leaveEmptyToKeepTheStored(
    "Leave empty to keep the stored key",
    greek: "Αφήστε κενό για να κρατήσετε το αποθηκευμένο κλειδί",
  ),
  storedInTheStore("Stored in the {store}", greek: "Αποθηκεύεται στην {store}"),
  leaveEmptyToReadEnv(
    "Leave empty to read \${env} from the environment",
    greek: "Αφήστε κενό για ανάγνωση του \${env} από το περιβάλλον",
  ),
  withTheAccessKeyLeft(
    "With the access key left empty, \${env} is read from the environment.",
    greek:
        "Αν το κλειδί πρόσβασης μείνει κενό, το \${env} διαβάζεται από το περιβάλλον.",
  ),
  modelsEndpoint("Models endpoint", greek: "Σημείο πρόσβασης μοντέλων"),
  emptyListsTheModelsModels(
    "Empty lists the models models.dev has for it. Filled, lists this endpoint's instead, e.g. http://localhost:11434/v1/models.",
    greek:
        "Αν μείνει κενό, εμφανίζει τα μοντέλα που έχει το models.dev γι' αυτό. Αν συμπληρωθεί, εμφανίζει αντί γι' αυτά τα μοντέλα αυτού του σημείου πρόσβασης, π.χ. http://localhost:11434/v1/models.",
  ),
  providerId("Provider ID", greek: "Αναγνωριστικό παρόχου"),
  itsIdOnModelsDev(
    "Its id on models.dev, which lists its models when the models endpoint is empty, e.g. google. Empty matches it by base URL.",
    greek:
        "Το αναγνωριστικό του στο models.dev, που εμφανίζει τα μοντέλα του όταν το σημείο πρόσβασης μοντέλων είναι κενό, π.χ. google. Αν μείνει κενό, αντιστοιχίζεται με τη βασική διεύθυνση URL.",
  ),
  useThisProgram("Use this program", greek: "Χρήση αυτού του προγράμματος"),
  executable("Executable", greek: "Εκτελέσιμο"),
  emptyRunsCommandFromPath(
    "Empty runs {command} from PATH",
    greek: "Αν μείνει κενό, εκτελείται το {command} από το PATH",
  ),
  chooseAFile("Choose a file", greek: "Επιλογή αρχείου"),
  whatTheProgramRunsWith(
    "What the program runs with, over the app's own.",
    greek:
        "Με ποιο περιβάλλον εκτελείται το πρόγραμμα, επάνω από αυτό της εφαρμογής.",
  ),
  addProvider("Add provider", greek: "Προσθήκη παρόχου"),
  noProviderIsAllOf(
    "No provider is all of these.",
    greek: "Κανένας πάροχος δεν τα πληροί όλα αυτά.",
  ),
  untickAFilterToSee(
    "Untick a filter to see more.",
    greek: "Αποεπιλέξτε ένα φίλτρο για να δείτε περισσότερα.",
  ),
  customEndpoint("Custom endpoint", greek: "Προσαρμοσμένο σημείο πρόσβασης"),
  freeTierTrainsOnPrompts(
    "Free tier trains on prompts",
    greek: "Η δωρεάν βαθμίδα εκπαιδεύεται με τις προτροπές",
  ),
  freeTierTermsUnclear(
    "Free tier terms unclear",
    greek: "Οι όροι της δωρεάν βαθμίδας είναι ασαφείς",
  ),
  trainingDependsOnTheModel(
    "Training depends on the model",
    greek: "Η εκπαίδευση εξαρτάται από το μοντέλο",
  ),
  providerSFreeTierIs(
    "{provider}'s free tier is not private",
    greek: "Η δωρεάν βαθμίδα του {provider} δεν είναι ιδιωτική",
  ),
  readTheirTerms("Read their terms", greek: "Διαβάστε τους όρους τους"),
  iUnderstandAddIt("I understand, add it", greek: "Κατανοώ, προσθήκη"),
  noneYetTheAgentCannot(
    "None yet. The agent cannot answer until one is added.",
    greek:
        "Κανένας ακόμη. Ο πράκτορας δεν μπορεί να απαντήσει μέχρι να προστεθεί ένας.",
  ),
  whereTheModelsComeFrom(
    "Where the models come from. Each is an endpoint, a key, and the models it offers.",
    greek:
        "Από πού προέρχονται τα μοντέλα. Κάθε πάροχος είναι ένα σημείο πρόσβασης, ένα κλειδί και τα μοντέλα που προσφέρει.",
  ),
  entoliWorksWithBothPrivacy(
    "Entoli works with both privacy-respecting and other providers. We recommend Ollama Cloud: it does not keep or train on your prompts and outputs.",
    greek:
        "Το Entoli λειτουργεί τόσο με παρόχους που σέβονται το απόρρητο όσο και με άλλους. Προτείνουμε το Ollama Cloud: δεν διατηρεί ούτε εκπαιδεύεται με τις προτροπές και τα αποτελέσματά σας.",
  ),
  signUp("Sign up", greek: "Εγγραφή"),
  ollamaCloudPrivacyPolicy(
    "Ollama Cloud privacy policy",
    greek: "Πολιτική απορρήτου του Ollama Cloud",
  ),
  alreadyHaveAKey("Already have a key?", greek: "Έχετε ήδη κλειδί;"),
  ollamaApiKey("Ollama API key", greek: "Κλειδί API του Ollama"),
  addOllamaCloud("Add Ollama Cloud", greek: "Προσθήκη του Ollama Cloud"),
  itsSignInOnThis(
    "Its sign-in on this device goes with it, and anything set to its models falls back to the default.",
    greek:
        "Η σύνδεσή του σε αυτή τη συσκευή αφαιρείται μαζί του και ό,τι έχει οριστεί στα μοντέλα του επιστρέφει στην προεπιλογή.",
  ),
  itsSavedKeyGoesWith(
    "Its saved key goes with it, and anything set to its models falls back to the default.",
    greek:
        "Το αποθηκευμένο κλειδί του αφαιρείται μαζί του και ό,τι έχει οριστεί στα μοντέλα του επιστρέφει στην προεπιλογή.",
  ),
  anythingSetToItsModels(
    "Anything set to its models falls back to the default.",
    greek: "Ό,τι έχει οριστεί στα μοντέλα του επιστρέφει στην προεπιλογή.",
  ),
  thisProviderIsNotSaved(
    "This provider is not saved yet.",
    greek: "Αυτός ο πάροχος δεν έχει αποθηκευτεί ακόμη.",
  ),
  noProviderOpen(
    "No provider open",
    greek: "Δεν είναι ανοιχτός κανένας πάροχος",
  ),
  pickAProviderInThe(
    "Pick a provider in the sidebar, or add one.",
    greek: "Επιλέξτε έναν πάροχο στην πλαϊνή στήλη ή προσθέστε έναν.",
  ),
  newProvider("New provider", greek: "Νέος πάροχος"),
  notSaved("Not saved", greek: "Δεν αποθηκεύτηκε"),
  triggersOnThisDevice(
    "A trigger sends its prompt to a chat: at a time you pick, after a countdown, or when a file changes. A schedule fires even when the app is closed; a countdown or a file change needs it running.",
    greek:
        "Ένα έναυσμα στέλνει την προτροπή του σε μια συνομιλία: τη στιγμή που θα επιλέξετε, μετά από αντίστροφη μέτρηση ή όταν αλλάξει ένα αρχείο. Ένα πρόγραμμα ενεργοποιείται ακόμη και όταν η εφαρμογή είναι κλειστή· η αντίστροφη μέτρηση και η αλλαγή αρχείου απαιτούν να εκτελείται.",
  ),
  triggersDescription(
    "A trigger sends its prompt to a chat: at a time you pick, after a countdown, or when a file changes. The app has to be running for one to fire; one missed while it was closed is caught up at the next launch.",
    greek:
        "Ένα έναυσμα στέλνει την προτροπή του σε μια συνομιλία: τη στιγμή που θα επιλέξετε, μετά από αντίστροφη μέτρηση ή όταν αλλάξει ένα αρχείο. Η εφαρμογή πρέπει να εκτελείται για να ενεργοποιηθεί ένα· όποιο χάθηκε ενώ ήταν κλειστή εκτελείται στην επόμενη εκκίνηση.",
  ),
  notificationsAreOff(
    "Notifications are off",
    greek: "Οι ειδοποιήσεις είναι απενεργοποιημένες",
  ),
  allowThemToSeeWhen(
    "Allow them to see when a trigger finishes.",
    greek: "Επιτρέψτε τες για να βλέπετε πότε ολοκληρώνεται ένα έναυσμα.",
  ),
  exactTimesAreNotGranted(
    "Exact times are not granted",
    greek: "Δεν έχουν δοθεί ακριβείς ώρες",
  ),
  withoutThemAScheduleMay(
    "Without them a schedule may fire minutes late, and its turn can be cut short while the app is closed.",
    greek:
        "Χωρίς αυτές ένα πρόγραμμα μπορεί να ενεργοποιηθεί με καθυστέρηση λεπτών και ο γύρος του μπορεί να διακοπεί όσο η εφαρμογή είναι κλειστή.",
  ),
  addTrigger("Add trigger", greek: "Προσθήκη εναύσματος"),
  throwAwayTheEditsTo(
    "Throw away the edits to this trigger?",
    greek: "Να απορριφθούν οι αλλαγές σε αυτό το έναυσμα;",
  ),
  newTrigger("New trigger", greek: "Νέο έναυσμα"),
  editTrigger("Edit trigger", greek: "Επεξεργασία εναύσματος"),
  deleteTrigger("Delete trigger", greek: "Διαγραφή εναύσματος"),
  thisTriggerWasSetBy(
    "This trigger was set by the agent in its chat. Switch it off or delete it; the prompt is the conversation's.",
    greek:
        "Αυτό το έναυσμα ορίστηκε από τον πράκτορα στη συνομιλία του. Απενεργοποιήστε το ή διαγράψτε το· η προτροπή ανήκει στη συνομιλία.",
  ),
  when("When", greek: "Πότε"),
  time("Time", greek: "Ώρα"),
  countdown("Countdown", greek: "Αντίστροφη μέτρηση"),
  whatShouldTheAgentDo(
    "What should the agent do?",
    greek: "Τι πρέπει να κάνει ο πράκτορας;",
  ),
  addressTo("Address to", greek: "Παραλήπτης"),
  theWholeRoom("The whole room", greek: "Ολόκληρη η ομάδα"),
  memberDeleted("@{member} (deleted)", greek: "@{member} (διαγράφηκε)"),
  thisAgentNoLongerExists(
    "This agent no longer exists; a fire will reach the whole room.",
    greek:
        "Αυτός ο πράκτορας δεν υπάρχει πια· η ενεργοποίηση θα φτάσει σε ολόκληρη την ομάδα.",
  ),
  repeat("Repeat", greek: "Επανάληψη"),
  fromBeingSaved("From being saved", greek: "Από την αποθήκευση"),
  minutes("Minutes", greek: "Λεπτά"),
  setACountdownOfAt(
    "Set a countdown of at least a minute.",
    greek: "Ορίστε αντίστροφη μέτρηση τουλάχιστον ενός λεπτού.",
  ),
  deleteThisTrigger(
    "Delete this trigger?",
    greek: "Να διαγραφεί αυτό το έναυσμα;",
  ),
  pathToWatch("Path to watch", greek: "Διαδρομή προς παρακολούθηση"),
  buildLogOrProjectNotes(
    "build.log, or project:notes/",
    greek: "build.log ή project:notes/",
  ),
  addPath("Add path", greek: "Προσθήκη διαδρομής"),
  removePath("Remove path", greek: "Αφαίρεση διαδρομής"),
  fireOn("Fire on", greek: "Ενεργοποίηση σε"),
  signInToPlan("Sign in to {plan}", greek: "Σύνδεση στο {plan}"),
  installingName("Installing {name}…", greek: "Εγκατάσταση του {name}…"),
  startingTheSignIn("Starting the sign-in…", greek: "Έναρξη σύνδεσης…"),
  finishingTheSignIn("Finishing the sign-in…", greek: "Ολοκλήρωση σύνδεσης…"),
  theSignInDidNot(
    "The sign-in did not finish.",
    greek: "Η σύνδεση δεν ολοκληρώθηκε.",
  ),
  checkingWhetherYouAreSigned(
    "Checking whether you are signed in…",
    greek: "Έλεγχος αν έχετε συνδεθεί…",
  ),
  signInWithYourPlan(
    "Sign in with your {plan} account in your browser. This window carries on by itself once you have.",
    greek:
        "Συνδεθείτε με τον λογαριασμό σας στο {plan} στο πρόγραμμα περιήγησης. Αυτό το παράθυρο συνεχίζει μόνο του μόλις το κάνετε.",
  ),
  openTheSignInPage(
    "Open the sign-in page",
    greek: "Άνοιγμα της σελίδας σύνδεσης",
  ),
  copyTheLink("Copy the link", greek: "Αντιγραφή του συνδέσμου"),
  ifThePageShowsA(
    "If the page shows a code instead, paste it here.",
    greek: "Αν η σελίδα εμφανίζει έναν κωδικό, επικολλήστε τον εδώ.",
  ),
  code("Code", greek: "Κωδικός"),
  sendTheCode("Send the code", greek: "Αποστολή του κωδικού"),
  signedInToYourPlan(
    "Signed in to your {plan} account",
    greek: "Έχετε συνδεθεί στον λογαριασμό σας στο {plan}",
  ),
  signInAgain("Sign in again", greek: "Νέα σύνδεση"),
  notSignedIn("Not signed in", greek: "Δεν έχετε συνδεθεί"),
  signIn("Sign in", greek: "Σύνδεση"),
  checkingTheSignIn("Checking the sign-in…", greek: "Έλεγχος της σύνδεσης…"),
  unpacking("Unpacking…", greek: "Αποσυμπίεση…"),
  receivedOfTotal("{received} of {total}", greek: "{received} από {total}"),
  downloading("Downloading…", greek: "Λήψη…"),
  nothingDownloadedYet(
    "Nothing downloaded yet.",
    greek: "Δεν έχει γίνει λήψη τίποτα ακόμη.",
  ),
  nParams("{n} params", greek: "{n} παράμετροι"),
  nContext("{n} context", greek: "{n} συμφραζόμενα"),
  nVoice("{n} voice", greek: "{n} φωνή"),
  nVoices("{n} voices", greek: "{n} φωνές"),
  editModel("Edit model", greek: "Επεξεργασία μοντέλου"),
  forAModelModelsDev(
    "For a model models.dev does not list: a fine-tune, a private deployment. Entoli trusts what you enter here, so take it from the provider's documentation.",
    greek:
        "Για ένα μοντέλο που δεν εμφανίζει το models.dev: μια βελτιστοποιημένη εκδοχή ή μια ιδιωτική εγκατάσταση. Το Entoli εμπιστεύεται όσα εισαγάγετε εδώ, γι' αυτό πάρτε τα από την τεκμηρίωση του παρόχου.",
  ),
  provider("Provider", greek: "Πάροχος"),
  modelId("Model id", greek: "Αναγνωριστικό μοντέλου"),
  exactlyAsTheProvidersApi(
    "Exactly as the provider's API names it",
    greek: "Ακριβώς όπως το ονομάζει το API του παρόχου",
  ),
  displayNameOptional(
    "Display name (optional)",
    greek: "Εμφανιζόμενο όνομα (προαιρετικό)",
  ),
  contextWindow("Context window", greek: "Παράθυρο συμφραζομένων"),
  tokens("Tokens", greek: "Token"),
  maxOutput("Max output", greek: "Μέγιστη έξοδος"),
  inputPrice("Input price", greek: "Τιμή εισόδου"),
  perMillionTokens("\$ per million tokens", greek: "\$ ανά εκατομμύριο token"),
  outputPrice("Output price", greek: "Τιμή εξόδου"),
  itIs("It is", greek: "Είναι"),
  transcribes("Transcribes", greek: "Μεταγράφει"),
  speaks("Speaks", greek: "Μιλά"),
  calledAtAudioTranscriptionsFor(
    "Called at /audio/transcriptions, for voice mode's listening.",
    greek:
        "Καλείται στο /audio/transcriptions, για την ακρόαση της φωνητικής λειτουργίας.",
  ),
  calledAtAudioSpeechFor(
    "Called at /audio/speech, for voice mode's speaking.",
    greek:
        "Καλείται στο /audio/speech, για την ομιλία της φωνητικής λειτουργίας.",
  ),
  whatItCanDo("What it can do", greek: "Τι μπορεί να κάνει"),
  withoutToolCallingItIs(
    "Without tool calling it is not offered for chats.",
    greek: "Χωρίς κλήση εργαλείων δεν προσφέρεται για συνομιλίες.",
  ),
  itWillNotBeOffered(
    "It will not be offered as an image model unless it makes images.",
    greek: "Δεν θα προσφέρεται ως μοντέλο εικόνων αν δεν δημιουργεί εικόνες.",
  ),
  couldNotReachModelsDev(
    "Could not reach models.dev.",
    greek: "Δεν ήταν δυνατή η σύνδεση με το models.dev.",
  ),
  itIsNoLongerOffered(
    "It is no longer offered for {provider}. A model already picked keeps its id until another is picked.",
    greek:
        "Δεν προσφέρεται πια για τον πάροχο {provider}. Ένα μοντέλο που έχει ήδη επιλεγεί κρατά το αναγνωριστικό του μέχρι να επιλεγεί άλλο.",
  ),
  refreshModels("Refresh models", greek: "Ανανέωση μοντέλων"),
  searchNModels("Search {n} models", greek: "Αναζήτηση σε {n} μοντέλα"),
  reasoning("Reasoning", greek: "Συλλογισμός"),
  seesImages("Sees images", greek: "Βλέπει εικόνες"),
  onlyTheDefaultModelsFor(
    "Only the default models for now",
    greek: "Προς το παρόν μόνο τα προεπιλεγμένα μοντέλα",
  ),
  theFullCatalogComesFrom(
    "The full catalog comes from models.dev and arrives the next time Entoli is online.",
    greek:
        "Ο πλήρης κατάλογος προέρχεται από το models.dev και φτάνει την επόμενη φορά που το Entoli θα είναι συνδεδεμένο.",
  ),
  quickPicks("Quick picks", greek: "Γρήγορες επιλογές"),
  favourites("Favourites", greek: "Αγαπημένα"),
  removeFromFavourites(
    "Remove from favourites",
    greek: "Αφαίρεση από τα αγαπημένα",
  ),
  addToFavourites("Add to favourites", greek: "Προσθήκη στα αγαπημένα"),
  modelOptions("Model options", greek: "Επιλογές μοντέλου"),
  makesImages("Makes images", greek: "Δημιουργεί εικόνες"),
  addedByYou("Added by you", greek: "Προστέθηκε από εσάς"),
  nModel("{n} model", greek: "{n} μοντέλο"),
  nModels("{n} models", greek: "{n} μοντέλα"),
  providerDefaultModel(
    "{provider} - Default ({model})",
    greek: "{provider} - Προεπιλογή ({model})",
  ),
  installing("Installing…", greek: "Εγκατάσταση…"),
  installTo("Install to", greek: "Εγκατάσταση σε"),
  global("Global", greek: "Καθολικό"),
  theAppDefault("the app default", greek: "η προεπιλογή της εφαρμογής"),
  providerDefault("{provider} - Default", greek: "{provider} - Προεπιλογή"),
  noModelMatches("No model matches", greek: "Κανένα μοντέλο δεν ταιριάζει"),
  addAProviderInSettings(
    "Add a provider in Settings > Providers to see its models.",
    greek:
        "Προσθέστε έναν πάροχο στις Ρυθμίσεις > Πάροχοι για να δείτε τα μοντέλα του.",
  ),
  notEveryModelIsIn(
    "Not every model is in the catalog. A fine-tune or a private deployment can be added by hand.",
    greek:
        "Δεν υπάρχουν όλα τα μοντέλα στον κατάλογο. Μια βελτιστοποιημένη εκδοχή ή μια ιδιωτική εγκατάσταση μπορεί να προστεθεί με το χέρι.",
  ),
  nameDefault("{name} ({default})", greek: "{name} ({default})"),
  usingName("Using {name}", greek: "Χρήση του {name}"),
  selectNewModel("Select New Model", greek: "Επιλέξτε νέο μοντέλο"),
  chooseAnImageModel(
    "Choose an image model",
    greek: "Επιλογή μοντέλου εικόνων",
  ),
  chooseATranscriptionModel(
    "Choose a transcription model",
    greek: "Επιλογή μοντέλου μεταγραφής",
  ),
  chooseASpeechModel(
    "Choose a speech model",
    greek: "Επιλογή μοντέλου ομιλίας",
  ),
  chooseAModel("Choose a model", greek: "Επιλογή μοντέλου"),
  noImageModels("No image models", greek: "Κανένα μοντέλο εικόνων"),
  noTranscriptionModels(
    "No transcription models",
    greek: "Κανένα μοντέλο μεταγραφής",
  ),
  noSpeechModels("No speech models", greek: "Κανένα μοντέλο ομιλίας"),
  noneOfYourProvidersMakes(
    "None of your providers makes images. OpenAI, Google and OpenRouter do: add one in Settings > Providers.",
    greek:
        "Κανένας από τους παρόχους σας δεν δημιουργεί εικόνες. Το OpenAI, η Google και το OpenRouter το κάνουν: προσθέστε έναν στις Ρυθμίσεις > Πάροχοι.",
  ),
  nothingHereCanListenYet(
    "Nothing here can listen yet. Download a model in Settings > On-device, or add a provider with one: Groq has Whisper, and OpenAI's whisper-1 can be added by hand.",
    greek:
        "Τίποτα εδώ δεν μπορεί να ακούσει ακόμη. Κατεβάστε ένα μοντέλο στις Ρυθμίσεις > Στη συσκευή ή προσθέστε πάροχο που έχει: το Groq διαθέτει Whisper και το whisper-1 του OpenAI μπορεί να προστεθεί με το χέρι.",
  ),
  nothingHereCanSpeakYet(
    "Nothing here can speak yet. Download a model in Settings > On-device, or add a provider with one: Groq and Google have them, and OpenAI's tts-1 can be added by hand.",
    greek:
        "Τίποτα εδώ δεν μπορεί να μιλήσει ακόμη. Κατεβάστε ένα μοντέλο στις Ρυθμίσεις > Στη συσκευή ή προσθέστε πάροχο που έχει: το Groq και η Google διαθέτουν, και το tts-1 του OpenAI μπορεί να προστεθεί με το χέρι.",
  ),
  notANumber("Not a number", greek: "Δεν είναι αριθμός"),
  answering("Answering", greek: "Απαντά"),
  answeringOnTheCpu("Answering on the CPU", greek: "Απαντά στην CPU"),
  answeringOnTheDeviceName(
    "Answering on the {device} ({name})",
    greek: "Απαντά στο {device} ({name})",
  ),
  itIsLoadedRightNow(
    "It is loaded right now. It stops answering, and chats pinned to it have nothing to run until another model is picked.",
    greek:
        "Είναι φορτωμένο αυτή τη στιγμή. Σταματά να απαντά και οι συνομιλίες που έχουν καρφιτσωθεί σε αυτό δεν έχουν τι να εκτελέσουν μέχρι να επιλεγεί άλλο μοντέλο.",
  ),
  chatsPinnedToItHave(
    "Chats pinned to it have nothing to run until another model is picked.",
    greek:
        "Οι συνομιλίες που έχουν καρφιτσωθεί σε αυτό δεν έχουν τι να εκτελέσουν μέχρι να επιλεγεί άλλο μοντέλο.",
  ),
  itCanBeDownloadedAgain(
    "It can be downloaded again.",
    greek: "Μπορεί να ληφθεί ξανά.",
  ),
  aLinkStartingWithHttps(
    "A link starting with https://",
    greek: "Ένας σύνδεσμος που ξεκινά με https://",
  ),
  sha256Hint("64 hexadecimal characters", greek: "64 δεκαεξαδικοί χαρακτήρες"),
  connectName("Connect {name}", greek: "Σύνδεση με το {name}"),
  theProvider("The provider", greek: "Ο πάροχος"),
  anotherProviderIsCalledName(
    "Another provider is called {name}",
    greek: "Υπάρχει ήδη άλλος πάροχος με το όνομα «{name}»",
  ),
  providerDidNotAcceptThis(
    "{provider} did not accept this key. Check it was copied whole.",
    greek:
        "Το {provider} δεν αποδέχτηκε αυτό το κλειδί. Βεβαιωθείτε ότι αντιγράφηκε ολόκληρο.",
  ),
  theProviderDidNotAccept(
    "The provider did not accept this key. Check it was copied whole.",
    greek:
        "Ο πάροχος δεν αποδέχτηκε αυτό το κλειδί. Βεβαιωθείτε ότι αντιγράφηκε ολόκληρο.",
  ),
  onThisComputer("On this computer", greek: "Σε αυτόν τον υπολογιστή"),
  connected("Connected", greek: "Συνδέθηκε"),
  needsAKey("Needs a key", greek: "Χρειάζεται κλειδί"),
  writeThePromptFirst(
    "Write the prompt first.",
    greek: "Γράψτε πρώτα την προτροπή.",
  ),
  pickATimeInThe(
    "Pick a time in the future.",
    greek: "Επιλέξτε μια ώρα στο μέλλον.",
  ),
  nameAtLeastOnePath(
    "Name at least one path to watch.",
    greek: "Ορίστε τουλάχιστον μία διαδρομή προς παρακολούθηση.",
  ),
  pickWhatAChangeIs(
    "Pick what a change is — with nothing picked it would never fire.",
    greek:
        "Επιλέξτε τι θεωρείται αλλαγή — χωρίς καμία επιλογή δεν θα ενεργοποιούνταν ποτέ.",
  ),
  approxWhen("approx. {when}", greek: "περίπου {when}"),
  filePaths("File: {paths}", greek: "Αρχείο: {paths}"),
  setByTheAgent("Set by the agent", greek: "Ορίστηκε από τον πράκτορα"),
  neverFired("Never fired", greek: "Δεν έχει ενεργοποιηθεί ποτέ"),
  lastFiredDate("Last fired {date}", greek: "Τελευταία ενεργοποίηση: {date}"),
  runsNameOnThisComputer(
    "Runs {name} on this computer, signed in as it already is. Its own tools are off; it uses Entoli's.",
    greek:
        "Εκτελεί το {name} σε αυτόν τον υπολογιστή, με τη σύνδεση που έχει ήδη. Τα δικά του εργαλεία είναι απενεργοποιημένα· χρησιμοποιεί αυτά του Entoli.",
  ),
  usesYourPlanAccount(
    "Uses your {plan} account",
    greek: "Χρησιμοποιεί τον λογαριασμό σας στο {plan}",
  ),
  speechRecognition("Speech recognition", greek: "Αναγνώριση ομιλίας"),
  transcribeSpeechInVoiceMode(
    "Transcribe speech in voice mode, on this device. Larger models are more accurate but slower.",
    greek:
        "Μεταγράφει την ομιλία στη φωνητική λειτουργία, σε αυτή τη συσκευή. Τα μεγαλύτερα μοντέλα είναι πιο ακριβή αλλά πιο αργά.",
  ),
  speechSynthesis("Speech synthesis", greek: "Σύνθεση ομιλίας"),
  readRepliesAloudInVoice(
    "Read replies aloud, in voice mode or on request, on this device.",
    greek:
        "Διαβάζει τις απαντήσεις φωναχτά, στη φωνητική λειτουργία ή κατόπιν αιτήματος, σε αυτή τη συσκευή.",
  ),
  toolCalling("Tool calling", greek: "Κλήση εργαλείων"),
  requiredForAgenticUseWithout(
    "Required for agentic use: without it, the model is not offered for chats",
    greek:
        "Απαραίτητη για χρήση ως πράκτορας: χωρίς αυτήν το μοντέλο δεν προσφέρεται για συνομιλίες",
  ),
  imagesAreSentToIt(
    "Images are sent to it rather than named",
    greek: "Οι εικόνες στέλνονται σε αυτό αντί να κατονομάζονται",
  ),
  readsPDFs("Reads PDFs", greek: "Διαβάζει PDF"),
  pDFsAreSentToIt(
    "PDFs are sent to it, where the provider takes them",
    greek: "Τα PDF στέλνονται σε αυτό, όπου τα δέχεται ο πάροχος",
  ),
  monthlySpend("Monthly spend", greek: "Μηνιαία δαπάνη"),
  usageLimit("Usage limit", greek: "Όριο χρήσης"),
  fiveHour("5-hour", greek: "5ωρη");

  const ModelsPhrase(this.english, {this.greek});

  @override
  final String english;
  @override
  final String? greek;
}
