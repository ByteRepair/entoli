/// Skills, agents, the marketplace, avatars, memories and the profile.
const greekLibrary = <String, String>{
  "Edit skill": "Επεξεργασία δεξιότητας",
  "The skill package could not be read. It may have been deleted with the chat.":
      "Το πακέτο της δεξιότητας δεν μπόρεσε να διαβαστεί. Ίσως διαγράφηκε μαζί με τη συνομιλία.",
  "The skill's files could not be read. It may have been removed.":
      "Τα αρχεία της δεξιότητας δεν μπόρεσαν να διαβαστούν. Ίσως έχει αφαιρεθεί.",
  "Fix it with Edit skill.": "Διορθώστε το με την «Επεξεργασία δεξιότητας».",
  "Fix the SKILL.md and import the skill again.":
      "Διορθώστε το SKILL.md και εισαγάγετε ξανά τη δεξιότητα.",
  "Does not conform": "Δεν συμμορφώνεται",
  "The loader skips it until its SKILL.md is fixed:":
      "Ο φορτωτής την παραλείπει μέχρι να διορθωθεί το SKILL.md της:",
  "no SKILL.md in it": "δεν περιέχει SKILL.md",
  "Details": "Λεπτομέρειες",
  "License": "Άδεια χρήσης",
  "Compatibility": "Συμβατότητα",
  "Allowed tools": "Επιτρεπόμενα εργαλεία",
  "placeholder data": "δεδομένα δοκιμής",
  "Lowercase letters, digits and single hyphens, up to {n} characters.":
      "Πεζά γράμματα, ψηφία και μονές παύλες, έως {n} χαρακτήρες.",
  "This project already has a skill called {name}.":
      "Αυτό το έργο έχει ήδη δεξιότητα με το όνομα {name}.",
  "Up to {n} characters.": "Έως {n} χαρακτήρες.",
  "About it": "Σχετικά με αυτήν",
  "Offered as /name in the composer. The description is what the agent reads to decide when to load it.":
      "Προσφέρεται ως /όνομα στο πεδίο σύνταξης. Η περιγραφή είναι αυτό που διαβάζει ο πράκτορας για να αποφασίσει πότε θα τη φορτώσει.",
  "What it does, and when the agent should use it":
      "Τι κάνει και πότε πρέπει να τη χρησιμοποιεί ο πράκτορας",
  "Installing": "Η εγκατάσταση",
  "Importing": "Η εισαγωγή",
  "Installed": "Εγκαταστάθηκε",
  "Imported": "Εισήχθη",
  "{verb} {name}.": "{verb}: {name}.",
  "{verb} {name} to {project}.": "{verb}: {name} στο έργο {project}.",
  "Replace {name}?": "Αντικατάσταση του {name};",
  "A skill with that name is already installed there. {doing} this one replaces it, files included.":
      "Εκεί υπάρχει ήδη εγκατεστημένη δεξιότητα με αυτό το όνομα. {doing} αυτής την αντικαθιστά, μαζί με τα αρχεία της.",
  "An agent with that name is already installed. {doing} this one replaces it.":
      "Υπάρχει ήδη εγκατεστημένος πράκτορας με αυτό το όνομα. {doing} αυτού τον αντικαθιστά.",
  "This agent cannot be installed: its name cannot be a file name.":
      "Αυτός ο πράκτορας δεν μπορεί να εγκατασταθεί: το όνομά του δεν μπορεί να είναι όνομα αρχείου.",
  "No installable package is served for this skill.":
      "Δεν παρέχεται πακέτο προς εγκατάσταση για αυτή τη δεξιότητα.",
  "This link is incomplete: it was cut short on its way here, so there is nothing to install. Ask for it again, or for the file.":
      "Ο σύνδεσμος είναι ελλιπής: κόπηκε καθ' οδόν, οπότε δεν υπάρχει τίποτα προς εγκατάσταση. Ζητήστε τον ξανά ή ζητήστε το αρχείο.",
  "The link names no agent.": "Ο σύνδεσμος δεν κατονομάζει κάποιον πράκτορα.",
  "Marketplace · {kind}": "Κατάλογος · {kind}",
  "Install agent": "Εγκατάσταση πράκτορα",
  "This agent cannot be installed: there is no prompt in it.":
      "Αυτός ο πράκτορας δεν μπορεί να εγκατασταθεί: δεν περιέχει προτροπή.",
  "This entry ships no README.": "Αυτή η καταχώριση δεν περιλαμβάνει README.",
  "The marketplace lists no skills yet.":
      "Ο κατάλογος δεν περιέχει ακόμη δεξιότητες.",
  "The marketplace lists no agents yet.":
      "Ο κατάλογος δεν περιέχει ακόμη πράκτορες.",
  "Nothing matches \"{query}\".": "Δεν ταιριάζει τίποτα με «{query}».",
  "Collections": "Συλλογές",
  "Nothing matches here.": "Εδώ δεν ταιριάζει τίποτα.",
  "External": "Εξωτερικό",
  "{n} skill": "{n} δεξιότητα",
  "{n} skills": "{n} δεξιότητες",
  "{n} agent": "{n} πράκτορας",
  "{n} agents": "{n} πράκτορες",
  "Author": "Δημιουργός",
  "Authors": "Δημιουργοί",
  "Version": "Έκδοση",
  "Tags": "Ετικέτες",
  "Source": "Πηγή",
  "by {name}": "από {name}",
  "by {name} and {n} more": "από {name} και {n} ακόμη",
  "Filter by tag": "Φιλτράρισμα ανά ετικέτα",
  "Remove {tag}": "Αφαίρεση του {tag}",
  "Clear": "Εκκαθάριση",
  "Search tags": "Αναζήτηση ετικετών",
  "No tag narrows this list.": "Καμία ετικέτα δεν περιορίζει αυτή τη λίστα.",
  "No tag matches \"{search}\".": "Καμία ετικέτα δεν ταιριάζει με «{search}».",
  "Could not reach the marketplace.":
      "Δεν ήταν δυνατή η πρόσβαση στον κατάλογο.",
  "Deleted {name}.": "Το {name} διαγράφηκε.",
  "Imported {n} avatars.": "Εισήχθησαν {n} avatars.",
  "{name} — yours": "{name} — δικό σας",
  "Delete {name}": "Διαγραφή του {name}",
  "{name} (default)": "{name} (προεπιλογή)",
  "Custom {colour}": "Προσαρμοσμένο {colour}",
  "Custom colour": "Προσαρμοσμένο χρώμα",
  "Reset to its own colour, {ownName}":
      "Επαναφορά στο δικό του χρώμα, {ownName}",
  "Import new looks using the {spec} spec. Add the bot-avatar-creator skill from the Entoli marketplace to let Entoli make one for you.":
      "Εισαγάγετε νέες εμφανίσεις με την προδιαγραφή {spec}. Προσθέστε τη δεξιότητα bot-avatar-creator από τον κατάλογο του Entoli, για να δημιουργήσει το Entoli μία για εσάς.",
  "Installed {names}.": "Εγκαταστάθηκαν: {names}.",
  "Use": "Χρήση",
  "Bots": "Bots",
  "Bot Avatar": "Bot Avatar",
  "Bot Avatars": "Bot Avatars",
  "Install Bot Avatar": "Εγκατάσταση Bot Avatar",
  "Hex": "Hex",
  "Hue": "Απόχρωση",
  "Saturation": "Κορεσμός",
  "Brightness": "Φωτεινότητα",
  "White": "Λευκό",
  "Brown": "Καφέ",
  "Red": "Κόκκινο",
  "Orange": "Πορτοκαλί",
  "Amber": "Κεχριμπαρί",
  "Green": "Πράσινο",
  "Teal": "Τιρκουάζ",
  "Blue": "Μπλε",
  "Purple": "Μοβ",
  "Pink": "Ροζ",
  "Gray": "Γκρι",
  "New memory": "Νέα μνήμη",
  "A fact worth keeping: a preference, a decision, a learned detail.":
      "Ένα στοιχείο που αξίζει να κρατηθεί: μια προτίμηση, μια απόφαση, μια λεπτομέρεια που μάθατε.",
  "Delete memory?": "Διαγραφή της μνήμης;",
  "Delete \"{shown}\"?": "Διαγραφή του «{shown}»;",
  "Add a memory": "Προσθήκη μνήμης",
  "Search memories": "Αναζήτηση μνημών",
  "No memories yet": "Δεν υπάρχουν ακόμη μνήμες",
  "No memories match": "Καμία μνήμη δεν ταιριάζει",
  "Facts the agent keeps, and ones you add, land here.":
      "Τα στοιχεία που κρατά ο πράκτορας και όσα προσθέτετε εμφανίζονται εδώ.",
  "Nothing the store holds is about “{query}”.":
      "Καμία από τις μνήμες δεν αφορά «{query}».",
  "{byline} · pinned": "{byline} · καρφιτσωμένη",
  "Pin: in every turn": "Καρφίτσωμα: σε κάθε γύρο",
  "Delete memory": "Διαγραφή μνήμης",
  "{when} · added by you": "{when} · προστέθηκε από εσάς",
  "{when} · kept by the agent": "{when} · κρατήθηκε από τον πράκτορα",
  "The memory could not be saved.": "Δεν ήταν δυνατή η αποθήκευση της μνήμης.",
  "Four is the most that can be pinned.":
      "Μπορούν να καρφιτσωθούν το πολύ τέσσερις.",
  "The pin could not be changed.": "Δεν ήταν δυνατή η αλλαγή της καρφίτσας.",
  "The memory could not be deleted.": "Δεν ήταν δυνατή η διαγραφή της μνήμης.",
  "Unlink": "Αποσύνδεση",
  "Link files…": "Σύνδεση αρχείων…",
  "Not found: {path}": "Δεν βρέθηκε: {path}",
  "Profile saved.": "Το προφίλ αποθηκεύτηκε.",
  "Reset the profile?": "Επαναφορά του προφίλ;",
  "Every field is emptied. Nothing is written until Save.":
      "Όλα τα πεδία αδειάζουν. Τίποτα δεν γράφεται μέχρι την Αποθήκευση.",
  "Could not read the profile: {error}":
      "Δεν ήταν δυνατή η ανάγνωση του προφίλ: {error}",
  "Project instructions": "Οδηγίες του έργου",
  "About you": "Σχετικά με εσάς",
  "In every turn, in every project.": "Σε κάθε γύρο, σε κάθε έργο.",
  "Date of birth": "Ημερομηνία γέννησης",
  "YYYY-MM-DD": "ΕΕΕΕ-ΜΜ-ΗΗ",
  "Pick date": "Επιλογή ημερομηνίας",
  "Religion": "Θρησκεία",
  "Profession": "Επάγγελμα",
  "Numbered references": "Αριθμημένες παραπομπές",
  "Number the web pages a reply used and list them at the end":
      "Αριθμούνται οι ιστοσελίδες που χρησιμοποίησε μια απάντηση και παρατίθενται στο τέλος",
  "How replies are worded": "Πώς διατυπώνονται οι απαντήσεις",
  "In every turn. A project can give its own answers.":
      "Σε κάθε γύρο. Ένα έργο μπορεί να δώσει τις δικές του απαντήσεις.",
  "In place of the app's answer, in this project's chats.":
      "Στη θέση της απάντησης της εφαρμογής, στις συνομιλίες αυτού του έργου.",
  "Tone": "Ύφος",
  "Read by every user project's turns; the built-in projects run on the app's own note. Stored at the root of your data directory, where a conversation's commands cannot reach them.":
      "Διαβάζονται από τους γύρους κάθε έργου του χρήστη· τα ενσωματωμένα έργα λειτουργούν με τη δική τους σημείωση της εφαρμογής. Αποθηκεύονται στη ρίζα του φακέλου δεδομένων σας, όπου δεν φτάνουν οι εντολές μιας συνομιλίας.",
  "The AGENTS.md at this project's workspace root, read by every chat's turn in it.":
      "Το AGENTS.md στη ρίζα του χώρου εργασίας αυτού του έργου, που διαβάζεται σε κάθε γύρο κάθε συνομιλίας του.",
  "Standing rules for the agent, applied to every turn":
      "Μόνιμοι κανόνες για τον πράκτορα, που ισχύουν σε κάθε γύρο",
  "Standing rules for this project's chats\n\nPull in a file from the project workspace with a line like:\n@docs/style.md":
      "Μόνιμοι κανόνες για τις συνομιλίες αυτού του έργου\n\nΠροσθέστε ένα αρχείο από τον χώρο εργασίας του έργου με μια γραμμή όπως:\n@docs/style.md",
  "Linked files": "Συνδεδεμένα αρχεία",
  "Instruction files elsewhere on this computer, such as a CLAUDE.md, read after your general instructions in this order. Hold a row to move it.":
      "Αρχεία οδηγιών αλλού σε αυτόν τον υπολογιστή, όπως ένα CLAUDE.md, που διαβάζονται μετά τις γενικές οδηγίες σας με αυτή τη σειρά. Κρατήστε πατημένη μια γραμμή για να τη μετακινήσετε.",
  "Instruction files": "Αρχεία οδηγιών",
  "Your instructions, as this project's chats read them.":
      "Οι οδηγίες σας, όπως τις διαβάζουν οι συνομιλίες αυτού του έργου.",
  "Saving": "Η αποθήκευση",
};
