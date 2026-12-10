/// Settings: models, providers and triggers.
const greekModels = <String, String>{
  "LLM settings": "Ρυθμίσεις LLM",
  "Hardware, context and caching":
      "Υλικό, συμφραζόμενα και προσωρινή αποθήκευση",
  "Text models": "Μοντέλα κειμένου",
  "This build carries no model server. Run tool/linux/build-llama.sh and build again, and the catalog below is bundled into the app. Until then the better answer is already there: add Ollama or LM Studio under Providers, and everything they serve appears in the pickers.":
      "Αυτή η έκδοση δεν περιλαμβάνει διακομιστή μοντέλων. Εκτελέστε το tool/linux/build-llama.sh και κάντε ξανά τη δόμηση, και ο παρακάτω κατάλογος θα ενσωματωθεί στην εφαρμογή. Μέχρι τότε υπάρχει ήδη μια καλύτερη λύση: προσθέστε το Ollama ή το LM Studio στους Παρόχους και ό,τι εξυπηρετούν εμφανίζεται στους επιλογείς.",
  "Running models": "Μοντέλα σε λειτουργία",
  "{size} in memory": "{size} στη μνήμη",
  "Nothing loaded": "Δεν έχει φορτωθεί τίποτα",
  "The first chat to ask for one loads it.":
      "Η πρώτη συνομιλία που θα ζητήσει ένα, το φορτώνει.",
  "Unload all": "Εκφόρτωση όλων",
  "Frees what every loaded model holds.":
      "Ελευθερώνει όσα κρατά κάθε φορτωμένο μοντέλο.",
  "Model limit {size}": "Όριο μοντέλων {size}",
  "Shared runtime": "Κοινό περιβάλλον εκτέλεσης",
  "RAM": "RAM",
  "Graphics memory": "Μνήμη γραφικών",
  "App headroom": "Περιθώριο εφαρμογής",
  "Prefilling {name}…": "Προφόρτωση {name}…",
  "Warming its system prompt so the first chat starts sooner{pct}":
      "Προθέρμανση της προτροπής συστήματος ώστε η πρώτη συνομιλία να ξεκινήσει πιο γρήγορα{pct}",
  "Unload {name}": "Εκφόρτωση {name}",
  "Loading {name}…": "Φόρτωση {name}…",
  "A chat sent before this finishes waits for it.":
      "Μια συνομιλία που θα σταλεί πριν ολοκληρωθεί αυτό, περιμένει.",
  "{n} tokens of context": "{n} token συμφραζομένων",
  "{n} tokens cached": "{n} token στην κρυφή μνήμη",
  "{name} would not load": "Το {name} δεν φορτώθηκε",
  "Run language models offline, on this device. Downloaded models appear under On-device in every model picker. They are stored outside the app's data and are not included in backups.":
      "Εκτελέστε γλωσσικά μοντέλα χωρίς σύνδεση, σε αυτή τη συσκευή. Τα μοντέλα που έχετε κατεβάσει εμφανίζονται στην ενότητα «Στη συσκευή» κάθε επιλογέα μοντέλου. Αποθηκεύονται εκτός των δεδομένων της εφαρμογής και δεν περιλαμβάνονται στα αντίγραφα ασφαλείας.",
  "No models fit this device's hardware requirements":
      "Κανένα μοντέλο δεν ταιριάζει στις απαιτήσεις υλικού αυτής της συσκευής",
  "The smallest needs {smallest}; this device allowed {allowed} when the app started.":
      "Το μικρότερο χρειάζεται {smallest}· αυτή η συσκευή επέτρεψε {allowed} κατά την εκκίνηση της εφαρμογής.",
  "Add model": "Προσθήκη μοντέλου",
  "{size} to download again if you want it back.":
      "{size} για να το κατεβάσετε ξανά αν το θελήσετε πίσω.",
  "Multilingual": "Πολύγλωσσο",
  "Max LLMs running": "Μέγιστος αριθμός LLM σε λειτουργία",
  "One at a time": "Ένα κάθε φορά",
  "Two — a small model naming chats beside a large one answering them":
      "Δύο — ένα μικρό μοντέλο που ονομάζει τις συνομιλίες δίπλα σε ένα μεγάλο που τις απαντά",
  "Context": "Συμφραζόμενα",
  "Per model": "Ανά μοντέλο",
  "{n} tokens": "{n} token",
  "Prefill the prompt": "Προφόρτωση της προτροπής",
  "Warm the default model's system prompt in the background so the first chat starts sooner. Costs a few minutes of the processor when the model is set, and shows a notification while it runs.":
      "Προθερμαίνει στο παρασκήνιο την προτροπή συστήματος του προεπιλεγμένου μοντέλου, ώστε η πρώτη συνομιλία να ξεκινά πιο γρήγορα. Κοστίζει λίγα λεπτά επεξεργαστή όταν οριστεί το μοντέλο και εμφανίζει ειδοποίηση όσο εκτελείται.",
  "Cached prompts": "Προτροπές στην κρυφή μνήμη",
  "Kept across every chat, and a turn writes one for each step it takes. The disk budget behind this may allow fewer.":
      "Διατηρούνται σε όλες τις συνομιλίες και κάθε γύρος γράφει μία για κάθε βήμα του. Ο προϋπολογισμός δίσκου μπορεί να επιτρέπει λιγότερες.",
  "{n} prompts": "{n} προτροπές",
  "Runs on": "Εκτελείται σε",
  "Looking…": "Αναζήτηση…",
  "The CPU. This build found no accelerator on this device.":
      "Η CPU. Αυτή η έκδοση δεν βρήκε επιταχυντή σε αυτή τη συσκευή.",
  "CPU cores": "Πυρήνες CPU",
  "all {n}": "όλοι οι {n}",
  "All {n} cores. Fewer is slower but easier on the battery.":
      "Όλοι οι {n} πυρήνες. Λιγότεροι σημαίνει πιο αργά αλλά πιο ήπια για την μπαταρία.",
  "{chosen} of {n} cores.": "{chosen} από {n} πυρήνες.",
  "Link": "Σύνδεσμος",
  "To a .gguf file, e.g. a Hugging Face \"resolve\" link":
      "Προς αρχείο .gguf, π.χ. σύνδεσμος «resolve» του Hugging Face",
  "Empty takes the one inside the file":
      "Αν μείνει κενό, χρησιμοποιείται αυτό μέσα στο αρχείο",
  "Parameters": "Παράμετροι",
  "As the publisher writes it, e.g. 4B": "Όπως το γράφει ο εκδότης, π.χ. 4B",
  "Licence": "Άδεια χρήσης",
  "Checked before the file is kept, where given":
      "Ελέγχεται πριν διατηρηθεί το αρχείο, όταν δίνεται",
  "Save anyway": "Αποθήκευση παρ' όλα αυτά",
  "What the model list calls it": "Πώς το ονομάζει η λίστα μοντέλων",
  "Entoli needs an access key from your {service} account to talk to it. Create one on {service}'s website, copy it, and paste it below.":
      "Το Entoli χρειάζεται ένα κλειδί πρόσβασης από τον λογαριασμό σας στο {service} για να επικοινωνεί μαζί του. Δημιουργήστε ένα στον ιστότοπο του {service}, αντιγράψτε το και επικολλήστε το παρακάτω.",
  "Get a key from {service}": "Λήψη κλειδιού από το {service}",
  "Access key": "Κλειδί πρόσβασης",
  "Leave empty to keep the key you saved":
      "Αφήστε κενό για να κρατήσετε το κλειδί που αποθηκεύσατε",
  "Kept private on this device": "Παραμένει ιδιωτικό σε αυτή τη συσκευή",
  "{service}'s privacy policy": "Πολιτική απορρήτου του {service}",
  "{service} runs on this computer, so there is nothing to type. Start {service} before you chat.":
      "Το {service} εκτελείται σε αυτόν τον υπολογιστή, οπότε δεν χρειάζεται να πληκτρολογήσετε τίποτα. Ξεκινήστε το {service} πριν συνομιλήσετε.",
  "API": "API",
  "OpenAI-compatible": "Συμβατό με OpenAI",
  "Anthropic": "Anthropic",
  "Remove saved key": "Αφαίρεση αποθηκευμένου κλειδιού",
  "Advanced": "Για προχωρημένους",
  "OS keyring": "Κλειδοθήκη του λειτουργικού",
  "app secret store": "αποθήκη μυστικών της εφαρμογής",
  "Base URL": "Βασική διεύθυνση URL",
  "The versioned root, e.g. https://api.openai.com/v1":
      "Η ρίζα με έκδοση, π.χ. https://api.openai.com/v1",
  "API key": "Κλειδί API",
  "Leave empty to keep the stored key":
      "Αφήστε κενό για να κρατήσετε το αποθηκευμένο κλειδί",
  "Stored in the {store}": "Αποθηκεύεται στην {store}",
  "Leave empty to read \${env} from the environment":
      "Αφήστε κενό για ανάγνωση του \${env} από το περιβάλλον",
  "With the access key left empty, \${env} is read from the environment.":
      "Αν το κλειδί πρόσβασης μείνει κενό, το \${env} διαβάζεται από το περιβάλλον.",
  "Models endpoint": "Σημείο πρόσβασης μοντέλων",
  "Empty lists the models models.dev has for it. Filled, lists this endpoint's instead, e.g. http://localhost:11434/v1/models.":
      "Αν μείνει κενό, εμφανίζει τα μοντέλα που έχει το models.dev γι' αυτό. Αν συμπληρωθεί, εμφανίζει αντί γι' αυτά τα μοντέλα αυτού του σημείου πρόσβασης, π.χ. http://localhost:11434/v1/models.",
  "Provider ID": "Αναγνωριστικό παρόχου",
  "Its id on models.dev, which lists its models when the models endpoint is empty, e.g. google. Empty matches it by base URL.":
      "Το αναγνωριστικό του στο models.dev, που εμφανίζει τα μοντέλα του όταν το σημείο πρόσβασης μοντέλων είναι κενό, π.χ. google. Αν μείνει κενό, αντιστοιχίζεται με τη βασική διεύθυνση URL.",
  "Use this program": "Χρήση αυτού του προγράμματος",
  "Executable": "Εκτελέσιμο",
  "Empty runs {command} from PATH":
      "Αν μείνει κενό, εκτελείται το {command} από το PATH",
  "Choose a file": "Επιλογή αρχείου",
  "What the program runs with, over the app's own.":
      "Με ποιο περιβάλλον εκτελείται το πρόγραμμα, επάνω από αυτό της εφαρμογής.",
  "Add provider": "Προσθήκη παρόχου",
  "No provider is all of these.": "Κανένας πάροχος δεν τα πληροί όλα αυτά.",
  "Untick a filter to see more.":
      "Αποεπιλέξτε ένα φίλτρο για να δείτε περισσότερα.",
  "Custom endpoint": "Προσαρμοσμένο σημείο πρόσβασης",
  "Images": "Εικόνες",
  "Free tier trains on prompts":
      "Η δωρεάν βαθμίδα εκπαιδεύεται με τις προτροπές",
  "Free tier terms unclear": "Οι όροι της δωρεάν βαθμίδας είναι ασαφείς",
  "Training depends on the model": "Η εκπαίδευση εξαρτάται από το μοντέλο",
  "{provider}'s free tier is not private":
      "Η δωρεάν βαθμίδα του {provider} δεν είναι ιδιωτική",
  "Read their terms": "Διαβάστε τους όρους τους",
  "I understand, add it": "Κατανοώ, προσθήκη",
  "None yet. The agent cannot answer until one is added.":
      "Κανένας ακόμη. Ο πράκτορας δεν μπορεί να απαντήσει μέχρι να προστεθεί ένας.",
  "Where the models come from. Each is an endpoint, a key, and the models it offers.":
      "Από πού προέρχονται τα μοντέλα. Κάθε πάροχος είναι ένα σημείο πρόσβασης, ένα κλειδί και τα μοντέλα που προσφέρει.",
  "Entoli works with both privacy-respecting and other providers. We recommend Ollama Cloud: it does not keep or train on your prompts and outputs.":
      "Το Entoli λειτουργεί τόσο με παρόχους που σέβονται το απόρρητο όσο και με άλλους. Προτείνουμε το Ollama Cloud: δεν διατηρεί ούτε εκπαιδεύεται με τις προτροπές και τα αποτελέσματά σας.",
  "Sign up": "Εγγραφή",
  "Ollama Cloud privacy policy": "Πολιτική απορρήτου του Ollama Cloud",
  "Already have a key?": "Έχετε ήδη κλειδί;",
  "Ollama API key": "Κλειδί API του Ollama",
  "Add Ollama Cloud": "Προσθήκη του Ollama Cloud",
  "Its sign-in on this device goes with it, and anything set to its models falls back to the default.":
      "Η σύνδεσή του σε αυτή τη συσκευή αφαιρείται μαζί του και ό,τι έχει οριστεί στα μοντέλα του επιστρέφει στην προεπιλογή.",
  "Its saved key goes with it, and anything set to its models falls back to the default.":
      "Το αποθηκευμένο κλειδί του αφαιρείται μαζί του και ό,τι έχει οριστεί στα μοντέλα του επιστρέφει στην προεπιλογή.",
  "Anything set to its models falls back to the default.":
      "Ό,τι έχει οριστεί στα μοντέλα του επιστρέφει στην προεπιλογή.",
  "This provider is not saved yet.":
      "Αυτός ο πάροχος δεν έχει αποθηκευτεί ακόμη.",
  "No provider open": "Δεν είναι ανοιχτός κανένας πάροχος",
  "Pick a provider in the sidebar, or add one.":
      "Επιλέξτε έναν πάροχο στην πλαϊνή στήλη ή προσθέστε έναν.",
  "New provider": "Νέος πάροχος",
  "Not saved": "Δεν αποθηκεύτηκε",
  "A trigger sends its prompt to a chat: at a time you pick, after a countdown, or when a file changes. A schedule fires even when the app is closed; a countdown or a file change needs it running.":
      "Ένα έναυσμα στέλνει την προτροπή του σε μια συνομιλία: τη στιγμή που θα επιλέξετε, μετά από αντίστροφη μέτρηση ή όταν αλλάξει ένα αρχείο. Ένα πρόγραμμα ενεργοποιείται ακόμη και όταν η εφαρμογή είναι κλειστή· η αντίστροφη μέτρηση και η αλλαγή αρχείου απαιτούν να εκτελείται.",
  "A trigger sends its prompt to a chat: at a time you pick, after a countdown, or when a file changes. The app has to be running for one to fire; one missed while it was closed is caught up at the next launch.":
      "Ένα έναυσμα στέλνει την προτροπή του σε μια συνομιλία: τη στιγμή που θα επιλέξετε, μετά από αντίστροφη μέτρηση ή όταν αλλάξει ένα αρχείο. Η εφαρμογή πρέπει να εκτελείται για να ενεργοποιηθεί ένα· όποιο χάθηκε ενώ ήταν κλειστή εκτελείται στην επόμενη εκκίνηση.",
  "Notifications are off": "Οι ειδοποιήσεις είναι απενεργοποιημένες",
  "Allow them to see when a trigger finishes.":
      "Επιτρέψτε τες για να βλέπετε πότε ολοκληρώνεται ένα έναυσμα.",
  "Exact times are not granted": "Δεν έχουν δοθεί ακριβείς ώρες",
  "Without them a schedule may fire minutes late, and its turn can be cut short while the app is closed.":
      "Χωρίς αυτές ένα πρόγραμμα μπορεί να ενεργοποιηθεί με καθυστέρηση λεπτών και ο γύρος του μπορεί να διακοπεί όσο η εφαρμογή είναι κλειστή.",
  "Add trigger": "Προσθήκη εναύσματος",
  "Throw away the edits to this trigger?":
      "Να απορριφθούν οι αλλαγές σε αυτό το έναυσμα;",
  "New trigger": "Νέο έναυσμα",
  "Edit trigger": "Επεξεργασία εναύσματος",
  "Delete trigger": "Διαγραφή εναύσματος",
  "This trigger was set by the agent in its chat. Switch it off or delete it; the prompt is the conversation's.":
      "Αυτό το έναυσμα ορίστηκε από τον πράκτορα στη συνομιλία του. Απενεργοποιήστε το ή διαγράψτε το· η προτροπή ανήκει στη συνομιλία.",
  "When": "Πότε",
  "Time": "Ώρα",
  "Countdown": "Αντίστροφη μέτρηση",
  "What should the agent do?": "Τι πρέπει να κάνει ο πράκτορας;",
  "Address to": "Παραλήπτης",
  "The whole room": "Ολόκληρη η ομάδα",
  "@{member} (deleted)": "@{member} (διαγράφηκε)",
  "This agent no longer exists; a fire will reach the whole room.":
      "Αυτός ο πράκτορας δεν υπάρχει πια· η ενεργοποίηση θα φτάσει σε ολόκληρη την ομάδα.",
  "Repeat": "Επανάληψη",
  "From being saved": "Από την αποθήκευση",
  "Minutes": "Λεπτά",
  "Set a countdown of at least a minute.":
      "Ορίστε αντίστροφη μέτρηση τουλάχιστον ενός λεπτού.",
  "Delete this trigger?": "Να διαγραφεί αυτό το έναυσμα;",
  "Path to watch": "Διαδρομή προς παρακολούθηση",
  "build.log, or project:notes/": "build.log ή project:notes/",
  "Add path": "Προσθήκη διαδρομής",
  "Remove path": "Αφαίρεση διαδρομής",
  "Fire on": "Ενεργοποίηση σε",
  "Sign in to {plan}": "Σύνδεση στο {plan}",
  "Installing {name}…": "Εγκατάσταση του {name}…",
  "Starting the sign-in…": "Έναρξη σύνδεσης…",
  "Finishing the sign-in…": "Ολοκλήρωση σύνδεσης…",
  "The sign-in did not finish.": "Η σύνδεση δεν ολοκληρώθηκε.",
  "Checking whether you are signed in…": "Έλεγχος αν έχετε συνδεθεί…",
  "Sign in with your {plan} account in your browser. This window carries on by itself once you have.":
      "Συνδεθείτε με τον λογαριασμό σας στο {plan} στο πρόγραμμα περιήγησης. Αυτό το παράθυρο συνεχίζει μόνο του μόλις το κάνετε.",
  "Open the sign-in page": "Άνοιγμα της σελίδας σύνδεσης",
  "Copy the link": "Αντιγραφή του συνδέσμου",
  "If the page shows a code instead, paste it here.":
      "Αν η σελίδα εμφανίζει έναν κωδικό, επικολλήστε τον εδώ.",
  "Code": "Κωδικός",
  "Send the code": "Αποστολή του κωδικού",
  "Signed in to your {plan} account":
      "Έχετε συνδεθεί στον λογαριασμό σας στο {plan}",
  "Sign in again": "Νέα σύνδεση",
  "Not signed in": "Δεν έχετε συνδεθεί",
  "Sign in": "Σύνδεση",
  "Checking the sign-in…": "Έλεγχος της σύνδεσης…",
  "Unpacking…": "Αποσυμπίεση…",
  "{received} of {total}": "{received} από {total}",
  "Downloading…": "Λήψη…",
  "Nothing downloaded yet.": "Δεν έχει γίνει λήψη τίποτα ακόμη.",
  "{n} params": "{n} παράμετροι",
  "{n} context": "{n} συμφραζόμενα",
  "{n} voice": "{n} φωνή",
  "{n} voices": "{n} φωνές",
  "Edit model": "Επεξεργασία μοντέλου",
  "For a model models.dev does not list: a fine-tune, a private deployment. Entoli trusts what you enter here, so take it from the provider's documentation.":
      "Για ένα μοντέλο που δεν εμφανίζει το models.dev: μια βελτιστοποιημένη εκδοχή ή μια ιδιωτική εγκατάσταση. Το Entoli εμπιστεύεται όσα εισαγάγετε εδώ, γι' αυτό πάρτε τα από την τεκμηρίωση του παρόχου.",
  "Provider": "Πάροχος",
  "Model id": "Αναγνωριστικό μοντέλου",
  "Exactly as the provider's API names it":
      "Ακριβώς όπως το ονομάζει το API του παρόχου",
  "Display name (optional)": "Εμφανιζόμενο όνομα (προαιρετικό)",
  "Context window": "Παράθυρο συμφραζομένων",
  "Tokens": "Token",
  "Max output": "Μέγιστη έξοδος",
  "Input price": "Τιμή εισόδου",
  "\$ per million tokens": "\$ ανά εκατομμύριο token",
  "Output price": "Τιμή εξόδου",
  "It is": "Είναι",
  "Transcribes": "Μεταγράφει",
  "Speaks": "Μιλά",
  "Called at /audio/transcriptions, for voice mode's listening.":
      "Καλείται στο /audio/transcriptions, για την ακρόαση της φωνητικής λειτουργίας.",
  "Called at /audio/speech, for voice mode's speaking.":
      "Καλείται στο /audio/speech, για την ομιλία της φωνητικής λειτουργίας.",
  "What it can do": "Τι μπορεί να κάνει",
  "Without tool calling it is not offered for chats.":
      "Χωρίς κλήση εργαλείων δεν προσφέρεται για συνομιλίες.",
  "It will not be offered as an image model unless it makes images.":
      "Δεν θα προσφέρεται ως μοντέλο εικόνων αν δεν δημιουργεί εικόνες.",
  "Could not reach models.dev.": "Δεν ήταν δυνατή η σύνδεση με το models.dev.",
  "It is no longer offered for {provider}. A model already picked keeps its id until another is picked.":
      "Δεν προσφέρεται πια για τον πάροχο {provider}. Ένα μοντέλο που έχει ήδη επιλεγεί κρατά το αναγνωριστικό του μέχρι να επιλεγεί άλλο.",
  "Refresh models": "Ανανέωση μοντέλων",
  "Search {n} models": "Αναζήτηση σε {n} μοντέλα",
  "Reasoning": "Συλλογισμός",
  "Sees images": "Βλέπει εικόνες",
  "Only the default models for now":
      "Προς το παρόν μόνο τα προεπιλεγμένα μοντέλα",
  "The full catalog comes from models.dev and arrives the next time Entoli is online.":
      "Ο πλήρης κατάλογος προέρχεται από το models.dev και φτάνει την επόμενη φορά που το Entoli θα είναι συνδεδεμένο.",
  "Quick picks": "Γρήγορες επιλογές",
  "Favourites": "Αγαπημένα",
  "Remove from favourites": "Αφαίρεση από τα αγαπημένα",
  "Add to favourites": "Προσθήκη στα αγαπημένα",
  "Model options": "Επιλογές μοντέλου",
  "Makes images": "Δημιουργεί εικόνες",
  "Added by you": "Προστέθηκε από εσάς",
  "{n} model": "{n} μοντέλο",
  "{n} models": "{n} μοντέλα",
  "{provider} - Default ({model})": "{provider} - Προεπιλογή ({model})",
  "Installing…": "Εγκατάσταση…",
  "Install to": "Εγκατάσταση σε",
  "Global": "Καθολικό",
  "the app default": "η προεπιλογή της εφαρμογής",
  "{provider} - Default": "{provider} - Προεπιλογή",
  "No model matches": "Κανένα μοντέλο δεν ταιριάζει",
  "Add a provider in Settings > Providers to see its models.":
      "Προσθέστε έναν πάροχο στις Ρυθμίσεις > Πάροχοι για να δείτε τα μοντέλα του.",
  "Not every model is in the catalog. A fine-tune or a private deployment can be added by hand.":
      "Δεν υπάρχουν όλα τα μοντέλα στον κατάλογο. Μια βελτιστοποιημένη εκδοχή ή μια ιδιωτική εγκατάσταση μπορεί να προστεθεί με το χέρι.",
  "The {model} provider (id: '{id}') is not found. Please pick another model.":
      "Ο πάροχος «{model}» (αναγνωριστικό: «{id}») δεν βρέθηκε. Επιλέξτε άλλο μοντέλο.",
  "{name} ({default})": "{name} ({default})",
  "Using {name}": "Χρήση του {name}",
  "Select New Model": "Επιλέξτε νέο μοντέλο",
  "Choose an image model": "Επιλογή μοντέλου εικόνων",
  "Choose a transcription model": "Επιλογή μοντέλου μεταγραφής",
  "Choose a speech model": "Επιλογή μοντέλου ομιλίας",
  "Choose a model": "Επιλογή μοντέλου",
  "No image models": "Κανένα μοντέλο εικόνων",
  "No transcription models": "Κανένα μοντέλο μεταγραφής",
  "No speech models": "Κανένα μοντέλο ομιλίας",
  "No models": "Κανένα μοντέλο",
  "None of your providers makes images. OpenAI, Google and OpenRouter do: add one in Settings > Providers.":
      "Κανένας από τους παρόχους σας δεν δημιουργεί εικόνες. Το OpenAI, η Google και το OpenRouter το κάνουν: προσθέστε έναν στις Ρυθμίσεις > Πάροχοι.",
  "Nothing here can listen yet. Download a model in Settings > On-device, or add a provider with one: Groq has Whisper, and OpenAI's whisper-1 can be added by hand.":
      "Τίποτα εδώ δεν μπορεί να ακούσει ακόμη. Κατεβάστε ένα μοντέλο στις Ρυθμίσεις > Στη συσκευή ή προσθέστε πάροχο που έχει: το Groq διαθέτει Whisper και το whisper-1 του OpenAI μπορεί να προστεθεί με το χέρι.",
  "Nothing here can speak yet. Download a model in Settings > On-device, or add a provider with one: Groq and Google have them, and OpenAI's tts-1 can be added by hand.":
      "Τίποτα εδώ δεν μπορεί να μιλήσει ακόμη. Κατεβάστε ένα μοντέλο στις Ρυθμίσεις > Στη συσκευή ή προσθέστε πάροχο που έχει: το Groq και η Google διαθέτουν, και το tts-1 του OpenAI μπορεί να προστεθεί με το χέρι.",
  "Not a number": "Δεν είναι αριθμός",
  "Answering": "Απαντά",
  "Answering on the CPU": "Απαντά στην CPU",
  "Answering on the {device} ({name})": "Απαντά στο {device} ({name})",
  "It is loaded right now. It stops answering, and chats pinned to it have nothing to run until another model is picked.":
      "Είναι φορτωμένο αυτή τη στιγμή. Σταματά να απαντά και οι συνομιλίες που έχουν καρφιτσωθεί σε αυτό δεν έχουν τι να εκτελέσουν μέχρι να επιλεγεί άλλο μοντέλο.",
  "Chats pinned to it have nothing to run until another model is picked.":
      "Οι συνομιλίες που έχουν καρφιτσωθεί σε αυτό δεν έχουν τι να εκτελέσουν μέχρι να επιλεγεί άλλο μοντέλο.",
  "It can be downloaded again.": "Μπορεί να ληφθεί ξανά.",
  "A link starting with https://": "Ένας σύνδεσμος που ξεκινά με https://",
  "64 hexadecimal characters": "64 δεκαεξαδικοί χαρακτήρες",
  "Connect {name}": "Σύνδεση με το {name}",
  "The provider": "Ο πάροχος",
  "Another provider is called {name}":
      "Υπάρχει ήδη άλλος πάροχος με το όνομα «{name}»",
  "{provider} did not accept this key. Check it was copied whole.":
      "Το {provider} δεν αποδέχτηκε αυτό το κλειδί. Βεβαιωθείτε ότι αντιγράφηκε ολόκληρο.",
  "The provider did not accept this key. Check it was copied whole.":
      "Ο πάροχος δεν αποδέχτηκε αυτό το κλειδί. Βεβαιωθείτε ότι αντιγράφηκε ολόκληρο.",
  "On this computer": "Σε αυτόν τον υπολογιστή",
  "Connected": "Συνδέθηκε",
  "Needs a key": "Χρειάζεται κλειδί",
  "Write the prompt first.": "Γράψτε πρώτα την προτροπή.",
  "Pick a time in the future.": "Επιλέξτε μια ώρα στο μέλλον.",
  "Name at least one path to watch.":
      "Ορίστε τουλάχιστον μία διαδρομή προς παρακολούθηση.",
  "Pick what a change is — with nothing picked it would never fire.":
      "Επιλέξτε τι θεωρείται αλλαγή — χωρίς καμία επιλογή δεν θα ενεργοποιούνταν ποτέ.",
  "approx. {when}": "περίπου {when}",
  "File: {paths}": "Αρχείο: {paths}",
  "Set by the agent": "Ορίστηκε από τον πράκτορα",
  "Never fired": "Δεν έχει ενεργοποιηθεί ποτέ",
  "Last fired {date}": "Τελευταία ενεργοποίηση: {date}",
  "Runs {name} on this computer, signed in as it already is. Its own tools are off; it uses Entoli's.":
      "Εκτελεί το {name} σε αυτόν τον υπολογιστή, με τη σύνδεση που έχει ήδη. Τα δικά του εργαλεία είναι απενεργοποιημένα· χρησιμοποιεί αυτά του Entoli.",
  "Uses your {plan} account": "Χρησιμοποιεί τον λογαριασμό σας στο {plan}",
  "Speech recognition": "Αναγνώριση ομιλίας",
  "Transcribe speech in voice mode, on this device. Larger models are more accurate but slower.":
      "Μεταγράφει την ομιλία στη φωνητική λειτουργία, σε αυτή τη συσκευή. Τα μεγαλύτερα μοντέλα είναι πιο ακριβή αλλά πιο αργά.",
  "Speech synthesis": "Σύνθεση ομιλίας",
  "Read replies aloud, in voice mode or on request, on this device.":
      "Διαβάζει τις απαντήσεις φωναχτά, στη φωνητική λειτουργία ή κατόπιν αιτήματος, σε αυτή τη συσκευή.",
  "Tool calling": "Κλήση εργαλείων",
  "Required for agentic use: without it, the model is not offered for chats":
      "Απαραίτητη για χρήση ως πράκτορας: χωρίς αυτήν το μοντέλο δεν προσφέρεται για συνομιλίες",
  "Images are sent to it rather than named":
      "Οι εικόνες στέλνονται σε αυτό αντί να κατονομάζονται",
  "Reads PDFs": "Διαβάζει PDF",
  "PDFs are sent to it, where the provider takes them":
      "Τα PDF στέλνονται σε αυτό, όπου τα δέχεται ο πάροχος",
  "The smallest and fastest multilingual model.":
      "Το μικρότερο και ταχύτερο πολύγλωσσο μοντέλο.",
  "Lowest latency. Transcribes only the audio spoken, without Whisper's 30-second padding.":
      "Η χαμηλότερη καθυστέρηση. Μεταγράφει μόνο τον ήχο που ειπώθηκε, χωρίς το περιθώριο των 30 δευτερολέπτων του Whisper.",
  "More accurate than Whisper tiny, and still fast on a phone.":
      "Πιο ακριβές από το Whisper tiny και ακόμη γρήγορο σε κινητό.",
  "Several times faster than Whisper at similar accuracy, in its five languages.":
      "Πολλαπλάσια ταχύτερο από το Whisper με παρόμοια ακρίβεια, στις πέντε γλώσσες του.",
  "The most accurate. Best suited to desktops; slow on a phone.":
      "Το πιο ακριβές. Ταιριάζει καλύτερα σε υπολογιστές· αργό σε κινητό.",
  "A single lightweight voice.": "Μία ελαφριά φωνή.",
  "Eight voices in a small download.": "Οκτώ φωνές σε μικρή λήψη.",
  "The highest quality, and the only multilingual voice. 103 voices, three of them English.":
      "Η υψηλότερη ποιότητα και η μόνη πολύγλωσση φωνή. 103 φωνές, τρεις από τις οποίες αγγλικές.",
  "99 languages": "99 γλώσσες",
  "English": "Αγγλικά",
  "Chinese, English, Japanese, Korean, Cantonese":
      "Κινεζικά, αγγλικά, ιαπωνικά, κορεατικά, καντονέζικα",
  "English, Chinese": "Αγγλικά, κινεζικά",
  "System languages": "Γλώσσες συστήματος",
  "On Google's free tier, your prompts and the replies are used to improve Google's products, and people at Google may read them. Do not send anything private, confidential or personal. A key with billing turned on is not used this way.":
      "Στη δωρεάν βαθμίδα της Google, οι προτροπές και οι απαντήσεις σας χρησιμοποιούνται για τη βελτίωση των προϊόντων της Google και άτομα στη Google μπορεί να τις διαβάσουν. Μην στέλνετε τίποτα ιδιωτικό, εμπιστευτικό ή προσωπικό. Ένα κλειδί με ενεργή χρέωση δεν χρησιμοποιείται με αυτόν τον τρόπο.",
  "On Mistral's free Experiment plan your prompts may be used to train its models. A paid plan, or a Le Chat Pro or Team key, is not used this way.":
      "Στο δωρεάν πλάνο Experiment της Mistral, οι προτροπές σας μπορεί να χρησιμοποιηθούν για την εκπαίδευση των μοντέλων της. Ένα πληρωμένο πλάνο ή ένα κλειδί Le Chat Pro ή Team δεν χρησιμοποιείται με αυτόν τον τρόπο.",
  "The GLM Flash models are free. Z.ai's terms do not say how prompts sent to the free models are handled, so treat them as not private.":
      "Τα μοντέλα GLM Flash είναι δωρεάν. Οι όροι του Z.ai δεν αναφέρουν πώς διαχειρίζονται οι προτροπές που στέλνονται στα δωρεάν μοντέλα, γι' αυτό θεωρήστε τις μη ιδιωτικές.",
  "Monthly spend": "Μηνιαία δαπάνη",
  "Usage limit": "Όριο χρήσης",
  "5-hour": "5ωρη",
  "API budget": "Προϋπολογισμός API",
  "Vibe budget": "Προϋπολογισμός Vibe",
  "Monthly credits": "Μηνιαίες μονάδες",
  "Purchased credits": "Αγορασμένες μονάδες",
  "Session": "Συνεδρία",
  "Credit limit": "Όριο μονάδων",
  "Daily requests": "Ημερήσια αιτήματα",
  "Requests per minute": "Αιτήματα ανά λεπτό",
  "Project tokens per minute": "Token έργου ανά λεπτό",
  "Tokens per minute": "Token ανά λεπτό",
};
