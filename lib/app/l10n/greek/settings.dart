/// Settings: what the app does and looks like.
const greekSettings = <String, String>{
  "About": "Σχετικά",
  "Version {version}": "Έκδοση {version}",
  "Source on GitHub": "Πηγαίος κώδικας στο GitHub",
  "Privacy policy": "Πολιτική απορρήτου",
  "Open source libraries": "Βιβλιοθήκες ανοικτού κώδικα",
  "Everything Entoli is built on, and its licence.":
      "Ό,τι χρησιμοποιεί το Entoli και η άδειά του.",
  "Keyboard shortcuts": "Συντομεύσεις πληκτρολογίου",
  "{title} is an advanced setting. It is back to its default and hidden; "
          "Settings > General > Advanced Settings shows it.":
      "Η ρύθμιση «{title}» είναι προηγμένη. Επανήλθε στην προεπιλογή και "
      "κρύφτηκε· εμφανίζεται από τις Ρυθμίσεις > Γενικά > Προηγμένες "
      "ρυθμίσεις.",
  "Saved {name}.": "Αποθηκεύτηκε το «{name}».",
  "Remove {name}?": "Αφαίρεση του «{name}»;",
  "The agent is deleted. A bundled agent of the same name, if there is "
          "one, is back the next time the library loads.":
      "Ο πράκτορας διαγράφεται. Ένας ενσωματωμένος πράκτορας με το ίδιο "
      "όνομα, αν υπάρχει, επανέρχεται την επόμενη φορά που θα φορτωθεί η "
      "βιβλιοθήκη.",
  "Removed {name}.": "Αφαιρέθηκε το «{name}».",
  "Imported {name}.": "Εισήχθη το «{name}».",
  "Replace": "Αντικατάσταση",
  "System prompts a message can address as @name in this project. Shown "
          "read-only: the entries are this project's, the default project's, or "
          "the app's own.":
      "Προτροπές συστήματος που ένα μήνυμα μπορεί να απευθύνει ως @όνομα "
      "σε αυτό το έργο. Εμφανίζονται μόνο για ανάγνωση: οι καταχωρίσεις "
      "ανήκουν σε αυτό το έργο, στο προεπιλεγμένο έργο ή στην ίδια την "
      "εφαρμογή.",
  "System prompts a message can address as @name. None are installed yet.":
      "Προτροπές συστήματος που ένα μήνυμα μπορεί να απευθύνει ως @όνομα. "
      "Δεν έχει εγκατασταθεί καμία ακόμη.",
  "System prompts a message can address as @name. The bundled ones ship "
          "with the app; the rest are yours.":
      "Προτροπές συστήματος που ένα μήνυμα μπορεί να απευθύνει ως @όνομα. "
      "Οι ενσωματωμένες συνοδεύουν την εφαρμογή· οι υπόλοιπες είναι δικές "
      "σας.",
  "Something in the agents directory is not loadable — a .md file with no "
          "body in it.":
      "Κάτι στον κατάλογο των πρακτόρων δεν φορτώνεται: ένα αρχείο .md "
      "χωρίς περιεχόμενο.",
  "Add agent": "Προσθήκη πράκτορα",
  "Import agent": "Εισαγωγή πράκτορα",
  "View Bot Avatars": "Προβολή Bot Avatar",
  "The picture is saved as a .png — pick a PNG image.":
      "Η εικόνα αποθηκεύεται ως .png. Επιλέξτε εικόνα PNG.",
  "A name is required.": "Απαιτείται όνομα.",
  "That name cannot be a file name.":
      "Αυτό το όνομα δεν μπορεί να είναι όνομα αρχείου.",
  "An agent with that name already exists.":
      "Υπάρχει ήδη πράκτορας με αυτό το όνομα.",
  "Write the system prompt first.": "Γράψτε πρώτα την προτροπή συστήματος.",
  "{description} Not switched on on this device.":
      "{description} Δεν είναι ενεργοποιημένο σε αυτή τη συσκευή.",
  "Change the profile picture": "Αλλαγή εικόνας προφίλ",
  "Upload photo": "Μεταφόρτωση φωτογραφίας",
  "Edit Bot Avatar": "Επεξεργασία Bot Avatar",
  "Use Bot Avatar": "Χρήση Bot Avatar",
  "No picture. Tap the circle to upload a photo or choose a Bot Avatar, "
          "shown beside the agent's name in the list and in chat.":
      "Καμία εικόνα. Πατήστε τον κύκλο για να μεταφορτώσετε φωτογραφία ή "
      "να επιλέξετε Bot Avatar, που εμφανίζεται δίπλα στο όνομα του "
      "πράκτορα στη λίστα και στη συνομιλία.",
  "The agent's picture.": "Η εικόνα του πράκτορα.",
  "The agent's Bot Avatar, {name}.": "Το Bot Avatar του πράκτορα, «{name}».",
  "The picture is removed on save.": "Η εικόνα αφαιρείται με την αποθήκευση.",
  "A new picture is set on save.": "Νέα εικόνα ορίζεται με την αποθήκευση.",
  "{name} is set as the Bot Avatar on save.":
      "Το «{name}» ορίζεται ως Bot Avatar με την αποθήκευση.",
  "Throw away the edits to this agent?":
      "Απόρριψη των αλλαγών σε αυτόν τον πράκτορα;",
  "Edit {name}": "Επεξεργασία του «{name}»",
  "What @name will address this agent":
      "Το @όνομα με το οποίο θα απευθύνεστε σε αυτόν τον πράκτορα",
  "Shown in the @agent menu": "Εμφανίζεται στο μενού @πράκτορα",
  "The system prompt the agent runs under.":
      "Η προτροπή συστήματος με την οποία τρέχει ο πράκτορας.",
  "Tools": "Εργαλεία",
  "What this agent can use when it runs as a sub-agent or a team member. A "
          "tool this device cannot run stays off whatever is set here.":
      "Τι μπορεί να χρησιμοποιεί αυτός ο πράκτορας όταν τρέχει ως "
      "υποπράκτορας ή μέλος ομάδας. Ένα εργαλείο που η συσκευή δεν μπορεί "
      "να εκτελέσει μένει ανενεργό, ό,τι κι αν οριστεί εδώ.",
  "Integrations": "Ενσωματώσεις",
  "What of the device this agent may reach. An integration reaches nothing "
          "on a device where it is not switched on under Settings > Integrations.":
      "Σε τι μπορεί να έχει πρόσβαση αυτός ο πράκτορας στη συσκευή. Μια "
      "ενσωμάτωση δεν φτάνει σε τίποτα σε συσκευή όπου δεν είναι "
      "ενεργοποιημένη από τις Ρυθμίσεις > Ενσωματώσεις.",
  "Agent browser": "Πρόγραμμα περιήγησης του πράκτορα",
  "A browser window the agent opens pages in, clicks and types into, for "
          "pages that need JavaScript or a login. It runs with a profile of its "
          "own, so what it logs into stays logged in and your own browser's "
          "profile is never touched.":
      "Ένα παράθυρο περιήγησης όπου ο πράκτορας ανοίγει σελίδες, κάνει "
      "κλικ και πληκτρολογεί, για σελίδες που χρειάζονται JavaScript ή "
      "σύνδεση. Τρέχει με δικό του προφίλ, οπότε οι συνδέσεις του "
      "παραμένουν και το προφίλ του δικού σας προγράμματος περιήγησης δεν "
      "αγγίζεται ποτέ.",
  "Let the agent use a browser":
      "Να χρησιμοποιεί ο πράκτορας πρόγραμμα περιήγησης",
  "A WebView kept off screen. The chat's browser card shows its page.":
      "Ένα WebView εκτός οθόνης. Η κάρτα προγράμματος περιήγησης της "
      "συνομιλίας δείχνει τη σελίδα του.",
  "Show the browser window": "Εμφάνιση του παραθύρου περιήγησης",
  "Off, it runs hidden. The agent can still open a window when it needs "
          "you to finish a check.":
      "Όταν είναι ανενεργό, τρέχει κρυφά. Ο πράκτορας μπορεί και πάλι να "
      "ανοίξει παράθυρο όταν χρειάζεται να ολοκληρώσετε έναν έλεγχο.",
  "Before the agent acts": "Πριν ενεργήσει ο πράκτορας",
  "Opening a page, clicking, typing and dragging. A site you have denied "
          "in a permission rule stays denied.":
      "Άνοιγμα σελίδας, κλικ, πληκτρολόγηση και μεταφορά. Ένας ιστότοπος "
      "που έχετε απορρίψει με κανόνα άδειας παραμένει απορριμμένος.",
  "File uploads": "Μεταφορτώσεις αρχείων",
  "Who picks a file the agent uploads to a page. Apart from the setting "
          "above: take uploads from the agent and leave it the rest.":
      "Ποιος επιλέγει ένα αρχείο που ο πράκτορας μεταφορτώνει σε μια "
      "σελίδα. Ξεχωριστά από την παραπάνω ρύθμιση: αναλαμβάνετε τις "
      "μεταφορτώσεις και αφήνετε στον πράκτορα τα υπόλοιπα.",
  "Don't ask": "Χωρίς ερώτηση",
  "Let the classifier decide": "Απόφαση από τον ταξινομητή",
  "Ask every time": "Ερώτηση κάθε φορά",
  "I choose the file": "Επιλέγω εγώ το αρχείο",
  "Browser data": "Δεδομένα προγράμματος περιήγησης",
  "The cookies, logins and history of the browser's own profile, whichever "
          "browser is picked.":
      "Τα cookies, οι συνδέσεις και το ιστορικό του προφίλ του "
      "προγράμματος περιήγησης, όποιο κι αν έχει επιλεγεί.",
  "Embedded browser": "Ενσωματωμένο πρόγραμμα περιήγησης",
  "Helium, a Chromium browser that ships with uBlock Origin: the pages the "
          "agent opens come without ads or trackers, and with fewer scripts that "
          "try to talk it into something. Downloaded from Helium's GitHub releases.":
      "Το Helium, ένα πρόγραμμα περιήγησης Chromium που περιλαμβάνει το "
      "uBlock Origin: οι σελίδες που ανοίγει ο πράκτορας έρχονται χωρίς "
      "διαφημίσεις ή ιχνηλάτες και με λιγότερα σενάρια που προσπαθούν να "
      "τον παραπείσουν. Λήψη από τις εκδόσεις του Helium στο GitHub.",
  "Delete browser data?": "Διαγραφή δεδομένων προγράμματος περιήγησης;",
  "The browser quits, and its cookies, logins, history and site data are "
          "deleted. Every site the agent signed into is signed out.":
      "Το πρόγραμμα περιήγησης κλείνει και διαγράφονται τα cookies, οι "
      "συνδέσεις, το ιστορικό και τα δεδομένα ιστότοπων. Γίνεται "
      "αποσύνδεση από κάθε ιστότοπο στον οποίο είχε συνδεθεί ο πράκτορας.",
  "Browser data deleted.": "Τα δεδομένα προγράμματος περιήγησης διαγράφηκαν.",
  "Could not delete browser data: {error}":
      "Αδυναμία διαγραφής δεδομένων προγράμματος περιήγησης: {error}",
  "Starting it to check it can be driven…":
      "Εκκίνηση για έλεγχο ότι μπορεί να χειριστεί…",
  "Off: the agent has no browser tools.":
      "Ανενεργό: ο πράκτορας δεν έχει εργαλεία περιήγησης.",
  "Only Chromium-family browsers can be driven.":
      "Μόνο προγράμματα περιήγησης της οικογένειας Chromium μπορούν να "
      "χειριστούν.",
  "Embedded (Helium {installed})": "Ενσωματωμένο (Helium {installed})",
  "Choose a browser…": "Επιλογή προγράμματος περιήγησης…",
  "Use this browser": "Χρήση αυτού του προγράμματος περιήγησης",
  "Browser process": "Διεργασία προγράμματος περιήγησης",
  "Running. It quits by itself after ten idle minutes.":
      "Σε λειτουργία. Κλείνει μόνο του μετά από δέκα λεπτά αδράνειας.",
  "Not running. It starts when the agent opens a page.":
      "Δεν λειτουργεί. Ξεκινά όταν ο πράκτορας ανοίξει μια σελίδα.",
  "Not running.": "Δεν λειτουργεί.",
  "Quit": "Έξοδος",
  "Helium": "Helium",
  "Not downloaded": "Δεν έχει γίνει λήψη",
  "Delete Helium?": "Διαγραφή του Helium;",
  "The agent has no embedded browser until it is downloaded again.":
      "Ο πράκτορας δεν έχει ενσωματωμένο πρόγραμμα περιήγησης μέχρι να "
      "γίνει ξανά λήψη του.",
  "ESBMC binary": "Εκτελέσιμο ESBMC",
  "Byte Repair": "Byte Repair",
  "Installs ESBMC and supporting tooling for formal verification of C "
          "code. Runs through the configured terminal environment, so it needs one "
          "with a package manager.":
      "Εγκαθιστά το ESBMC και τα βοηθητικά εργαλεία για τυπική επαλήθευση "
      "κώδικα C. Εκτελείται μέσω του ρυθμισμένου περιβάλλοντος τερματικού, "
      "οπότε χρειάζεται ένα με διαχειριστή πακέτων.",
  "Run Setup": "Εκτέλεση εγκατάστασης",
  "Import ESBMC": "Εισαγωγή ESBMC",
  "Delete Byte Repair Data": "Διαγραφή δεδομένων Byte Repair",
  "Delete Byte Repair environment?": "Διαγραφή του περιβάλλοντος Byte Repair;",
  "Checking…": "Έλεγχος…",
  "Not installed": "Δεν είναι εγκατεστημένο",
  "Byte Repair does not work on this platform: there is nowhere to install "
          "the tools it sets up.":
      "Το Byte Repair δεν λειτουργεί σε αυτή την πλατφόρμα: δεν υπάρχει "
      "μέρος για να εγκατασταθούν τα εργαλεία του.",
  "Byte Repair needs a Linux to run in, and this device has none "
          "installed. Please install one from the Terminal settings.":
      "Το Byte Repair χρειάζεται ένα Linux για να τρέξει και αυτή η "
      "συσκευή δεν έχει εγκατεστημένο. Εγκαταστήστε ένα από τις ρυθμίσεις "
      "του Τερματικού.",
  "On this Mac, Run Setup uses Homebrew to install whichever of make, "
          "GitHub CLI, Python and ESBMC are missing. They are installed into the "
          "system, not the app, so deleting the Byte Repair data leaves them "
          "installed.":
      "Σε αυτό το Mac, η εκτέλεση της εγκατάστασης χρησιμοποιεί το "
      "Homebrew για να εγκαταστήσει όσα από τα make, GitHub CLI, Python "
      "και ESBMC λείπουν. Εγκαθίστανται στο σύστημα και όχι στην εφαρμογή, "
      "οπότε η διαγραφή των δεδομένων του Byte Repair τα αφήνει "
      "εγκατεστημένα.",
  "Homebrew is not installed. Paste this into a terminal and run it, then "
          "press Run Setup:":
      "Το Homebrew δεν είναι εγκατεστημένο. Επικολλήστε αυτό σε ένα "
      "τερματικό και εκτελέστε το, και μετά πατήστε «Εκτέλεση "
      "εγκατάστασης»:",
  "Copy install link for {name}":
      "Αντιγραφή συνδέσμου εγκατάστασης για το «{name}»",
  "Export {name}": "Εξαγωγή του «{name}»",
  "{name} is too big for a link. Export it as a file instead.":
      "Το «{name}» είναι πολύ μεγάλο για σύνδεσμο. Εξαγάγετέ το ως αρχείο.",
  "Copied an install link for {name}.":
      "Αντιγράφηκε σύνδεσμος εγκατάστασης για το «{name}».",
  "Remove {name}": "Αφαίρεση του «{name}»",
  "Bundled": "Ενσωματωμένο",
  "Inherited": "Κληρονομημένο",
  "That file cannot be imported: there is no prompt in it.":
      "Αυτό το αρχείο δεν μπορεί να εισαχθεί: δεν περιέχει προτροπή.",
  "That file cannot be imported: its name cannot be a file name.":
      "Αυτό το αρχείο δεν μπορεί να εισαχθεί: το όνομά του δεν μπορεί να "
      "είναι όνομα αρχείου.",
  "Appearance": "Εμφάνιση",
  "How the app looks.": "Πώς φαίνεται η εφαρμογή.",
  "Theme": "Θέμα",
  "App Language": "Γλώσσα εφαρμογής",
  "Show command chips in start page":
      "Εμφάνιση chip εντολών στην αρχική σελίδα",
  "Names the commands and agents a new chat can start with, under its "
          "question. Off, typing / or @ in the composer is what shows them.":
      "Δείχνει τις εντολές και τους πράκτορες με τους οποίους μπορεί να "
      "ξεκινήσει μια νέα συνομιλία, κάτω από την ερώτησή της. Όταν είναι "
      "ανενεργό, εμφανίζονται πληκτρολογώντας / ή @ στο πεδίο σύνταξης.",
  "Omada": "Omada",
  "Team chats: several named agents take part in a project's replies, "
          "alongside the main one.":
      "Ομαδικές συνομιλίες: αρκετοί επώνυμοι πράκτορες συμμετέχουν στις "
      "απαντήσεις ενός έργου, μαζί με τον κύριο.",
  "On by default for new projects": "Ενεργό από προεπιλογή για νέα έργα",
  "The new-project dialog starts with team chats switched on. Existing "
          "projects are untouched.":
      "Το παράθυρο νέου έργου ξεκινά με ενεργές τις ομαδικές συνομιλίες. "
      "Τα υπάρχοντα έργα δεν αλλάζουν.",
  "Default round order": "Προεπιλεγμένη σειρά γύρου",
  "Max generations per round": "Μέγιστες γενιές ανά γύρο",
  "How many waves of agent-to-agent work one round may run before it stops "
          "for you — your message starts the round, and a member handing off to "
          "another starts the next wave. A project can set its own.":
      "Πόσα κύματα εργασίας μεταξύ πρακτόρων μπορεί να τρέξει ένας γύρος "
      "πριν σταματήσει για εσάς. Το μήνυμά σας ξεκινά τον γύρο και ένα "
      "μέλος που παραδίδει σε άλλο ξεκινά το επόμενο κύμα. Ένα έργο μπορεί "
      "να ορίσει δικό του.",
  "Chats that are hidden and then deleted after a delay from when their "
          "TTL was enabled. A project or an individual chat can override this.":
      "Συνομιλίες που κρύβονται και στη συνέχεια διαγράφονται μετά από "
      "καθυστέρηση από τη στιγμή που ενεργοποιήθηκε το TTL τους. Ένα έργο "
      "ή μια μεμονωμένη συνομιλία μπορεί να το παρακάμψει.",
  "Environment": "Περιβάλλον",
  "Passed to every command the agent runs. A command already running keeps "
          "what it started with.":
      "Περνά σε κάθε εντολή που εκτελεί ο πράκτορας. Μια εντολή που ήδη "
      "τρέχει κρατά ό,τι είχε όταν ξεκίνησε.",
  "Advanced Settings": "Προηγμένες ρυθμίσεις",
  "Settings whose defaults suit almost everyone. Hidden, one you changed "
          "is still shown until you reset it.":
      "Ρυθμίσεις των οποίων οι προεπιλογές ταιριάζουν σχεδόν σε όλους. "
      "Όταν είναι κρυφές, μια ρύθμιση που αλλάξατε εξακολουθεί να "
      "εμφανίζεται μέχρι να την επαναφέρετε.",
  "Show": "Εμφάνιση",
  "Checked when the app starts: if the latest release is newer than this "
          "build, that one is downloaded and put in its place.":
      "Ελέγχεται κατά την εκκίνηση της εφαρμογής: αν η τελευταία έκδοση "
      "είναι νεότερη από αυτήν, γίνεται λήψη της και αντικαθιστά την "
      "τρέχουσα.",
  "Automatically update": "Αυτόματη ενημέρωση",
  "Look for a newer release on startup and replace this build. Linux and "
          "macOS run it on the next launch; Windows installs it when the app "
          "quits, with the installer's usual prompt.":
      "Αναζήτηση νεότερης έκδοσης κατά την εκκίνηση και αντικατάσταση "
      "αυτής της έκδοσης. Σε Linux και macOS τρέχει στην επόμενη εκκίνηση· "
      "στα Windows εγκαθίσταται όταν κλείσει η εφαρμογή, με το συνηθισμένο "
      "μήνυμα του προγράμματος εγκατάστασης.",
  "Danger Zone": "Επικίνδυνη ζώνη",
  "Delete all chats": "Διαγραφή όλων των συνομιλιών",
  "Delete all chats?": "Διαγραφή όλων των συνομιλιών;",
  "This permanently removes every chat.": "Αυτό αφαιρεί μόνιμα κάθε συνομιλία.",
  "There are no chats to delete.": "Δεν υπάρχουν συνομιλίες για διαγραφή.",
  "Delete all": "Διαγραφή όλων",
  "This permanently removes {n} chat, including their workspaces. It "
          "cannot be undone.":
      "Αυτό αφαιρεί μόνιμα {n} συνομιλία, μαζί με τους χώρους εργασίας "
      "της. Δεν μπορεί να αναιρεθεί.",
  "This permanently removes {n} chats, including their workspaces. It "
          "cannot be undone.":
      "Αυτό αφαιρεί μόνιμα {n} συνομιλίες, μαζί με τους χώρους εργασίας "
      "τους. Δεν μπορεί να αναιρεθεί.",
  "Title LLM": "LLM τίτλων",
  "Names a chat from its first message. Off, chats stay \"New chat\" until "
          "you rename them.":
      "Δίνει όνομα σε μια συνομιλία από το πρώτο της μήνυμα. Όταν είναι "
      "ανενεργό, οι συνομιλίες μένουν «Νέα συνομιλία» μέχρι να τις "
      "μετονομάσετε.",
  "New chats": "Νέες συνομιλίες",
  "How long a model that reasons thinks before it answers; longer is "
          "slower and costs more. Models that do not reason are sent nothing.":
      "Πόση ώρα σκέφτεται ένα μοντέλο με συλλογισμό πριν απαντήσει· "
      "περισσότερη ώρα σημαίνει πιο αργά και μεγαλύτερο κόστος. Τα μοντέλα "
      "χωρίς συλλογισμό δεν λαμβάνουν τίποτα.",
  "Image generation": "Δημιουργία εικόνων",
  "Image LLM": "LLM εικόνων",
  "Lets the agent make images, shown in the chat. Each one is a paid "
          "request to the image model. OpenAI, Google and OpenRouter have defaults.":
      "Επιτρέπει στον πράκτορα να δημιουργεί εικόνες, που εμφανίζονται στη "
      "συνομιλία. Καθεμία είναι επί πληρωμή αίτημα προς το μοντέλο "
      "εικόνων. Οι OpenAI, Google και OpenRouter έχουν προεπιλογές.",
  "Quality": "Ποιότητα",
  "Higher costs more and takes longer. Some providers may not accept a "
          "quality setting, and it may have no effect.":
      "Η υψηλότερη κοστίζει περισσότερο και διαρκεί περισσότερο. Ορισμένοι "
      "πάροχοι μπορεί να μην δέχονται ρύθμιση ποιότητας και να μην έχει "
      "καμία επίδραση.",
  "The built-in agent, running inside Entoli. It calls the model itself "
          "and runs its commands in the chat's workspace.":
      "Ο ενσωματωμένος πράκτορας, που τρέχει μέσα στο Entoli. Καλεί ο "
      "ίδιος το μοντέλο και εκτελεί τις εντολές του στον χώρο εργασίας της "
      "συνομιλίας.",
  "Classifier LLM": "LLM ταξινόμησης",
  "Classifies commands as safe, dangerous, or uncertain. Off, auto mode "
          "asks for every command.":
      "Ταξινομεί τις εντολές ως ασφαλείς, επικίνδυνες ή αβέβαιες. Όταν "
      "είναι ανενεργό, η αυτόματη λειτουργία ρωτά για κάθε εντολή.",
  "Running commands": "Εκτέλεση εντολών",
  "No classifier model set — auto mode will ask for every command.":
      "Δεν έχει οριστεί μοντέλο ταξινόμησης: η αυτόματη λειτουργία θα ρωτά "
      "για κάθε εντολή.",
  "The classifier can also refuse a command outright, without asking you. "
          "Reads and writes inside the chat's workspace pass; anything past it "
          "waits for you. After several escalations in a turn, the rest of the "
          "turn asks.":
      "Ο ταξινομητής μπορεί επίσης να αρνηθεί εντελώς μια εντολή, χωρίς να "
      "σας ρωτήσει. Οι αναγνώσεις και οι εγγραφές μέσα στον χώρο εργασίας "
      "της συνομιλίας περνούν· ό,τι ξεπερνά τον χώρο περιμένει εσάς. Μετά "
      "από αρκετές κλιμακώσεις σε έναν γύρο, ο υπόλοιπος γύρος ρωτά.",
  "Turns": "Γύροι",
  "Retry failed turns": "Επανάληψη αποτυχημένων γύρων",
  "Automatic retry": "Αυτόματη επανάληψη",
  "Off, a failed turn waits for you to press Continue.":
      "Όταν είναι ανενεργό, ένας αποτυχημένος γύρος περιμένει να πατήσετε "
      "«Συνέχεια».",
  "Carried on automatically up to {n} time when a connection drops or the "
          "provider fails.":
      "Συνεχίζεται αυτόματα έως {n} φορά όταν διακοπεί η σύνδεση ή "
      "αποτύχει ο πάροχος.",
  "Carried on automatically up to {n} times when a connection drops or the "
          "provider fails.":
      "Συνεχίζεται αυτόματα έως {n} φορές όταν διακοπεί η σύνδεση ή "
      "αποτύχει ο πάροχος.",
  "Total Context": "Συνολικό πλαίσιο",
  "The most context a chat grows to before it compacts, in tokens":
      "Το μέγιστο πλαίσιο στο οποίο φτάνει μια συνομιλία πριν συμπτυχθεί, "
      "σε tokens",
  "Auto-compact": "Αυτόματη σύμπτυξη",
  "Summarize long conversations": "Σύνοψη μεγάλων συνομιλιών",
  "Compact at": "Σύμπτυξη στο",
  "When a chat's context reaches {percent}% of {total} tokens — the Total "
          "Context above — the earlier part of it is summarized for the model; the "
          "conversation you read is unchanged. /compact does it by hand.":
      "Όταν το πλαίσιο μιας συνομιλίας φτάσει το {percent}% των {total} "
      "tokens (το Συνολικό πλαίσιο παραπάνω), το προηγούμενο μέρος του "
      "συνοψίζεται για το μοντέλο· η συνομιλία που διαβάζετε δεν αλλάζει. "
      "Η εντολή /compact το κάνει χειροκίνητα.",
  "Off, a long chat grows until the provider refuses it. /compact still "
          "summarizes it by hand.":
      "Όταν είναι ανενεργή, μια μεγάλη συνομιλία μεγαλώνει μέχρι να την "
      "αρνηθεί ο πάροχος. Η εντολή /compact τη συνοψίζει και πάλι "
      "χειροκίνητα.",
  "Maximum response length": "Μέγιστο μήκος απάντησης",
  "Apply a maximum response length": "Εφαρμογή μέγιστου μήκους απάντησης",
  "Tokens, at least {min}": "Tokens, τουλάχιστον {min}",
  "Every reply is cut off at {length} tokens, whatever the model could "
          "write. Not applied to Codex CLI, which sets its own.":
      "Κάθε απάντηση κόβεται στα {length} tokens, όσα κι αν μπορούσε να "
      "γράψει το μοντέλο. Δεν εφαρμόζεται στο Codex CLI, που ορίζει το "
      "δικό του.",
  "Each model writes up to its own limit. {length} tokens is used for a "
          "model whose limit isn't known.":
      "Κάθε μοντέλο γράφει έως το δικό του όριο. Τα {length} tokens "
      "χρησιμοποιούνται για μοντέλο με άγνωστο όριο.",
  "{count} tokens": "{count} tokens",
  "Tap to change": "Πατήστε για αλλαγή",
  "\"{text}\" is not a number.": "Το «{text}» δεν είναι αριθμός.",
  "The AGENTS.md files are read into every turn: yours, at the root of the "
          "data directory, and the project's, in its workspace: rules the user "
          "wrote down once. The rows below reach further than those two, or keep "
          "one of them out.":
      "Τα αρχεία AGENTS.md διαβάζονται σε κάθε γύρο: το δικό σας, στη ρίζα "
      "του καταλόγου δεδομένων, και του έργου, στον χώρο εργασίας του. "
      "Είναι κανόνες που γράφει ο χρήστης μία φορά. Οι παρακάτω γραμμές "
      "φτάνουν πέρα από αυτά τα δύο ή αφήνουν ένα από αυτά έξω.",
  "Follow @file imports": "Ακολούθηση εισαγωγών @αρχείου",
  "An @path inside an AGENTS.md pulls in the file it names.":
      "Ένα @διαδρομή μέσα σε ένα AGENTS.md φέρνει το αρχείο που ονομάζει.",
  "Nested AGENTS.md": "Εμφωλευμένα AGENTS.md",
  "Reading a file pulls in the AGENTS.md of every directory above it.":
      "Η ανάγνωση ενός αρχείου φέρνει το AGENTS.md κάθε καταλόγου πάνω από "
      "αυτό.",
  "Excluded files": "Εξαιρούμενα αρχεία",
  "Clear exclusions": "Εκκαθάριση εξαιρέσεων",
  "One glob per line. ** spans directories, * and ? do not; a pattern "
          "without a / matches a file name.":
      "Ένα μοτίβο glob ανά γραμμή. Το ** καλύπτει καταλόγους, τα * και ? "
      "όχι· ένα μοτίβο χωρίς / ταιριάζει με όνομα αρχείου.",
  "Auto memory": "Αυτόματη μνήμη",
  "A per-project store of short facts the agent reads into relevant turns "
          "and writes from finished ones.":
      "Ένας χώρος ανά έργο με σύντομα στοιχεία που ο πράκτορας διαβάζει σε "
      "σχετικούς γύρους και γράφει από ολοκληρωμένους.",
  "Keep memories": "Διατήρηση μνημών",
  "Off, the agent keeps no memories and recalls none.":
      "Όταν είναι ανενεργό, ο πράκτορας δεν κρατά αναμνήσεις και δεν "
      "ανακαλεί καμία.",
  "Recall relevant memories": "Ανάκληση σχετικών αναμνήσεων",
  "Each turn is offered the memories its prompt is about.":
      "Σε κάθε γύρο προσφέρονται οι αναμνήσεις που αφορούν την προτροπή "
      "του.",
  "Write memories after a turn": "Εγγραφή αναμνήσεων μετά από γύρο",
  "A background model keeps the facts a finished turn leaves behind. Needs "
          "a model below.":
      "Ένα μοντέλο παρασκηνίου κρατά τα στοιχεία που αφήνει πίσω ένας "
      "ολοκληρωμένος γύρος. Χρειάζεται μοντέλο παρακάτω.",
  "Memory tools": "Εργαλεία μνήμης",
  "The agent can save a memory it judges worth keeping, and search the "
          "store while a turn runs.":
      "Ο πράκτορας μπορεί να αποθηκεύει μια ανάμνηση που κρίνει άξια "
      "διατήρησης και να αναζητά στον χώρο ενώ τρέχει ένας γύρος.",
  "Memory LLM": "LLM μνήμης",
  "What writes memories in the background. Off, extraction is inert and "
          "the store only ever holds what the agent or you saved.":
      "Ό,τι γράφει αναμνήσεις στο παρασκήνιο. Όταν είναι ανενεργό, η "
      "εξαγωγή δεν κάνει τίποτα και ο χώρος κρατά μόνο ό,τι αποθήκευσαν ο "
      "πράκτορας ή εσείς.",
  "Permissions": "Άδειες",
  "Remove rule": "Αφαίρεση κανόνα",
  "Add rule": "Προσθήκη κανόνα",
  "Edit rule": "Επεξεργασία κανόνα",
  "Applies to": "Ισχύει για",
  "Before it runs": "Πριν εκτελεστεί",
  "What it can write to": "Πού μπορεί να γράψει",
  "Folders": "Φάκελοι",
  "Separate folders with commas.": "Χωρίστε τους φακέλους με κόμματα.",
  "Add at least one folder, or pick another option.":
      "Προσθέστε τουλάχιστον έναν φάκελο ή επιλέξτε άλλη επιλογή.",
  "Shell commands (bash)": "Εντολές κελύφους (bash)",
  "{podman,toolbox} *   (* any arguments, {a,b} either)":
      "{podman,toolbox} *   (* οποιαδήποτε ορίσματα, {a,b} το ένα ή το "
      "άλλο)",
  "Reading files (read)": "Ανάγνωση αρχείων (read)",
  "File or folder": "Αρχείο ή φάκελος",
  "~/Projects/x": "~/Projects/x",
  "Writing files (write)": "Εγγραφή αρχείων (write)",
  "Editing files (edit)": "Επεξεργασία αρχείων (edit)",
  "Web fetches (webfetch)": "Λήψεις από τον ιστό (webfetch)",
  "Domain": "Τομέας",
  "example.com   (subdomains included)":
      "example.com   (περιλαμβάνονται οι υποτομείς)",
  "Every tool (*)": "Κάθε εργαλείο (*)",
  "Pattern": "Μοτίβο",
  "a command, a path or a domain": "μια εντολή, μια διαδρομή ή ένας τομέας",
  "Command": "Εντολή",
  "Default (the approval mode decides)":
      "Προεπιλογή (αποφασίζει η λειτουργία έγκρισης)",
  "This rule doesn't change it: the approval mode in Settings decides, as "
          "for any other command (ask every time, let the classifier decide, or "
          "run everything). Pick this when the rule is only about what the command "
          "can write to.":
      "Αυτός ο κανόνας δεν το αλλάζει: αποφασίζει η λειτουργία έγκρισης "
      "στις Ρυθμίσεις, όπως για κάθε άλλη εντολή (ερώτηση κάθε φορά, "
      "απόφαση από τον ταξινομητή ή εκτέλεση όλων). Επιλέξτε το όταν ο "
      "κανόνας αφορά μόνο το πού μπορεί να γράψει η εντολή.",
  "Run without asking": "Εκτέλεση χωρίς ερώτηση",
  "Runs straight away, without the approval banner or the classifier.":
      "Εκτελείται αμέσως, χωρίς το banner έγκρισης ή τον ταξινομητή.",
  "Ask me first": "Ερώτηση πρώτα",
  "Always shows the approval banner, even where the classifier or another "
          "rule would have let it through.":
      "Εμφανίζει πάντα το banner έγκρισης, ακόμη κι αν ο ταξινομητής ή "
      "άλλος κανόνας θα το άφηνε να περάσει.",
  "Block it": "Αποκλεισμός",
  "Never runs. The agent is told the call was blocked by a rule.":
      "Δεν εκτελείται ποτέ. Ο πράκτορας ενημερώνεται ότι η κλήση "
      "αποκλείστηκε από κανόνα.",
  "Default (workspaces only)": "Προεπιλογή (μόνο χώροι εργασίας)",
  "This rule doesn't change it: the command can write inside the chat and "
          "project workspaces and the project's writable directories. Everywhere "
          "else is read-only. Reading is never blocked.":
      "Αυτός ο κανόνας δεν το αλλάζει: η εντολή μπορεί να γράφει μέσα "
      "στους χώρους εργασίας της συνομιλίας και του έργου και στους "
      "εγγράψιμους καταλόγους του έργου. Παντού αλλού είναι μόνο για "
      "ανάγνωση. Η ανάγνωση δεν αποκλείεται ποτέ.",
  "Workspaces and these folders": "Χώροι εργασίας και αυτοί οι φάκελοι",
  "The default, plus the folders below, for the commands this rule matches "
          "only.":
      "Η προεπιλογή, συν οι παρακάτω φάκελοι, μόνο για τις εντολές που "
      "ταιριάζουν με αυτόν τον κανόνα.",
  "Anywhere (no sandbox)": "Οπουδήποτε (χωρίς sandbox)",
  "Runs with your full user permissions, as in your own terminal. For "
          "tools like podman or toolbox that write to system or runtime folders.":
      "Εκτελείται με όλα τα δικαιώματα του χρήστη σας, όπως στο δικό σας "
      "τερματικό. Για εργαλεία όπως το podman ή το toolbox που γράφουν σε "
      "φακέλους συστήματος ή εκτέλεσης.",
  "Also writes to: {folders}": "Γράφει επίσης σε: {folders}",
  "No sandbox": "Χωρίς sandbox",
  "With both on Default, this rule would change nothing.":
      "Με και τα δύο στην Προεπιλογή, αυτός ο κανόνας δεν θα άλλαζε τίποτα.",
  "On Default, this rule would change nothing.":
      "Στην Προεπιλογή, αυτός ο κανόνας δεν θα άλλαζε τίποτα.",
  "Standing rules, consulted before the classifier and the banner. A deny "
          "outranks an ask, which outranks an allow; a command with segments a "
          "rule does not cover still waits.":
      "Μόνιμοι κανόνες, που εξετάζονται πριν από τον ταξινομητή και το "
      "banner. Η απόρριψη υπερισχύει της ερώτησης, που υπερισχύει της "
      "άδειας· μια εντολή με τμήματα που δεν καλύπτει κανένας κανόνας "
      "περιμένει και πάλι.",
  "Take the Welcome Tour": "Ξενάγηση καλωσορίσματος",
  "That file cannot be imported: {why}.":
      "Αυτό το αρχείο δεν μπορεί να εισαχθεί: {why}.",
  "The skill and its files are deleted. A bundled skill of the same name, "
          "if there is one, is back the next time the library loads.":
      "Η δεξιότητα και τα αρχεία της διαγράφονται. Μια ενσωματωμένη "
      "δεξιότητα με το ίδιο όνομα, αν υπάρχει, επανέρχεται την επόμενη "
      "φορά που θα φορτωθεί η βιβλιοθήκη.",
  "Named procedures the agent can load in this project, offered as /name "
          "in the composer. Shown read-only: the entries are this project's, the "
          "default project's, or the app's own.":
      "Επώνυμες διαδικασίες που ο πράκτορας μπορεί να φορτώσει σε αυτό το "
      "έργο, διαθέσιμες ως /όνομα στο πεδίο σύνταξης. Εμφανίζονται μόνο "
      "για ανάγνωση: οι καταχωρίσεις ανήκουν σε αυτό το έργο, στο "
      "προεπιλεγμένο έργο ή στην ίδια την εφαρμογή.",
  "Named procedures the agent can load, offered as /name in the composer. "
          "None are installed yet.":
      "Επώνυμες διαδικασίες που ο πράκτορας μπορεί να φορτώσει, διαθέσιμες "
      "ως /όνομα στο πεδίο σύνταξης. Δεν έχει εγκατασταθεί καμία ακόμη.",
  "Named procedures the agent can load, offered as /name in the composer. "
          "The bundled ones ship with the app; the rest are yours.":
      "Επώνυμες διαδικασίες που ο πράκτορας μπορεί να φορτώσει, διαθέσιμες "
      "ως /όνομα στο πεδίο σύνταξης. Οι ενσωματωμένες συνοδεύουν την "
      "εφαρμογή· οι υπόλοιπες είναι δικές σας.",
  "New skill": "Νέα δεξιότητα",
  "Import skill": "Εισαγωγή δεξιότητας",
  "Not loaded": "Δεν φορτώθηκε",
  "Driver": "Πρόγραμμα οδήγησης",
  "This platform has no terminal, so the agent has no commands to run.":
      "Αυτή η πλατφόρμα δεν έχει τερματικό, οπότε ο πράκτορας δεν έχει "
      "εντολές να εκτελέσει.",
  "What driver to use when running commands. Determines the environment "
          "commands will run in. Commands run in a Linux installed below; with "
          "none, the agent has no terminal.":
      "Ποιο πρόγραμμα οδήγησης θα χρησιμοποιείται για την εκτέλεση "
      "εντολών. Καθορίζει το περιβάλλον στο οποίο θα τρέχουν οι εντολές. "
      "Οι εντολές τρέχουν σε ένα Linux που εγκαθίσταται παρακάτω· χωρίς "
      "κανένα, ο πράκτορας δεν έχει τερματικό.",
  "What driver to use when running commands. Determines the environment "
          "commands will run in.":
      "Ποιο πρόγραμμα οδήγησης θα χρησιμοποιείται για την εκτέλεση "
      "εντολών. Καθορίζει το περιβάλλον στο οποίο θα τρέχουν οι εντολές.",
  "Commands run on": "Οι εντολές τρέχουν σε",
  "Host": "Κεντρικό σύστημα",
  "This environment does not support sandboxing. Sandbox is not enforced.":
      "Αυτό το περιβάλλον δεν υποστηρίζει sandbox. Το sandbox δεν "
      "επιβάλλεται.",
  "This environment supports sandboxing, but it is disabled. Enable it in "
          "Settings > Terminal > Sandbox.":
      "Αυτό το περιβάλλον υποστηρίζει sandbox, αλλά είναι "
      "απενεργοποιημένο. Ενεργοποιήστε το από τις Ρυθμίσεις > Τερματικό > "
      "Sandbox.",
  "Sandboxing is enforced.": "Το sandbox επιβάλλεται.",
  "Commands may write only to the workspaces and the directories granted. "
          "A project can override this.":
      "Οι εντολές μπορούν να γράφουν μόνο στους χώρους εργασίας και στους "
      "καταλόγους που έχουν δοθεί. Ένα έργο μπορεί να το παρακάμψει.",
  "Off: this chat's commands write wherever you can.":
      "Ανενεργό: οι εντολές αυτής της συνομιλίας γράφουν όπου μπορείτε κι "
      "εσείς.",
  "Off: commands write wherever you can.":
      "Ανενεργό: οι εντολές γράφουν όπου μπορείτε κι εσείς.",
  "Available": "Διαθέσιμα",
  "Downloaded once and kept outside the app's data, so a backup does not "
          "carry it and a restore does not delete it.":
      "Γίνεται λήψη μία φορά και φυλάσσεται εκτός των δεδομένων της "
      "εφαρμογής, οπότε ένα αντίγραφο ασφαλείας δεν το περιλαμβάνει και "
      "μια επαναφορά δεν το διαγράφει.",
  "No build for this device": "Δεν υπάρχει έκδοση για αυτή τη συσκευή",
  "{arch} · {size} to download · {manager} for everything else":
      "{arch} · {size} προς λήψη · {manager} για όλα τα υπόλοιπα",
  "Delete {name}?": "Διαγραφή του «{name}»;",
  "Everything installed in it goes with it, and the agent has no terminal "
          "until a Linux is installed again.":
      "Ό,τι έχει εγκατασταθεί σε αυτό διαγράφεται μαζί του και ο πράκτορας "
      "δεν έχει τερματικό μέχρι να εγκατασταθεί ξανά ένα Linux.",
  "Everything installed in it goes with it.":
      "Ό,τι έχει εγκατασταθεί σε αυτό διαγράφεται μαζί του.",
  "What listens and what speaks. A model on this device keeps what is said "
          "here; a provider's is sent the recording, or the reply, to turn into "
          "the other.":
      "Τι ακούει και τι μιλά. Ένα μοντέλο σε αυτή τη συσκευή κρατά ό,τι "
      "λέγεται εδώ· σε ένα μοντέλο παρόχου στέλνεται η ηχογράφηση ή η "
      "απάντηση για να μετατραπεί στο άλλο.",
  "Recognition model": "Μοντέλο αναγνώρισης",
  "Nothing to listen with: voice mode stays off. Read-aloud needs only a "
          "speech model.":
      "Τίποτα για να ακούσει: η λειτουργία φωνής μένει ανενεργή. Η "
      "ανάγνωση φωναχτά χρειάζεται μόνο μοντέλο ομιλίας.",
  "Speech model": "Μοντέλο ομιλίας",
  "Nothing to speak with: replies are not read out.":
      "Τίποτα για να μιλήσει: οι απαντήσεις δεν διαβάζονται φωναχτά.",
  "Touch to speak": "Πατήστε για να μιλήσετε",
  "Open the microphone only while the Talk button is held, instead of "
          "listening the whole time. For noisy rooms, where anything loud enough "
          "is transcribed and answered.":
      "Το μικρόφωνο ανοίγει μόνο όσο κρατάτε πατημένο το κουμπί ομιλίας, "
      "αντί να ακούει συνεχώς. Για θορυβώδεις χώρους, όπου ό,τι ακούγεται "
      "αρκετά δυνατά μεταγράφεται και απαντάται.",
  "Hear this voice": "Ακρόαση αυτής της φωνής",
  "None sent": "Δεν στέλνεται καμία",
  "The provider's own name for one, such as alloy for OpenAI. Some "
          "providers refuse a request without one.":
      "Το όνομα που δίνει ο πάροχος σε μια φωνή, όπως το alloy για την "
      "OpenAI. Ορισμένοι πάροχοι αρνούνται αίτημα χωρίς φωνή.",
  "As the provider names it": "Όπως την ονομάζει ο πάροχος",
  "This device has nothing to hear with. Android gives a recognizer the "
          "microphone only where it is the one set as the system's voice-input "
          "service — set one there (Settings → Apps → Default apps → Digital "
          "assistant app → Voice input), or download a model in Settings > "
          "On-device.":
      "Αυτή η συσκευή δεν έχει τίποτα για να ακούσει. Το Android δίνει το "
      "μικρόφωνο σε έναν αναγνωριστή μόνο όταν αυτός είναι ορισμένος ως η "
      "υπηρεσία φωνητικής εισαγωγής του συστήματος. Ορίστε έναν εκεί "
      "(Ρυθμίσεις → Εφαρμογές → Προεπιλεγμένες εφαρμογές → Εφαρμογή "
      "ψηφιακού βοηθού → Φωνητική εισαγωγή) ή κάντε λήψη ενός μοντέλου "
      "στις Ρυθμίσεις > Στη συσκευή.",
  "This device has nothing to speak with. Voice mode uses the engines the "
          "platform provides, and one without the usual speech apps may have none "
          "installed. Either of these adds one, and works for every app rather "
          "than only this one:":
      "Αυτή η συσκευή δεν έχει τίποτα για να μιλήσει. Η λειτουργία φωνής "
      "χρησιμοποιεί τις μηχανές που παρέχει η πλατφόρμα και μια συσκευή "
      "χωρίς τις συνηθισμένες εφαρμογές ομιλίας μπορεί να μην έχει καμία. "
      "Καθεμία από αυτές προσθέτει μία και λειτουργεί για κάθε εφαρμογή, "
      "όχι μόνο για αυτή:",
  "RHVoice — speech synthesis": "RHVoice — σύνθεση ομιλίας",
  "FUTO Voice Input — speech recognition":
      "FUTO Voice Input — αναγνώριση ομιλίας",
  "Voice {n}": "Φωνή {n}",
  "Language": "Γλώσσα",
  "Device language": "Γλώσσα συσκευής",
  "Assistant": "Βοηθός",
  "Android's assistant gesture opens Entoli on a new chat, once Entoli is "
          "picked as the assistant in the system's settings. Nothing else uses "
          "these.":
      "Η χειρονομία βοηθού του Android ανοίγει το Entoli σε μια νέα "
      "συνομιλία, αφού το Entoli επιλεγεί ως βοηθός στις ρυθμίσεις του "
      "συστήματος. Τίποτα άλλο δεν τις χρησιμοποιεί.",
  "Opens": "Ανοίγει",
  "Deleting {n} chat in the project": "Διαγραφή {n} συνομιλίας στο έργο",
  "Deleting {n} chats in the project": "Διαγραφή {n} συνομιλιών στο έργο",
  "General instructions": "Γενικές οδηγίες",
  "The date of birth is written YYYY-MM-DD.":
      "Η ημερομηνία γέννησης γράφεται ΕΕΕΕ-ΜΜ-ΗΗ.",
  "Your name": "Το όνομά σας",
  "Age not set": "Δεν έχει οριστεί ηλικία",
  "Religion not set": "Δεν έχει οριστεί θρήσκευμα",
  "Profession not set": "Δεν έχει οριστεί επάγγελμα",
  "{n} year old": "{n} έτους",
  "{n} years old": "{n} ετών",
  "General": "Γενικά",
  "Providers": "Πάροχοι",
  "On-device": "Στη συσκευή",
  "LLMs": "LLM",
  "Image Generation": "Δημιουργία εικόνων",
  "Triggers": "Εναύσματα",
  "Terminal": "Τερματικό",
  "Agent Browser": "Πρόγραμμα περιήγησης πράκτορα",
  "Sync": "Συγχρονισμός",
  "Data": "Δεδομένα",
  "Welcome": "Καλώς ήρθατε",
  "Shortcuts": "Συντομεύσεις",
  "Reset to the default": "Επαναφορά στην προεπιλογή",
  "Reset to the default ({value})": "Επαναφορά στην προεπιλογή ({value})",
  "It": "Η ρύθμιση",
  "{title} is back to the default.": "{title}: επαναφορά στην προεπιλογή.",
  "{title} is back to the default ({value}).":
      "{title}: επαναφορά στην προεπιλογή ({value}).",
  "the app's": "της εφαρμογής",
  "the default project's": "του προεπιλεγμένου έργου",
  "the project's": "του έργου",
  "the chat's": "της συνομιλίας",
  "Use {owner} setting": "Χρήση της ρύθμισης {owner}",
  "Use {owner} setting ({value})": "Χρήση της ρύθμισης {owner} ({value})",
  "{title} follows {owner} setting again.":
      "{title}: ακολουθεί ξανά τη ρύθμιση {owner}.",
  "{title} follows {owner} setting ({value}) again.":
      "{title}: ακολουθεί ξανά τη ρύθμιση {owner} ({value}).",
  "Reset to {label}": "Επαναφορά σε {label}",
  "{title} is back to {label}.": "{title}: επαναφορά σε {label}.",
  "Edit {label}": "Επεξεργασία: {label}",
  "Log": "Αρχείο καταγραφής",
  "Collapse {title}": "Σύμπτυξη: {title}",
  "Expand {title}": "Ανάπτυξη: {title}",
  "Add variable": "Προσθήκη μεταβλητής",
  "Value": "Τιμή",
  "Default ({inherited})": "Προεπιλογή ({inherited})",
  "{option} · default": "{option} · προεπιλογή",
  "Partly on": "Μερικώς ενεργό",
  "This deletes the Byte Repair workspace (cloned repos, scratch files) and all chats in the project.":
      "Διαγράφονται ο χώρος εργασίας του Byte Repair (κλωνοποιημένα αποθετήρια, "
      "πρόχειρα αρχεία) και όλες οι συνομιλίες του έργου.",
  "This deletes {environment}, the Byte Repair workspace (cloned repos, scratch files), and all chats in the project.":
      "Διαγράφονται {environment}, ο χώρος εργασίας του Byte Repair "
      "(κλωνοποιημένα αποθετήρια, πρόχειρα αρχεία) και όλες οι συνομιλίες του "
      "έργου.",
  "the links the setup made to Homebrew's tools (Homebrew keeps what it installed)":
      "οι σύνδεσμοι που δημιούργησε η εγκατάσταση προς τα εργαλεία του Homebrew "
      "(το Homebrew κρατά ό,τι εγκατέστησε)",
  "the tools the setup fetched into the app's cache directory":
      "τα εργαλεία που κατέβασε η εγκατάσταση στον φάκελο προσωρινών αρχείων "
      "της εφαρμογής",
  "The tools stay installed in the Linux, which other projects share.":
      "Τα εργαλεία παραμένουν εγκατεστημένα στο Linux, που το μοιράζονται και "
      "άλλα έργα.",
  "Run Setup to use Byte Repair again.":
      "Εκτελέστε την εγκατάσταση για να χρησιμοποιήσετε ξανά το Byte Repair.",
};
