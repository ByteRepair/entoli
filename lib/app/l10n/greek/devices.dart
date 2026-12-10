/// Settings: sync, data, integrations and the welcome tour.
const greekDevices = <String, String>{
  "Backup": "Αντίγραφο ασφαλείας",
  "Every chat, project, workspace, prompt and setting as one zip. "
          "Restoring one replaces what is here.":
      "Κάθε συνομιλία, έργο, χώρος εργασίας, προτροπή και ρύθμιση σε "
      "ένα zip. Η επαναφορά αντικαθιστά ό,τι υπάρχει εδώ.",
  "Include provider keys": "Συμπερίληψη κλειδιών παρόχων",
  "Exports carry the providers' API keys, so a restore on another "
          "device needs none typed again. Anyone holding the file can use "
          "them.":
      "Οι εξαγωγές περιλαμβάνουν τα κλειδιά API των παρόχων, ώστε η "
      "επαναφορά σε άλλη συσκευή να μη χρειάζεται νέα πληκτρολόγηση. "
      "Όποιος έχει το αρχείο μπορεί να τα χρησιμοποιήσει.",
  "Backup written — {size}.": "Το αντίγραφο ασφαλείας γράφτηκε — {size}.",
  "That file cannot be restored: {error}.":
      "Αυτό το αρχείο δεν μπορεί να επαναφερθεί: {error}.",
  "{backup}\n\nEverything here now — every chat, project, workspace "
          "and setting — is replaced by what is in it, and Entoli starts "
          "again on what was restored.":
      "{backup}\n\nΟ,τιδήποτε υπάρχει τώρα εδώ — κάθε συνομιλία, έργο, "
      "χώρος εργασίας και ρύθμιση — αντικαθίσταται από το περιεχόμενό "
      "του, και το Entoli ξεκινά ξανά με ό,τι επαναφέρθηκε.",
  "Restore this backup?": "Επαναφορά αυτού του αντιγράφου;",
  "Restore": "Επαναφορά",
  "Failed: {error}": "Αποτυχία: {error}",
  "Writing the backup": "Εγγραφή του αντιγράφου ασφαλείας",
  "With {n} provider key": "Με {n} κλειδί παρόχου",
  "With {n} provider keys": "Με {n} κλειδιά παρόχων",
  "Wrote {size}": "Γράφτηκαν {size}",
  "Cancelled": "Ακυρώθηκε",
  "A turn is still running. Stop it first.":
      "Ένας γύρος εκτελείται ακόμη. Σταματήστε τον πρώτα.",
  "Restoring {path}; Entoli starts again when it is done":
      "Επαναφορά από {path}· το Entoli ξεκινά ξανά μόλις τελειώσει",
  "A backup, holding {n} chat and {size}.":
      "Αντίγραφο με {n} συνομιλία και {size}.",
  "A backup, holding {n} chats and {size}.":
      "Αντίγραφο με {n} συνομιλίες και {size}.",
  "A backup from {age}, holding {n} chat and {size}.":
      "Αντίγραφο από {age}, με {n} συνομιλία και {size}.",
  "A backup from {age}, holding {n} chats and {size}.":
      "Αντίγραφο από {age}, με {n} συνομιλίες και {size}.",
  "What of this device the agent may reach. An agent with no tool "
          "list of its own can use every integration switched on here; one "
          "with its own list needs it switched on in that list, under "
          "Agents. What an agent reads through them is sent to your chosen "
          "model provider, and is processed according to their privacy "
          "policy. These switches are this device's own: sync and backups "
          "do not carry them.":
      "Τι από αυτή τη συσκευή μπορεί να προσεγγίσει ο πράκτορας. Ένας "
      "πράκτορας χωρίς δική του λίστα εργαλείων μπορεί να χρησιμοποιεί "
      "κάθε ενσωμάτωση που είναι ενεργή εδώ· ένας με δική του λίστα "
      "χρειάζεται να την ενεργοποιήσει σε αυτήν, στους Πράκτορες. Όσα "
      "διαβάζει ένας πράκτορας μέσω αυτών στέλνονται στον πάροχο "
      "μοντέλου που επιλέξατε και υποβάλλονται σε επεξεργασία σύμφωνα "
      "με την πολιτική απορρήτου του. Αυτοί οι διακόπτες ανήκουν σε "
      "αυτή τη συσκευή: ο συγχρονισμός και τα αντίγραφα ασφαλείας δεν "
      "τους μεταφέρουν.",
  "{description} Works once {parent} is on.":
      "{description} Λειτουργεί όταν είναι ενεργό το «{parent}».",
  "{description} Fill in its settings to switch it on.":
      "{description} Συμπληρώστε τις ρυθμίσεις της για να την "
      "ενεργοποιήσετε.",
  "Entoli no longer has access, so no agent can use it. Allow it in "
          "the system's settings, or switch it off here.":
      "Το Entoli δεν έχει πλέον πρόσβαση, οπότε κανένας πράκτορας δεν "
      "μπορεί να τη χρησιμοποιήσει. Επιτρέψτε την στις ρυθμίσεις του "
      "συστήματος ή απενεργοποιήστε την εδώ.",
  "{integration} settings": "Ρυθμίσεις: {integration}",
  "Add folder": "Προσθήκη φακέλου",
  "Saving…": "Αποθήκευση…",
  "Answer on the chat's device": "Απάντηση στη συσκευή της συνομιλίας",
  "{label} would be switched on on the device this chat runs on. "
          "Open the chat there to answer.":
      "Η ενσωμάτωση «{label}» θα ενεργοποιηθεί στη συσκευή όπου "
      "εκτελείται αυτή η συνομιλία. Ανοίξτε τη συνομιλία εκεί για να "
      "απαντήσετε.",
  "Already answered": "Έχει ήδη απαντηθεί",
  "This request for {label} has had its answer.":
      "Το αίτημα για «{label}» έχει ήδη απαντηθεί.",
  "No {label} here": "Δεν υπάρχει «{label}» εδώ",
  "This device has no {label} to switch on.":
      "Αυτή η συσκευή δεν έχει «{label}» για ενεργοποίηση.",
  "{label} is on": "Το «{label}» είναι ενεργό",
  "{label} is already switched on.": "Το «{label}» είναι ήδη ενεργό.",
  "Switch on {label}?": "Ενεργοποίηση του «{label}»;",
  "The agent is asking to turn {label} on. This means that the "
          "following will be enabled: {description}\n\nThe agent says: "
          "“{reason}”\n\nAllow this only if you've requested it.":
      "Ο πράκτορας ζητά να ενεργοποιήσει το «{label}». Αυτό σημαίνει "
      "ότι θα ενεργοποιηθεί το εξής: {description}\n\nΟ πράκτορας λέει: "
      "«{reason}»\n\nΕπιτρέψτε το μόνο αν το έχετε ζητήσει εσείς.",
  "Allow {label} in Settings": "Να επιτραπεί το «{label}» στις Ρυθμίσεις",
  "{label} is given to Entoli in the system's settings rather than "
          "by a prompt. Allow it for Entoli there, then switch it on in "
          "Settings > Integrations.":
      "Η πρόσβαση στο «{label}» δίνεται στο Entoli από τις ρυθμίσεις "
      "του συστήματος και όχι με ερώτηση. Επιτρέψτε την εκεί για το "
      "Entoli και μετά ενεργοποιήστε την στις Ρυθμίσεις > Ενσωματώσεις.",
  "Open Settings": "Άνοιγμα Ρυθμίσεων",
  "{label} is off for Entoli":
      "Το «{label}» είναι απενεργοποιημένο για το Entoli",
  "The system will not ask again. Turn on {label} for Entoli in the "
          "system's settings, then switch it on in Settings > Integrations.":
      "Το σύστημα δεν θα ρωτήσει ξανά. Ενεργοποιήστε το «{label}» για "
      "το Entoli στις ρυθμίσεις του συστήματος και μετά ενεργοποιήστε "
      "την ενσωμάτωση στις Ρυθμίσεις > Ενσωματώσεις.",
  "{label} is restricted": "Το «{label}» είναι περιορισμένο",
  "This device does not let apps use {label}: Screen Time or the "
          "device's management has turned it off.":
      "Αυτή η συσκευή δεν επιτρέπει στις εφαρμογές να χρησιμοποιούν το "
      "«{label}»: το έχουν απενεργοποιήσει ο Χρόνος επί οθόνης ή η "
      "διαχείριση της συσκευής.",
  "Calendar": "Ημερολόγιο",
  "Lets the agent read the events in this device's calendars, and "
          "add, change or delete them once you approve.":
      "Επιτρέπει στον πράκτορα να διαβάζει τα συμβάντα στα ημερολόγια "
      "αυτής της συσκευής και να τα προσθέτει, να τα αλλάζει ή να τα "
      "διαγράφει μόλις το εγκρίνετε.",
  "Tasks": "Εργασίες",
  "Lets the agent read your to-do lists, and add, complete, change "
          "or delete tasks once you approve.":
      "Επιτρέπει στον πράκτορα να διαβάζει τις λίστες εργασιών σας και "
      "να προσθέτει, να ολοκληρώνει, να αλλάζει ή να διαγράφει εργασίες "
      "μόλις το εγκρίνετε.",
  "Clock": "Ρολόι",
  "Lets the agent set alarms and timers on this device once you "
          "approve.":
      "Επιτρέπει στον πράκτορα να ορίζει ξυπνητήρια και χρονόμετρα σε "
      "αυτή τη συσκευή μόλις το εγκρίνετε.",
  "Email": "Email",
  "Lets the agent write drafts for you to send and, where the mail "
          "app allows it, read your email and send what you approve.":
      "Επιτρέπει στον πράκτορα να γράφει πρόχειρα για να τα στείλετε "
      "εσείς και, όπου το επιτρέπει η εφαρμογή αλληλογραφίας, να "
      "διαβάζει το email σας και να στέλνει ό,τι εγκρίνετε.",
  "External Files": "Εξωτερικά αρχεία",
  "Lets the agent read the folders you pick from your files, iCloud "
          "Drive, Google Drive or Dropbox among them, and change them once "
          "you approve.":
      "Επιτρέπει στον πράκτορα να διαβάζει τους φακέλους που επιλέγετε "
      "από τα αρχεία σας, μεταξύ άλλων από iCloud Drive, Google Drive ή "
      "Dropbox, και να τους αλλάζει μόλις το εγκρίνετε.",
  "The agent sees these folders and what is in them, and nothing "
          "else.":
      "Ο πράκτορας βλέπει αυτούς τους φακέλους και το περιεχόμενό τους, "
      "και τίποτε άλλο.",
  "Location": "Τοποθεσία",
  "Lets the agent read where this device is, for questions like the "
          "weather or what is nearby.":
      "Επιτρέπει στον πράκτορα να διαβάζει πού βρίσκεται αυτή η "
      "συσκευή, για ερωτήσεις όπως ο καιρός ή τι υπάρχει κοντά.",
  "Read Message History": "Ανάγνωση ιστορικού μηνυμάτων",
  "Lets the agent read what was said in your conversations in "
          "Messages.":
      "Επιτρέπει στον πράκτορα να διαβάζει τι ειπώθηκε στις συνομιλίες "
      "σας στα Μηνύματα.",
  "Messages": "Μηνύματα",
  "Lets the agent write text messages for you to send and, where "
          "the messages app allows it, list your conversations and send "
          "what you approve.":
      "Επιτρέπει στον πράκτορα να γράφει μηνύματα για να τα στείλετε "
      "εσείς και, όπου το επιτρέπει η εφαρμογή μηνυμάτων, να εμφανίζει "
      "τις συνομιλίες σας και να στέλνει ό,τι εγκρίνετε.",
  "Music": "Μουσική",
  "Lets the agent see what is playing and search your music, and "
          "play, pause or skip once you approve.":
      "Επιτρέπει στον πράκτορα να βλέπει τι παίζει και να αναζητά στη "
      "μουσική σας, και να αναπαράγει, να κάνει παύση ή να προσπερνά "
      "μόλις το εγκρίνετε.",
  "Server": "Διακομιστής",
  "https://caldav.icloud.com, https://caldav.fastmail.com, or your "
          "Nextcloud's https://cloud.example.com/remote.php/dav.":
      "https://caldav.icloud.com, https://caldav.fastmail.com ή το "
      "https://cloud.example.com/remote.php/dav του Nextcloud σας.",
  "User name": "Όνομα χρήστη",
  "Password": "Κωδικός πρόσβασης",
  "An app password where your provider asks for one, as iCloud "
          "does.":
      "Κωδικός εφαρμογής όπου τον ζητά ο πάροχός σας, όπως το iCloud.",
  "Email address": "Διεύθυνση email",
  "An app password where your provider asks for one, as iCloud, "
          "Gmail and Outlook do.":
      "Κωδικός εφαρμογής όπου τον ζητά ο πάροχός σας, όπως το iCloud, "
      "το Gmail και το Outlook.",
  "IMAP server": "Διακομιστής IMAP",
  "IMAP port": "Θύρα IMAP",
  "993 for TLS, 143 for STARTTLS.": "993 για TLS, 143 για STARTTLS.",
  "SMTP server": "Διακομιστής SMTP",
  "SMTP port": "Θύρα SMTP",
  "465 for TLS, 587 for STARTTLS.": "465 για TLS, 587 για STARTTLS.",
  "Where it is not the email address.": "Όταν δεν είναι η διεύθυνση email.",
  "Pair with another device to mirror chats and take remote "
          "control. Chats stay on their home device; a mirror is RAM-only "
          "and never written to disk.":
      "Συζεύξτε με άλλη συσκευή για να αντικατοπτρίζετε συνομιλίες και "
      "να τις ελέγχετε από απόσταση. Οι συνομιλίες μένουν στη συσκευή "
      "που τις φιλοξενεί· ο αντικατοπτρισμός υπάρχει μόνο στη μνήμη RAM "
      "και δεν γράφεται ποτέ στον δίσκο.",
  "Device name": "Όνομα συσκευής",
  "Pair a new device": "Σύζευξη νέας συσκευής",
  "Open a window and show the code, or paste a code from another "
          "device.":
      "Ανοίξτε ένα παράθυρο και εμφανίστε τον κωδικό, ή επικολλήστε "
      "έναν κωδικό από άλλη συσκευή.",
  "Keep connected off screen": "Διατήρηση σύνδεσης με κλειστή οθόνη",
  "While a device is connected, hold the app open off screen with a "
          "notification naming it and a Disconnect action. Costs battery "
          "for as long as the connection lasts.":
      "Όσο είναι συνδεδεμένη μια συσκευή, η εφαρμογή παραμένει ανοικτή "
      "με κλειστή οθόνη, με ειδοποίηση που την κατονομάζει και ενέργεια "
      "«Αποσύνδεση». Καταναλώνει μπαταρία όσο διαρκεί η σύνδεση.",
  "While a device is connected, hold the app open off screen with a "
          "Live Activity naming it, whose stop disconnects off screen. "
          "Costs battery for as long as the connection lasts.":
      "Όσο είναι συνδεδεμένη μια συσκευή, η εφαρμογή παραμένει ανοικτή "
      "με κλειστή οθόνη, με Live Activity που την κατονομάζει και η "
      "διακοπή της αποσυνδέει. Καταναλώνει μπαταρία όσο διαρκεί η "
      "σύνδεση.",
  "Internet relay": "Αναμεταδότης διαδικτύου",
  "TURN server": "Διακομιστής TURN",
  "A WebSocket relay for pairing when the devices are not on the "
          "same network. Both dial the same room, derived from the pairing "
          "secret, so the relay sees nothing readable.":
      "Αναμεταδότης WebSocket για σύζευξη όταν οι συσκευές δεν "
      "βρίσκονται στο ίδιο δίκτυο. Και οι δύο συνδέονται στο ίδιο "
      "«δωμάτιο», που προκύπτει από το μυστικό της σύζευξης, οπότε ο "
      "αναμεταδότης δεν βλέπει τίποτα αναγνώσιμο.",
  "Relay URL": "URL αναμεταδότη",
  "Any relay that speaks the room protocol works; "
          "tool/sync/sync_relay_server.dart is a reference one. Leave empty "
          "when the devices meet over the local network or manual paste.":
      "Κάθε αναμεταδότης που μιλά το πρωτόκολλο δωματίων λειτουργεί· το "
      "tool/sync/sync_relay_server.dart είναι ένα παράδειγμα αναφοράς. "
      "Αφήστε το κενό όταν οι συσκευές συναντιούνται μέσω του τοπικού "
      "δικτύου ή με χειροκίνητη επικόλληση.",
  "For NAT traversal. Bring your own, a self-hosted coturn is "
          "recommended. Without one, symmetric-NAT pairs fail honestly.":
      "Για τη διέλευση NAT. Χρησιμοποιήστε δικό σας· συνιστάται ένας "
      "coturn που φιλοξενείτε μόνοι σας. Χωρίς αυτόν, οι συζεύξεις πίσω "
      "από συμμετρικό NAT αποτυγχάνουν ανοιχτά.",
  "TURN URL": "URL TURN",
  "TURN username": "Όνομα χρήστη TURN",
  "TURN password": "Κωδικός TURN",
  "Paired devices": "Συζευγμένες συσκευές",
  "No devices paired yet. Pair a new device above.":
      "Δεν έχει συζευχθεί καμία συσκευή. Συζεύξτε μια νέα συσκευή "
      "παραπάνω.",
  "Connect": "Σύνδεση",
  "Disconnect": "Αποσύνδεση",
  "Revoke": "Ανάκληση",
  "Rename {current}": "Μετονομασία του «{current}»",
  "Revoke device?": "Ανάκληση συσκευής;",
  "Unpair from {name}? They will keep this device until someone "
          "revokes there too.":
      "Αποσύζευξη από «{name}»; Εκείνη θα εξακολουθήσει να θεωρεί αυτή "
      "τη συσκευή συζευγμένη μέχρι να γίνει ανάκληση και εκεί.",
  "Connecting…": "Σύνδεση…",
  "Not connected": "Μη συνδεδεμένη",
  "The record could not be read: {error}":
      "Η εγγραφή δεν μπόρεσε να διαβαστεί: {error}",
  "No longer paired.": "Δεν είναι πλέον συζευγμένη.",
  "Paired device": "Συζευγμένη συσκευή",
  "Last connected": "Τελευταία σύνδεση",
  "Last addresses": "Τελευταίες διευθύνσεις",
  "Paired": "Συζευγμένη",
  "Profile and providers": "Προφίλ και πάροχοι",
  "Your profile and providers, keys included, are kept the same on "
          "both devices. The latest edit wins; where both changed the same "
          "thing, the device chosen here does.":
      "Το προφίλ και οι πάροχοί σας, μαζί με τα κλειδιά, διατηρούνται "
      "ίδια και στις δύο συσκευές. Υπερισχύει η τελευταία αλλαγή· όπου "
      "και οι δύο άλλαξαν το ίδιο πράγμα, υπερισχύει η συσκευή που "
      "επιλέγεται εδώ.",
  "Device fingerprint": "Αποτύπωμα συσκευής",
  "The code over {name}'s sync key, as this device received it at "
          "the pair.":
      "Ο κωδικός πάνω από το κλειδί συγχρονισμού της «{name}», όπως τον "
      "έλαβε αυτή η συσκευή κατά τη σύζευξη.",
  "The stored key is not a decodable key.":
      "Το αποθηκευμένο κλειδί δεν είναι έγκυρο κλειδί.",
  "This device": "Αυτή η συσκευή",
  "A fingerprint is a code derived from a device's sync key. It is "
          "not a secret: it identifies a key and grants nothing. Connecting "
          "still requires a pairing code. To verify the pair, compare the "
          "Device fingerprint above with the code {name} shows under This "
          "device on its own Sync page. Matching codes mean the two devices "
          "are still the ones that completed the pairing.":
      "Το αποτύπωμα είναι ένας κωδικός που προκύπτει από το κλειδί "
      "συγχρονισμού μιας συσκευής. Δεν είναι μυστικό: αναγνωρίζει ένα "
      "κλειδί και δεν παρέχει καμία πρόσβαση. Η σύνδεση απαιτεί και "
      "πάλι κωδικό σύζευξης. Για να επαληθεύσετε τη σύζευξη, συγκρίνετε "
      "το «Αποτύπωμα συσκευής» παραπάνω με τον κωδικό που δείχνει η "
      "«{name}» στο «Αυτή η συσκευή» της δικής της σελίδας "
      "Συγχρονισμού. Αν οι κωδικοί ταιριάζουν, οι δύο συσκευές είναι "
      "ακόμη αυτές που ολοκλήρωσαν τη σύζευξη.",
  "Fingerprint copied": "Το αποτύπωμα αντιγράφηκε",
  "Copy fingerprint": "Αντιγραφή αποτυπώματος",
  "No Sync": "Χωρίς συγχρονισμό",
  "the other device": "η άλλη συσκευή",
  "Sync with {peerName}?": "Συγχρονισμός με «{peerName}»;",
  "Choose whose profile and providers to keep.":
      "Επιλέξτε ποιανού το προφίλ και τους παρόχους θα κρατήσετε.",
  "Later": "Αργότερα",
  "Open pairing window": "Άνοιγμα παραθύρου σύζευξης",
  "Manual invite": "Χειροκίνητη πρόσκληση",
  "Or paste a pairing code": "Ή επικολλήστε κωδικό σύζευξης",
  "Scan QR code": "Σάρωση κωδικού QR",
  "Pair": "Σύζευξη",
  "Pairing": "Σύζευξη",
  "Waiting for the other device…": "Αναμονή για την άλλη συσκευή…",
  "The device has been paired.": "Η συσκευή συζεύχθηκε.",
  "Device {name} has been paired.": "Η συσκευή «{name}» συζεύχθηκε.",
  "Either device can now dial the other without re-pairing, and it "
          "is listed under Paired devices.":
      "Οποιαδήποτε από τις δύο συσκευές μπορεί πλέον να συνδεθεί με την "
      "άλλη χωρίς νέα σύζευξη, και εμφανίζεται στις Συζευγμένες "
      "συσκευές.",
  "Pair another device": "Σύζευξη άλλης συσκευής",
  "Pairing window": "Παράθυρο σύζευξης",
  "Pairing cancelled.": "Η σύζευξη ακυρώθηκε.",
  "Waiting for a route…": "Αναμονή για διαδρομή…",
  "Show this code to the other device, or have it scan the QR. "
          "Going back cancels.":
      "Δείξτε αυτόν τον κωδικό στην άλλη συσκευή ή αφήστε την να "
      "σαρώσει το QR. Η επιστροφή ακυρώνει τη σύζευξη.",
  "Pairing code copied": "Ο κωδικός σύζευξης αντιγράφηκε",
  "One-time code: {code}": "Κωδικός μίας χρήσης: {code}",
  "Manual invite works without a relay or local network. Send this "
          "code to the other device any way you like; it replies with a "
          "second code you paste back here. Going back cancels.":
      "Η χειροκίνητη πρόσκληση λειτουργεί χωρίς αναμεταδότη ή τοπικό "
      "δίκτυο. Στείλτε αυτόν τον κωδικό στην άλλη συσκευή με όποιον "
      "τρόπο θέλετε· εκείνη απαντά με δεύτερο κωδικό, που τον "
      "επικολλάτε εδώ. Η επιστροφή ακυρώνει την πρόσκληση.",
  "Copy invite": "Αντιγραφή πρόσκλησης",
  "Invite code copied": "Ο κωδικός πρόσκλησης αντιγράφηκε",
  "Paste the other device's reply here:":
      "Επικολλήστε εδώ την απάντηση της άλλης συσκευής:",
  "Completing the pairing…": "Ολοκλήρωση της σύζευξης…",
  "unknown": "άγνωστο",
  "Confirm the codes match on both devices:":
      "Επιβεβαιώστε ότι οι κωδικοί ταιριάζουν και στις δύο συσκευές:",
  "The other device calls itself \"{name}\".":
      "Η άλλη συσκευή ονομάζεται «{name}».",
  "Match": "Ταιριάζουν",
  "Don't match": "Δεν ταιριάζουν",
  "Entoli can't use the camera.":
      "Το Entoli δεν μπορεί να χρησιμοποιήσει την κάμερα.",
  "Allow it under Settings, Entoli, Camera, or go back and paste "
          "the pairing code instead.":
      "Επιτρέψτε το στις Ρυθμίσεις, Entoli, Κάμερα, ή επιστρέψτε και "
      "επικολλήστε τον κωδικό σύζευξης.",
  "Allow it when Entoli asks. If it no longer asks, allow it under "
          "Settings, Apps, Entoli, Permissions, Camera, or go back and "
          "paste the pairing code instead.":
      "Επιτρέψτε το όταν το ζητήσει το Entoli. Αν δεν το ζητά πλέον, "
      "επιτρέψτε το στις Ρυθμίσεις, Εφαρμογές, Entoli, Δικαιώματα, "
      "Κάμερα, ή επιστρέψτε και επικολλήστε τον κωδικό σύζευξης.",
  "This shared chat's link arrived cut short.":
      "Ο σύνδεσμος αυτής της κοινόχρηστης συνομιλίας έφτασε κομμένος.",
  "Could not open this file: {error}":
      "Δεν ήταν δυνατό το άνοιγμα αυτού του αρχείου: {error}",
  "Could not find {slug} in the marketplace.":
      "Δεν βρέθηκε το «{slug}» στον κατάλογο.",
  "Could not import this chat: {error}":
      "Δεν ήταν δυνατή η εισαγωγή αυτής της συνομιλίας: {error}",
  "This link does not hold a shared chat.":
      "Αυτός ο σύνδεσμος δεν περιέχει κοινόχρηστη συνομιλία.",
  "This file does not hold a shared chat.":
      "Αυτό το αρχείο δεν περιέχει κοινόχρηστη συνομιλία.",
  "Initial Setup": "Αρχική ρύθμιση",
  "Setup": "Ρύθμιση",
  "Installing {name}, so {purpose}": "Εγκατάσταση: {name}, ώστε {purpose}",
  "Could not install {name}.": "Αδυναμία εγκατάστασης: {name}.",
  "Step {step} of {count} · {status}": "Βήμα {step} από {count} · {status}",
  "Skipped, {whenSkipped}": "Παραλείφθηκε· {whenSkipped}",
  "Starting…": "Εκκίνηση…",
  "Unpacking {name}…": "Αποσυμπίεση: {name}…",
  "Downloading {name} · {received} of {total}":
      "Λήψη: {name} · {received} από {total}",
  "Downloading {name}…": "Λήψη: {name}…",
  "the model catalog": "κατάλογος μοντέλων",
  "the pickers can say what each model costs and does.":
      "οι επιλογείς να δείχνουν τι κοστίζει και τι κάνει κάθε μοντέλο.",
  "it is fetched again on the next launch.":
      "θα ληφθεί ξανά στην επόμενη εκκίνηση.",
  "models.dev did not send it.": "Το models.dev δεν τον έστειλε.",
  "the agent has a terminal to work in.":
      "ο πράκτορας να έχει τερματικό για να εργάζεται.",
  "it can be installed later under Settings > Terminal.":
      "μπορεί να εγκατασταθεί αργότερα στις Ρυθμίσεις > Τερματικό.",
  "the agent has a browser to open pages in.":
      "ο πράκτορας να έχει πρόγραμμα περιήγησης για να ανοίγει σελίδες.",
  "it can be installed later under Settings > Agent Browser.":
      "μπορεί να εγκατασταθεί αργότερα στις Ρυθμίσεις > Πρόγραμμα "
      "περιήγησης πράκτορα.",
  "Skip": "Παράλειψη",
  "Welcome to Entoli": "Καλώς ήρθατε στο Entoli",
  "Hello! Welcome to Entoli. I'm here to welcome you and help you "
          "customize the experience.\n\nBy the way, if you ever want to "
          "talk to me again, just type /entoli-welcome-party and I'll "
          "respond.\n\nI have a few brief questions for you. What's your "
          "name?":
      "Γεια σας! Καλώς ήρθατε στο Entoli. Είμαι εδώ για να σας "
      "καλωσορίσω και να σας βοηθήσω να προσαρμόσετε την εμπειρία "
      "σας.\n\nΒέβαια, αν θελήσετε ποτέ να μιλήσετε ξανά μαζί μου, "
      "πληκτρολογήστε /entoli-welcome-party και θα απαντήσω.\n\nΈχω "
      "μερικές σύντομες ερωτήσεις για εσάς. Πώς σας λένε;",
  "An assistant that runs on your machine and answers to you.":
      "Ένας βοηθός που τρέχει στον υπολογιστή σας και λογοδοτεί σε "
      "εσάς.",
  "Connect and use all your providers":
      "Συνδέστε και χρησιμοποιήστε όλους τους παρόχους σας",
  "Ollama Cloud, Mistral, OpenAI, Anthropic, Google, Microsoft, and "
          "more...":
      "Ollama Cloud, Mistral, OpenAI, Anthropic, Google, Microsoft και "
      "άλλοι...",
  "Data and processing on your device":
      "Δεδομένα και επεξεργασία στη συσκευή σας",
  "Automate the boring parts of life":
      "Αυτοματοποιήστε τα βαρετά μέρη της ζωής",
  "Automate tasks across your device, including the web":
      "Αυτοματοποιήστε εργασίες σε όλη τη συσκευή σας, ακόμη και στον "
      "ιστό",
  "Sync across devices": "Συγχρονισμός μεταξύ συσκευών",
  "Entoli can sync your chats and data privately across devices":
      "Το Entoli μπορεί να συγχρονίζει ιδιωτικά τις συνομιλίες και τα "
      "δεδομένα σας μεταξύ συσκευών",
  "Truly private": "Πραγματικά ιδιωτικό",
  "You control who sees your data with a powerful but simple "
          "provider dashboard":
      "Εσείς ελέγχετε ποιος βλέπει τα δεδομένα σας, με έναν ισχυρό αλλά "
      "απλό πίνακα παρόχων",
  "Connect a Model": "Σύνδεση μοντέλου",
  "Set one up to continue.": "Ρυθμίστε ένα για να συνεχίσετε.",
  "{n} model ready": "{n} μοντέλο έτοιμο",
  "{n} models ready": "{n} μοντέλα έτοιμα",
  "Use your Copilot plan, through Copilot CLI.":
      "Χρησιμοποιήστε το πλάνο Copilot σας, μέσω του Copilot CLI.",
  "Use your ChatGPT plan, through Codex CLI.":
      "Χρησιμοποιήστε το πλάνο ChatGPT σας, μέσω του Codex CLI.",
  "Use your Google AI plan, through Antigravity CLI.":
      "Χρησιμοποιήστε το πλάνο Google AI σας, μέσω του Antigravity CLI.",
  "Use your Claude plan, through Claude CLI.":
      "Χρησιμοποιήστε το πλάνο Claude σας, μέσω του Claude CLI.",
  "Hosted open models, connected with an Ollama key.":
      "Φιλοξενούμενα ανοικτά μοντέλα, με σύνδεση μέσω κλειδιού Ollama.",
  "Use your Le Chat plan, with a key from Mistral Vibe.":
      "Χρησιμοποιήστε το πλάνο Le Chat σας, με κλειδί από το Mistral "
      "Vibe.",
  "Local Model": "Τοπικό μοντέλο",
  "Download a model. No key, no network.":
      "Κατεβάστε ένα μοντέλο. Χωρίς κλειδί, χωρίς δίκτυο.",
  "Other providers, and endpoints by URL.":
      "Άλλοι πάροχοι και endpoints μέσω URL.",
  "Untick the licence?": "Αποεπιλογή της άδειας;",
  "By unticking, the app will restart.":
      "Με την αποεπιλογή, η εφαρμογή θα επανεκκινήσει.",
  "Restart": "Επανεκκίνηση",
  "I have read the licence, and I take full responsibility for how "
          "I use Entoli and what I let it do.":
      "Έχω διαβάσει την άδεια χρήσης και αναλαμβάνω την πλήρη ευθύνη "
      "για το πώς χρησιμοποιώ το Entoli και για ό,τι του επιτρέπω να "
      "κάνει.",
  "Check Its Work": "Ελέγχετε τη δουλειά του",
  "Scroll to the bottom to agree and continue":
      "Κάντε κύλιση μέχρι το τέλος για να συμφωνήσετε και να συνεχίσετε",
  "AI can make mistakes. Review what it does, and the commands you "
          "approve, before you rely on them. Entoli comes under the licence "
          "below, with no warranty.":
      "Η τεχνητή νοημοσύνη μπορεί να κάνει λάθη. Ελέγχετε όσα κάνει και "
      "τις εντολές που εγκρίνετε προτού βασιστείτε σε αυτά. Το Entoli "
      "διέπεται από την παρακάτω άδεια χρήσης, χωρίς εγγύηση.",
  "Scroll to the end to agree":
      "Κάντε κύλιση μέχρι το τέλος για να συμφωνήσετε",
  "Copy pairing code": "Αντιγραφή κωδικού σύζευξης",
};
