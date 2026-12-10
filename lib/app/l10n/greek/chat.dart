/// The chat page, its composer and voice mode.
const greekChat = <String, String>{
  "Chat failed": "Η συνομιλία απέτυχε",
  "The turn failed.": "Ο γύρος απέτυχε.",
  "{label}: {amount} left": "{label}: απομένουν {amount}",
  "{percent}% used": "Χρησιμοποιήθηκε το {percent}%",
  "{used} of {max}": "{used} από {max}",
  "{used} of {max} requests": "{used} από {max} αιτήματα",
  "{used} of {max} tokens": "{used} από {max} tokens",
  "resets {when}": "επαναφορά {when}",
  "blank page": "κενή σελίδα",
  "Browser · {where}": "Πρόγραμμα περιήγησης · {where}",
  "Browser · {where} · hidden from the agent":
      "Πρόγραμμα περιήγησης · {where} · κρυφό από τον πράκτορα",
  "Watch the agent's browser":
      "Παρακολούθηση του προγράμματος περιήγησης του πράκτορα",
  "{n} browser running": "{n} πρόγραμμα περιήγησης σε λειτουργία",
  "{n} browsers running": "{n} προγράμματα περιήγησης σε λειτουργία",
  "{n} background task running": "{n} εργασία παρασκηνίου σε εκτέλεση",
  "{n} background tasks running": "{n} εργασίες παρασκηνίου σε εκτέλεση",
  "{n} sub-agent running": "{n} υποπράκτορας σε εκτέλεση",
  "{n} sub-agents running": "{n} υποπράκτορες σε εκτέλεση",
  "The conversation and its sub-agents always go. Anyone with the link can read all of it.":
      "Η συνομιλία και οι υποπράκτορές της περιλαμβάνονται πάντα. Όποιος έχει τον σύνδεσμο μπορεί να τη διαβάσει ολόκληρη.",
  "The conversation and its sub-agents always go. Anyone with the file can read all of it.":
      "Η συνομιλία και οι υποπράκτορές της περιλαμβάνονται πάντα. Όποιος έχει το αρχείο μπορεί να τη διαβάσει ολόκληρη.",
  "Measuring the link…": "Μέτρηση του συνδέσμου…",
  "Too long to share as a link, even with no files: {size} of {max}.":
      "Πολύ μεγάλη για κοινοποίηση με σύνδεσμο, ακόμη και χωρίς αρχεία: {size} από {max}.",
  "Too long for a link: what is in red is left out. Untick something to keep the rest.":
      "Πολύ μεγάλη για σύνδεσμο: ό,τι είναι με κόκκινο αφήνεται εκτός. Αποεπιλέξτε κάτι για να κρατήσετε τα υπόλοιπα.",
  "{size} of {max} of link.": "{size} από {max} του συνδέσμου.",
  "Measuring the file…": "Μέτρηση του αρχείου…",
  "{size} in all.": "{size} συνολικά.",
  "Edit message": "Επεξεργασία μηνύματος",
  "Message": "Μήνυμα",
  "Temporary chat expired": "Η προσωρινή συνομιλία έληξε",
  "This temporary chat has passed its expiry. Turn temporary chat off to keep it, or delete it now.":
      "Αυτή η προσωρινή συνομιλία έχει λήξει. Απενεργοποιήστε την προσωρινή συνομιλία για να την κρατήσετε ή διαγράψτε την τώρα.",
  "Keep": "Διατήρηση",
  "Chat settings": "Ρυθμίσεις συνομιλίας",
  "Type / for commands, @ for agents.":
      "Πληκτρολογήστε / για εντολές, @ για πράκτορες.",
  "No messages yet": "Κανένα μήνυμα ακόμη",
  "(untitled)": "(χωρίς τίτλο)",
  "Chat settings saved.": "Οι ρυθμίσεις συνομιλίας αποθηκεύτηκαν.",
  "Chat Settings": "Ρυθμίσεις συνομιλίας",
  "Could not read the settings: {error}":
      "Δεν ήταν δυνατή η ανάγνωση των ρυθμίσεων: {error}",
  "Chat ID": "Αναγνωριστικό συνομιλίας",
  "Copied chat ID": "Το αναγνωριστικό αντιγράφηκε",
  "Chat workspace": "Χώρος εργασίας συνομιλίας",
  "What fills the model's window": "Τι γεμίζει το παράθυρο του μοντέλου",
  "A link anyone can read it from":
      "Σύνδεσμος από τον οποίο μπορεί να τη διαβάσει οποιοσδήποτε",
  "Delete Chat": "Διαγραφή συνομιλίας",
  "Delete chat?": "Διαγραφή συνομιλίας;",
  "Delete this chat and all its files? This cannot be undone.":
      "Διαγραφή αυτής της συνομιλίας και όλων των αρχείων της; Η ενέργεια δεν αναιρείται.",
  "Project memory is off in this project's settings.":
      "Η μνήμη έργου είναι απενεργοποιημένη στις ρυθμίσεις αυτού του έργου.",
  "Model": "Μοντέλο",
  "LLM": "LLM",
  "Agent": "Πράκτορας",
  "Memory": "Μνήμη",
  "Off, the agent reads, recalls and keeps no memories in this chat.":
      "Όταν είναι ανενεργό, ο πράκτορας δεν διαβάζει, δεν ανακαλεί και δεν κρατά μνήμες σε αυτή τη συνομιλία.",
  "Temporary chat": "Προσωρινή συνομιλία",
  "This chat is pinned and cannot be temporary.":
      "Αυτή η συνομιλία είναι καρφιτσωμένη και δεν μπορεί να είναι προσωρινή.",
  "Delete after": "Διαγραφή μετά από",
  "Nothing measured yet": "Δεν έχει μετρηθεί τίποτα ακόμη",
  "The context is measured on each request. Send a message to see it.":
      "Τα συμφραζόμενα μετριούνται σε κάθε αίτημα. Στείλτε ένα μήνυμα για να τα δείτε.",
  "The total is the provider's count where it reports one. The split is estimated at four characters a token.":
      "Το σύνολο είναι η καταμέτρηση του παρόχου, όταν την αναφέρει. Η κατανομή εκτιμάται σε τέσσερις χαρακτήρες ανά token.",
  "Auto-compact {percent}%": "Αυτόματη συμπύκνωση {percent}%",
  "tokens": "tokens",
  "System prompt": "Προτροπή συστήματος",
  "Tool definitions": "Ορισμοί εργαλείων",
  "Profile": "Προφίλ",
  "Share link copied": "Ο σύνδεσμος κοινοποίησης αντιγράφηκε",
  "Exported {name}": "Εξήχθη το {name}",
  "Could not export this chat: {error}":
      "Δεν ήταν δυνατή η εξαγωγή της συνομιλίας: {error}",
  "Could not share this chat: {error}":
      "Δεν ήταν δυνατή η κοινοποίηση της συνομιλίας: {error}",
  "The files changed while picking them. Try again.":
      "Τα αρχεία άλλαξαν κατά την επιλογή. Δοκιμάστε ξανά.",
  "Secret or build folder": "Φάκελος με μυστικά ή build",
  "Secret or build file": "Αρχείο με μυστικά ή build",
  "Chat Attachments": "Συνημμένα συνομιλίας",
  "{n} file, {size}": "{n} αρχείο, {size}",
  "{n} files, {size}": "{n} αρχεία, {size}",
  "Hide attachments": "Απόκρυψη συνημμένων",
  "Show attachments": "Εμφάνιση συνημμένων",
  "Search files to share": "Αναζήτηση αρχείων προς κοινοποίηση",
  "No file matches": "Κανένα αρχείο δεν ταιριάζει",
  "Run without the sandbox?": "Εκτέλεση χωρίς το sandbox;",
  "Always in chat": "Πάντα στη συνομιλία",
  "Always in project": "Πάντα στο έργο",
  "The agent wants to upload files": "Ο πράκτορας θέλει να ανεβάσει αρχεία",
  "The agent wants to upload files to {host}":
      "Ο πράκτορας θέλει να ανεβάσει αρχεία στο {host}",
  "The agent wants to upload a file":
      "Ο πράκτορας θέλει να ανεβάσει ένα αρχείο",
  "The agent wants to upload a file to {host}":
      "Ο πράκτορας θέλει να ανεβάσει ένα αρχείο στο {host}",
  "See the page": "Προβολή σελίδας",
  "You choose what is sent. Sending a message cancels it.":
      "Εσείς επιλέγετε τι θα σταλεί. Η αποστολή μηνύματος το ακυρώνει.",
  "Upload": "Ανέβασμα",
  "Choose file…": "Επιλογή αρχείου…",
  "Choose again…": "Νέα επιλογή…",
  "Typed into the page by the app. The agent never sees it.":
      "Πληκτρολογείται στη σελίδα από την εφαρμογή. Ο πράκτορας δεν το βλέπει ποτέ.",
  "Decline": "Άρνηση",
  "Cut": "Αποκοπή",
  "Select all": "Επιλογή όλων",
  "Forward": "Επόμενη",
  "Reload": "Επαναφόρτωση",
  "Browser": "Πρόγραμμα περιήγησης",
  "Closed": "Κλειστό",
  "Open in a window": "Άνοιγμα σε παράθυρο",
  "Hide from agent": "Απόκρυψη από τον πράκτορα",
  "Give back to agent": "Επιστροφή στον πράκτορα",
  "Quit the browser": "Έξοδος από το πρόγραμμα περιήγησης",
  "{reason}. The agent can do nothing in the browser until you give it back.":
      "{reason}. Ο πράκτορας δεν μπορεί να κάνει τίποτα στο πρόγραμμα περιήγησης μέχρι να του το επιστρέψετε.",
  "Hidden from the agent": "Κρυφό από τον πράκτορα",
  "The browser has closed.": "Το πρόγραμμα περιήγησης έκλεισε.",
  "Message...": "Μήνυμα...",
  "Attach or insert": "Επισύναψη ή εισαγωγή",
  "Voice mode": "Λειτουργία φωνής",
  "Send after this turn (Alt+Enter)":
      "Αποστολή μετά από αυτόν τον γύρο (Alt+Enter)",
  "Copied working directory": "Ο κατάλογος εργασίας αντιγράφηκε",
  "Remove quote": "Αφαίρεση παράθεσης",
  "Image": "Εικόνα",
  "Camera": "Κάμερα",
  "New Goal": "Νέος στόχος",
  "Shell command": "Εντολή shell",
  "Run": "Εκτέλεση",
  "Send now, read at its next step":
      "Άμεση αποστολή, ανάγνωση στο επόμενο βήμα",
  "Compact": "Συμπύκνωση",
  "Set goal": "Ορισμός στόχου",
  "Resume goal": "Συνέχιση στόχου",
  "Pause goal": "Παύση στόχου",
  "Clear goal": "Διαγραφή στόχου",
  "Show goal": "Εμφάνιση στόχου",
  "{status}: {objective}": "{status}: {objective}",
  "Goal active": "Ενεργός στόχος",
  "Pause the goal": "Παύση του στόχου",
  "Resume the goal": "Συνέχιση του στόχου",
  "Clear the goal": "Διαγραφή του στόχου",
  "Could not enable this chat: {error}":
      "Δεν ήταν δυνατή η ενεργοποίηση της συνομιλίας: {error}",
  "This conversation is imported, and is enabled on the device it is on.":
      "Αυτή η συνομιλία έχει εισαχθεί και ενεργοποιείται στη συσκευή όπου βρίσκεται.",
  "This conversation is imported, make sure you trust it before running it. Any previous message, thinking fragment, or file could be malicious.":
      "Αυτή η συνομιλία έχει εισαχθεί· βεβαιωθείτε ότι την εμπιστεύεστε πριν την εκτελέσετε. Κάθε προηγούμενο μήνυμα, τμήμα σκέψης ή αρχείο μπορεί να είναι κακόβουλο.",
  "Enable Chat": "Ενεργοποίηση συνομιλίας",
  "Enable and Import": "Ενεργοποίηση και εισαγωγή",
  "Setup required before this project can be used.":
      "Απαιτείται ρύθμιση πριν χρησιμοποιηθεί αυτό το έργο.",
  "{device} · offline": "{device} · εκτός σύνδεσης",
  "Question {n} of {total}": "Ερώτηση {n} από {total}",
  "Something else — type your own answer":
      "Κάτι άλλο — γράψτε τη δική σας απάντηση",
  "Unfinished turn from {age}": "Ημιτελής γύρος, {age}",
  "Step limit reached": "Συμπληρώθηκε το όριο βημάτων",
  "at the next step": "στο επόμενο βήμα",
  "Send after this turn instead": "Αποστολή μετά από αυτόν τον γύρο",
  "Take back": "Ανάκληση",
  "Hide the tasks": "Απόκρυψη εργασιών",
  "Show the tasks": "Εμφάνιση εργασιών",
  "Offline — showing what this device last had":
      "Εκτός σύνδεσης — εμφανίζονται τα τελευταία δεδομένα αυτής της συσκευής",
  "{device} is offline": "Η συσκευή {device} είναι εκτός σύνδεσης",
  "On {device}": "Στη συσκευή {device}",
  "{device} is offline. These settings can be changed once it is back.":
      "Η συσκευή {device} είναι εκτός σύνδεσης. Οι ρυθμίσεις αυτές μπορούν να αλλάξουν όταν επανέλθει.",
  "This project lives on {device}.":
      "Αυτό το έργο βρίσκεται στη συσκευή {device}.",
  "This chat lives on {device}.":
      "Αυτή η συνομιλία βρίσκεται στη συσκευή {device}.",
  "Rename chat": "Μετονομασία συνομιλίας",
  "Chat title": "Τίτλος συνομιλίας",
  "Delete \"{title}\"? This cannot be undone.":
      "Διαγραφή της «{title}»; Η ενέργεια δεν αναιρείται.",
  "Could not open the artifact — the device it was made on is away, or it is no longer there.":
      "Δεν ήταν δυνατό το άνοιγμα του artifact — η συσκευή όπου δημιουργήθηκε είναι μακριά ή δεν υπάρχει πια.",
  "Copy link": "Αντιγραφή συνδέσμου",
  "Copied link": "Ο σύνδεσμος αντιγράφηκε",
  "Open in browser": "Άνοιγμα στο πρόγραμμα περιήγησης",
  "Failed to open the artifact: {error}":
      "Αποτυχία ανοίγματος του artifact: {error}",
  "Shared workspace": "Κοινός χώρος εργασίας",
  "Share {n} File To": "Κοινοποίηση {n} αρχείου σε",
  "Share {n} Files To": "Κοινοποίηση {n} αρχείων σε",
  "Could not save: {error}": "Δεν ήταν δυνατή η αποθήκευση: {error}",
  "Saved {name} to {title}": "Το {name} αποθηκεύτηκε σε {title}",
  "Saved {n} files to {title}": "{n} αρχεία αποθηκεύτηκαν σε {title}",
  "An imported chat runs nothing until it is enabled.":
      "Μια εισαγμένη συνομιλία δεν εκτελεί τίποτα μέχρι να ενεργοποιηθεί.",
  "Voice mode needs two models": "Η φωνητική λειτουργία χρειάζεται δύο μοντέλα",
  "One to hear you and one to answer, downloaded to this device. Settings has the list.":
      "Ένα για να σας ακούει και ένα για να απαντά, κατεβασμένα σε αυτή τη συσκευή. Η λίστα βρίσκεται στις Ρυθμίσεις.",
  "Open settings": "Άνοιγμα ρυθμίσεων",
  "Voice": "Φωνή",
  "Talk": "Ομιλία",
  "Hold to talk": "Κρατήστε πατημένο για ομιλία",
  "Stop the reply": "Διακοπή της απάντησης",
  "Back to typing": "Επιστροφή στην πληκτρολόγηση",
  "Ready": "Έτοιμο",
  "Paused": "Σε παύση",
  "Starting": "Εκκίνηση",
  "Listening": "Ακρόαση",
  "Speaking": "Ομιλία",
  "Failed": "Απέτυχε",
  "Open the microphone": "Άνοιγμα μικροφώνου",
  "Shut the microphone": "Κλείσιμο μικροφώνου",
  "Listen": "Ακρόαση",
  "Mute": "Σίγαση",
  "No speech model is picked.": "Δεν έχει επιλεγεί μοντέλο ομιλίας.",
  "Pick a recognition model and a speech model in Settings first.":
      "Επιλέξτε πρώτα μοντέλο αναγνώρισης και μοντέλο ομιλίας στις Ρυθμίσεις.",
  "The message did not reach the other device.":
      "Το μήνυμα δεν έφτασε στην άλλη συσκευή.",
  "Where its cards were moved to": "Πού μετακινήθηκαν οι κάρτες της",
  "Could not read this chat: {error}":
      "Δεν ήταν δυνατή η ανάγνωση της συνομιλίας: {error}",
};
