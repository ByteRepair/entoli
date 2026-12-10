import "package:entoli_core/model/l10n/phrase.dart";

/// What syncing, sharing and this device's settings say.
enum DevicesPhrase with Phrase {
  backup("Backup", greek: "Αντίγραφο ασφαλείας"),
  everyChatProjectWorkspacePrompt(
    "Every chat, project, workspace, prompt and setting as one zip. "
    "Restoring one replaces what is here.",
    greek:
        "Κάθε συνομιλία, έργο, χώρος εργασίας, προτροπή και ρύθμιση σε "
        "ένα zip. Η επαναφορά αντικαθιστά ό,τι υπάρχει εδώ.",
  ),
  includeProviderKeys(
    "Include provider keys",
    greek: "Συμπερίληψη κλειδιών παρόχων",
  ),
  exportsCarryTheProvidersApi(
    "Exports carry the providers' API keys, so a restore on another "
    "device needs none typed again. Anyone holding the file can use "
    "them.",
    greek:
        "Οι εξαγωγές περιλαμβάνουν τα κλειδιά API των παρόχων, ώστε η "
        "επαναφορά σε άλλη συσκευή να μη χρειάζεται νέα πληκτρολόγηση. "
        "Όποιος έχει το αρχείο μπορεί να τα χρησιμοποιήσει.",
  ),
  backupWrittenSize(
    "Backup written — {size}.",
    greek: "Το αντίγραφο ασφαλείας γράφτηκε — {size}.",
  ),
  thatFileCannotBeRestored(
    "That file cannot be restored: {error}.",
    greek: "Αυτό το αρχείο δεν μπορεί να επαναφερθεί: {error}.",
  ),
  backupEverythingHereNowEvery(
    "{backup}\n\nEverything here now — every chat, project, workspace "
    "and setting — is replaced by what is in it, and Entoli starts "
    "again on what was restored.",
    greek:
        "{backup}\n\nΟ,τιδήποτε υπάρχει τώρα εδώ — κάθε συνομιλία, έργο, "
        "χώρος εργασίας και ρύθμιση — αντικαθίσταται από το περιεχόμενό "
        "του, και το Entoli ξεκινά ξανά με ό,τι επαναφέρθηκε.",
  ),
  restoreThisBackup(
    "Restore this backup?",
    greek: "Επαναφορά αυτού του αντιγράφου;",
  ),
  restore("Restore", greek: "Επαναφορά"),
  failedError("Failed: {error}", greek: "Αποτυχία: {error}"),
  writingTheBackup("Writing the backup"),
  withNProviderKey("With {n} provider key", greek: "Με {n} κλειδί παρόχου"),
  withNProviderKeys("With {n} provider keys", greek: "Με {n} κλειδιά παρόχων"),
  wroteSize("Wrote {size}", greek: "Γράφτηκαν {size}"),
  cancelled("Cancelled", greek: "Ακυρώθηκε"),
  aTurnIsStillRunning(
    "A turn is still running. Stop it first.",
    greek: "Ένας γύρος εκτελείται ακόμη. Σταματήστε τον πρώτα.",
  ),
  restoringPathEntoliStartsAgain(
    "Restoring {path}; Entoli starts again when it is done",
    greek: "Επαναφορά από {path}· το Entoli ξεκινά ξανά μόλις τελειώσει",
  ),
  aBackupHoldingNChat(
    "A backup, holding {n} chat and {size}.",
    greek: "Αντίγραφο με {n} συνομιλία και {size}.",
  ),
  aBackupHoldingNChats(
    "A backup, holding {n} chats and {size}.",
    greek: "Αντίγραφο με {n} συνομιλίες και {size}.",
  ),
  aBackupFromAgeHoldingNChat(
    "A backup from {age}, holding {n} chat and {size}.",
    greek: "Αντίγραφο από {age}, με {n} συνομιλία και {size}.",
  ),
  aBackupFromAgeHoldingNChats(
    "A backup from {age}, holding {n} chats and {size}.",
    greek: "Αντίγραφο από {age}, με {n} συνομιλίες και {size}.",
  ),
  whatOfThisDeviceThe(
    "What of this device the agent may reach. An agent with no tool "
    "list of its own can use every integration switched on here; one "
    "with its own list needs it switched on in that list, under "
    "Agents. What an agent reads through them is sent to your chosen "
    "model provider, and is processed according to their privacy "
    "policy. These switches are this device's own: sync and backups "
    "do not carry them.",
    greek:
        "Τι από αυτή τη συσκευή μπορεί να προσεγγίσει ο πράκτορας. Ένας "
        "πράκτορας χωρίς δική του λίστα εργαλείων μπορεί να χρησιμοποιεί "
        "κάθε ενσωμάτωση που είναι ενεργή εδώ· ένας με δική του λίστα "
        "χρειάζεται να την ενεργοποιήσει σε αυτήν, στους Πράκτορες. Όσα "
        "διαβάζει ένας πράκτορας μέσω αυτών στέλνονται στον πάροχο "
        "μοντέλου που επιλέξατε και υποβάλλονται σε επεξεργασία σύμφωνα "
        "με την πολιτική απορρήτου του. Αυτοί οι διακόπτες ανήκουν σε "
        "αυτή τη συσκευή: ο συγχρονισμός και τα αντίγραφα ασφαλείας δεν "
        "τους μεταφέρουν.",
  ),
  descriptionWorksOnceParentIs(
    "{description} Works once {parent} is on.",
    greek: "{description} Λειτουργεί όταν είναι ενεργό το «{parent}».",
  ),
  descriptionFillInItsSettings(
    "{description} Fill in its settings to switch it on.",
    greek:
        "{description} Συμπληρώστε τις ρυθμίσεις της για να την "
        "ενεργοποιήσετε.",
  ),
  entoliNoLongerHasAccess(
    "Entoli no longer has access, so no agent can use it. Allow it in "
    "the system's settings, or switch it off here.",
    greek:
        "Το Entoli δεν έχει πλέον πρόσβαση, οπότε κανένας πράκτορας δεν "
        "μπορεί να τη χρησιμοποιήσει. Επιτρέψτε την στις ρυθμίσεις του "
        "συστήματος ή απενεργοποιήστε την εδώ.",
  ),
  integrationSettings(
    "{integration} settings",
    greek: "Ρυθμίσεις: {integration}",
  ),
  addFolder("Add folder", greek: "Προσθήκη φακέλου"),
  saving("Saving…", greek: "Αποθήκευση…"),
  answerOnTheChatsDevice(
    "Answer on the chat's device",
    greek: "Απάντηση στη συσκευή της συνομιλίας",
  ),
  labelWouldBeSwitchedOn(
    "{label} would be switched on on the device this chat runs on. "
    "Open the chat there to answer.",
    greek:
        "Η ενσωμάτωση «{label}» θα ενεργοποιηθεί στη συσκευή όπου "
        "εκτελείται αυτή η συνομιλία. Ανοίξτε τη συνομιλία εκεί για να "
        "απαντήσετε.",
  ),
  alreadyAnswered("Already answered", greek: "Έχει ήδη απαντηθεί"),
  thisRequestForLabelHas(
    "This request for {label} has had its answer.",
    greek: "Το αίτημα για «{label}» έχει ήδη απαντηθεί.",
  ),
  noLabelHere("No {label} here", greek: "Δεν υπάρχει «{label}» εδώ"),
  thisDeviceHasNoLabel(
    "This device has no {label} to switch on.",
    greek: "Αυτή η συσκευή δεν έχει «{label}» για ενεργοποίηση.",
  ),
  labelIsOn("{label} is on", greek: "Το «{label}» είναι ενεργό"),
  labelIsAlreadySwitchedOn(
    "{label} is already switched on.",
    greek: "Το «{label}» είναι ήδη ενεργό.",
  ),
  switchOnLabel("Switch on {label}?", greek: "Ενεργοποίηση του «{label}»;"),
  theAgentIsAskingTo(
    "The agent is asking to turn {label} on. This means that the "
    "following will be enabled: {description}\n\nThe agent says: "
    "“{reason}”\n\nAllow this only if you've requested it.",
    greek:
        "Ο πράκτορας ζητά να ενεργοποιήσει το «{label}». Αυτό σημαίνει "
        "ότι θα ενεργοποιηθεί το εξής: {description}\n\nΟ πράκτορας λέει: "
        "«{reason}»\n\nΕπιτρέψτε το μόνο αν το έχετε ζητήσει εσείς.",
  ),
  allowLabelInSettings("Allow {label} in Settings"),
  labelIsGivenToEntoli(
    "{label} is given to Entoli in the system's settings rather than "
    "by a prompt. Allow it for Entoli there, then switch it on in "
    "Settings > Integrations.",
    greek:
        "Η πρόσβαση στο «{label}» δίνεται στο Entoli από τις ρυθμίσεις "
        "του συστήματος και όχι με ερώτηση. Επιτρέψτε την εκεί για το "
        "Entoli και μετά ενεργοποιήστε την στις Ρυθμίσεις > Ενσωματώσεις.",
  ),
  openSettings("Open Settings", greek: "Άνοιγμα Ρυθμίσεων"),
  labelIsOffForEntoli("{label} is off for Entoli"),
  theSystemWillNotAsk(
    "The system will not ask again. Turn on {label} for Entoli in the "
    "system's settings, then switch it on in Settings > Integrations.",
    greek:
        "Το σύστημα δεν θα ρωτήσει ξανά. Ενεργοποιήστε το «{label}» για "
        "το Entoli στις ρυθμίσεις του συστήματος και μετά ενεργοποιήστε "
        "την ενσωμάτωση στις Ρυθμίσεις > Ενσωματώσεις.",
  ),
  labelIsRestricted(
    "{label} is restricted",
    greek: "Το «{label}» είναι περιορισμένο",
  ),
  thisDeviceDoesNotLet(
    "This device does not let apps use {label}: Screen Time or the "
    "device's management has turned it off.",
    greek:
        "Αυτή η συσκευή δεν επιτρέπει στις εφαρμογές να χρησιμοποιούν το "
        "«{label}»: το έχουν απενεργοποιήσει ο Χρόνος επί οθόνης ή η "
        "διαχείριση της συσκευής.",
  ),
  pairWithAnotherDeviceTo(
    "Pair with another device to mirror chats and take remote "
    "control. Chats stay on their home device; a mirror is RAM-only "
    "and never written to disk.",
    greek:
        "Συζεύξτε με άλλη συσκευή για να αντικατοπτρίζετε συνομιλίες και "
        "να τις ελέγχετε από απόσταση. Οι συνομιλίες μένουν στη συσκευή "
        "που τις φιλοξενεί· ο αντικατοπτρισμός υπάρχει μόνο στη μνήμη RAM "
        "και δεν γράφεται ποτέ στον δίσκο.",
  ),
  deviceName("Device name", greek: "Όνομα συσκευής"),
  pairANewDevice("Pair a new device", greek: "Σύζευξη νέας συσκευής"),
  openAWindowAndShow(
    "Open a window and show the code, or paste a code from another "
    "device.",
    greek:
        "Ανοίξτε ένα παράθυρο και εμφανίστε τον κωδικό, ή επικολλήστε "
        "έναν κωδικό από άλλη συσκευή.",
  ),
  keepConnectedOffScreen(
    "Keep connected off screen",
    greek: "Διατήρηση σύνδεσης με κλειστή οθόνη",
  ),
  holdOpenWithNotification(
    "While a device is connected, hold the app open off screen with a "
    "notification naming it and a Disconnect action. Costs battery "
    "for as long as the connection lasts.",
    greek:
        "Όσο είναι συνδεδεμένη μια συσκευή, η εφαρμογή παραμένει ανοικτή "
        "με κλειστή οθόνη, με ειδοποίηση που την κατονομάζει και ενέργεια "
        "«Αποσύνδεση». Καταναλώνει μπαταρία όσο διαρκεί η σύνδεση.",
  ),
  holdOpenWithLiveActivity(
    "While a device is connected, hold the app open off screen with a "
    "Live Activity naming it, whose stop disconnects off screen. "
    "Costs battery for as long as the connection lasts.",
    greek:
        "Όσο είναι συνδεδεμένη μια συσκευή, η εφαρμογή παραμένει ανοικτή "
        "με κλειστή οθόνη, με Live Activity που την κατονομάζει και η "
        "διακοπή της αποσυνδέει. Καταναλώνει μπαταρία όσο διαρκεί η "
        "σύνδεση.",
  ),
  internetRelay("Internet relay", greek: "Αναμεταδότης διαδικτύου"),
  turnServer("TURN server", greek: "Διακομιστής TURN"),
  aWebSocketRelayForPairing(
    "A WebSocket relay for pairing when the devices are not on the "
    "same network. Both dial the same room, derived from the pairing "
    "secret, so the relay sees nothing readable.",
    greek:
        "Αναμεταδότης WebSocket για σύζευξη όταν οι συσκευές δεν "
        "βρίσκονται στο ίδιο δίκτυο. Και οι δύο συνδέονται στο ίδιο "
        "«δωμάτιο», που προκύπτει από το μυστικό της σύζευξης, οπότε ο "
        "αναμεταδότης δεν βλέπει τίποτα αναγνώσιμο.",
  ),
  relayUrl("Relay URL", greek: "URL αναμεταδότη"),
  anyRelayThatSpeaksThe(
    "Any relay that speaks the room protocol works; "
    "tool/sync/sync_relay_server.dart is a reference one. Leave empty "
    "when the devices meet over the local network or manual paste.",
    greek:
        "Κάθε αναμεταδότης που μιλά το πρωτόκολλο δωματίων λειτουργεί· το "
        "tool/sync/sync_relay_server.dart είναι ένα παράδειγμα αναφοράς. "
        "Αφήστε το κενό όταν οι συσκευές συναντιούνται μέσω του τοπικού "
        "δικτύου ή με χειροκίνητη επικόλληση.",
  ),
  forNatTraversalBringYour(
    "For NAT traversal. Bring your own, a self-hosted coturn is "
    "recommended. Without one, symmetric-NAT pairs fail honestly.",
    greek:
        "Για τη διέλευση NAT. Χρησιμοποιήστε δικό σας· συνιστάται ένας "
        "coturn που φιλοξενείτε μόνοι σας. Χωρίς αυτόν, οι συζεύξεις πίσω "
        "από συμμετρικό NAT αποτυγχάνουν ανοιχτά.",
  ),
  turnUrl("TURN URL", greek: "URL TURN"),
  turnUsername("TURN username", greek: "Όνομα χρήστη TURN"),
  turnPassword("TURN password", greek: "Κωδικός TURN"),
  pairedDevices("Paired devices", greek: "Συζευγμένες συσκευές"),
  noDevicesPairedYetPair(
    "No devices paired yet. Pair a new device above.",
    greek:
        "Δεν έχει συζευχθεί καμία συσκευή. Συζεύξτε μια νέα συσκευή "
        "παραπάνω.",
  ),
  connect("Connect", greek: "Σύνδεση"),
  disconnect("Disconnect", greek: "Αποσύνδεση"),
  revoke("Revoke", greek: "Ανάκληση"),
  renameCurrent("Rename {current}", greek: "Μετονομασία του «{current}»"),
  revokeDevice("Revoke device?", greek: "Ανάκληση συσκευής;"),
  unpairFromNameTheyWill(
    "Unpair from {name}? They will keep this device until someone "
    "revokes there too.",
    greek:
        "Αποσύζευξη από «{name}»; Εκείνη θα εξακολουθήσει να θεωρεί αυτή "
        "τη συσκευή συζευγμένη μέχρι να γίνει ανάκληση και εκεί.",
  ),
  connecting("Connecting…", greek: "Σύνδεση…"),
  notConnected("Not connected", greek: "Μη συνδεδεμένη"),
  theRecordCouldNotBe(
    "The record could not be read: {error}",
    greek: "Η εγγραφή δεν μπόρεσε να διαβαστεί: {error}",
  ),
  noLongerPaired("No longer paired.", greek: "Δεν είναι πλέον συζευγμένη."),
  pairedDevice("Paired device", greek: "Συζευγμένη συσκευή"),
  lastConnected("Last connected", greek: "Τελευταία σύνδεση"),
  lastAddresses("Last addresses", greek: "Τελευταίες διευθύνσεις"),
  paired("Paired", greek: "Συζευγμένη"),
  profileAndProviders("Profile and providers", greek: "Προφίλ και πάροχοι"),
  yourProfileAndProvidersKeys(
    "Your profile and providers, keys included, are kept the same on "
    "both devices. The latest edit wins; where both changed the same "
    "thing, the device chosen here does.",
    greek:
        "Το προφίλ και οι πάροχοί σας, μαζί με τα κλειδιά, διατηρούνται "
        "ίδια και στις δύο συσκευές. Υπερισχύει η τελευταία αλλαγή· όπου "
        "και οι δύο άλλαξαν το ίδιο πράγμα, υπερισχύει η συσκευή που "
        "επιλέγεται εδώ.",
  ),
  deviceFingerprint("Device fingerprint", greek: "Αποτύπωμα συσκευής"),
  theCodeOverNameS(
    "The code over {name}'s sync key, as this device received it at "
    "the pair.",
    greek:
        "Ο κωδικός πάνω από το κλειδί συγχρονισμού της «{name}», όπως τον "
        "έλαβε αυτή η συσκευή κατά τη σύζευξη.",
  ),
  theStoredKeyIsNot(
    "The stored key is not a decodable key.",
    greek: "Το αποθηκευμένο κλειδί δεν είναι έγκυρο κλειδί.",
  ),
  thisDevice("This device", greek: "Αυτή η συσκευή"),
  aFingerprintIsACode(
    "A fingerprint is a code derived from a device's sync key. It is "
    "not a secret: it identifies a key and grants nothing. Connecting "
    "still requires a pairing code. To verify the pair, compare the "
    "Device fingerprint above with the code {name} shows under This "
    "device on its own Sync page. Matching codes mean the two devices "
    "are still the ones that completed the pairing.",
    greek:
        "Το αποτύπωμα είναι ένας κωδικός που προκύπτει από το κλειδί "
        "συγχρονισμού μιας συσκευής. Δεν είναι μυστικό: αναγνωρίζει ένα "
        "κλειδί και δεν παρέχει καμία πρόσβαση. Η σύνδεση απαιτεί και "
        "πάλι κωδικό σύζευξης. Για να επαληθεύσετε τη σύζευξη, συγκρίνετε "
        "το «Αποτύπωμα συσκευής» παραπάνω με τον κωδικό που δείχνει η "
        "«{name}» στο «Αυτή η συσκευή» της δικής της σελίδας "
        "Συγχρονισμού. Αν οι κωδικοί ταιριάζουν, οι δύο συσκευές είναι "
        "ακόμη αυτές που ολοκλήρωσαν τη σύζευξη.",
  ),
  fingerprintCopied("Fingerprint copied", greek: "Το αποτύπωμα αντιγράφηκε"),
  copyFingerprint("Copy fingerprint", greek: "Αντιγραφή αποτυπώματος"),
  noSync("No Sync", greek: "Χωρίς συγχρονισμό"),
  theOtherDevice("the other device", greek: "η άλλη συσκευή"),
  syncWithPeerName(
    "Sync with {peerName}?",
    greek: "Συγχρονισμός με «{peerName}»;",
  ),
  chooseWhoseProfileAndProviders(
    "Choose whose profile and providers to keep.",
    greek: "Επιλέξτε ποιανού το προφίλ και τους παρόχους θα κρατήσετε.",
  ),
  later("Later", greek: "Αργότερα"),
  openPairingWindow("Open pairing window", greek: "Άνοιγμα παραθύρου σύζευξης"),
  manualInvite("Manual invite", greek: "Χειροκίνητη πρόσκληση"),
  orPasteAPairingCode(
    "Or paste a pairing code",
    greek: "Ή επικολλήστε κωδικό σύζευξης",
  ),
  scanQrCode("Scan QR code", greek: "Σάρωση κωδικού QR"),
  pair("Pair", greek: "Σύζευξη"),
  pairing("Pairing", greek: "Σύζευξη"),
  waitingForTheOtherDevice(
    "Waiting for the other device…",
    greek: "Αναμονή για την άλλη συσκευή…",
  ),
  theDeviceHasBeenPaired(
    "The device has been paired.",
    greek: "Η συσκευή συζεύχθηκε.",
  ),
  deviceNameHasBeenPaired(
    "Device {name} has been paired.",
    greek: "Η συσκευή «{name}» συζεύχθηκε.",
  ),
  eitherDeviceCanNowDial(
    "Either device can now dial the other without re-pairing, and it "
    "is listed under Paired devices.",
    greek:
        "Οποιαδήποτε από τις δύο συσκευές μπορεί πλέον να συνδεθεί με την "
        "άλλη χωρίς νέα σύζευξη, και εμφανίζεται στις Συζευγμένες "
        "συσκευές.",
  ),
  pairAnotherDevice("Pair another device", greek: "Σύζευξη άλλης συσκευής"),
  pairingWindow("Pairing window", greek: "Παράθυρο σύζευξης"),
  pairingCancelled("Pairing cancelled.", greek: "Η σύζευξη ακυρώθηκε."),
  waitingForARoute("Waiting for a route…", greek: "Αναμονή για διαδρομή…"),
  showThisCodeToThe(
    "Show this code to the other device, or have it scan the QR. "
    "Going back cancels.",
    greek:
        "Δείξτε αυτόν τον κωδικό στην άλλη συσκευή ή αφήστε την να "
        "σαρώσει το QR. Η επιστροφή ακυρώνει τη σύζευξη.",
  ),
  pairingCodeCopied(
    "Pairing code copied",
    greek: "Ο κωδικός σύζευξης αντιγράφηκε",
  ),
  oneTimeCodeCode(
    "One-time code: {code}",
    greek: "Κωδικός μίας χρήσης: {code}",
  ),
  manualInviteWorksWithoutA(
    "Manual invite works without a relay or local network. Send this "
    "code to the other device any way you like; it replies with a "
    "second code you paste back here. Going back cancels.",
    greek:
        "Η χειροκίνητη πρόσκληση λειτουργεί χωρίς αναμεταδότη ή τοπικό "
        "δίκτυο. Στείλτε αυτόν τον κωδικό στην άλλη συσκευή με όποιον "
        "τρόπο θέλετε· εκείνη απαντά με δεύτερο κωδικό, που τον "
        "επικολλάτε εδώ. Η επιστροφή ακυρώνει την πρόσκληση.",
  ),
  copyInvite("Copy invite", greek: "Αντιγραφή πρόσκλησης"),
  inviteCodeCopied("Invite code copied"),
  pasteTheOtherDevicesReply(
    "Paste the other device's reply here:",
    greek: "Επικολλήστε εδώ την απάντηση της άλλης συσκευής:",
  ),
  completingThePairing(
    "Completing the pairing…",
    greek: "Ολοκλήρωση της σύζευξης…",
  ),
  unknown("unknown", greek: "άγνωστο"),
  confirmTheCodesMatchOn(
    "Confirm the codes match on both devices:",
    greek: "Επιβεβαιώστε ότι οι κωδικοί ταιριάζουν και στις δύο συσκευές:",
  ),
  theOtherDeviceCallsItself(
    "The other device calls itself \"{name}\".",
    greek: "Η άλλη συσκευή ονομάζεται «{name}».",
  ),
  match("Match", greek: "Ταιριάζουν"),
  dontMatch("Don't match", greek: "Δεν ταιριάζουν"),
  entoliCantUseTheCamera(
    "Entoli can't use the camera.",
    greek: "Το Entoli δεν μπορεί να χρησιμοποιήσει την κάμερα.",
  ),
  allowItUnderSettingsEntoli(
    "Allow it under Settings, Entoli, Camera, or go back and paste "
    "the pairing code instead.",
    greek:
        "Επιτρέψτε το στις Ρυθμίσεις, Entoli, Κάμερα, ή επιστρέψτε και "
        "επικολλήστε τον κωδικό σύζευξης.",
  ),
  allowItWhenEntoliAsks(
    "Allow it when Entoli asks. If it no longer asks, allow it under "
    "Settings, Apps, Entoli, Permissions, Camera, or go back and "
    "paste the pairing code instead.",
    greek:
        "Επιτρέψτε το όταν το ζητήσει το Entoli. Αν δεν το ζητά πλέον, "
        "επιτρέψτε το στις Ρυθμίσεις, Εφαρμογές, Entoli, Δικαιώματα, "
        "Κάμερα, ή επιστρέψτε και επικολλήστε τον κωδικό σύζευξης.",
  ),
  thisSharedChatsLinkArrived(
    "This shared chat's link arrived cut short.",
    greek: "Ο σύνδεσμος αυτής της κοινόχρηστης συνομιλίας έφτασε κομμένος.",
  ),
  couldNotOpenThisFile(
    "Could not open this file: {error}",
    greek: "Δεν ήταν δυνατό το άνοιγμα αυτού του αρχείου: {error}",
  ),
  couldNotFindSlugIn(
    "Could not find {slug} in the marketplace.",
    greek: "Δεν βρέθηκε το «{slug}» στον κατάλογο.",
  ),
  couldNotImportThisChat(
    "Could not import this chat: {error}",
    greek: "Δεν ήταν δυνατή η εισαγωγή αυτής της συνομιλίας: {error}",
  ),
  thisLinkDoesNotHold(
    "This link does not hold a shared chat.",
    greek: "Αυτός ο σύνδεσμος δεν περιέχει κοινόχρηστη συνομιλία.",
  ),
  thisFileDoesNotHold(
    "This file does not hold a shared chat.",
    greek: "Αυτό το αρχείο δεν περιέχει κοινόχρηστη συνομιλία.",
  ),
  initialSetup("Initial Setup", greek: "Αρχική ρύθμιση"),
  setup("Setup", greek: "Ρύθμιση"),
  installingNameSoPurpose(
    "Installing {name}, so {purpose}",
    greek: "Εγκατάσταση: {name}, ώστε {purpose}",
  ),
  couldNotInstallName(
    "Could not install {name}.",
    greek: "Αδυναμία εγκατάστασης: {name}.",
  ),
  stepStepOfCountStatus(
    "Step {step} of {count} · {status}",
    greek: "Βήμα {step} από {count} · {status}",
  ),
  skippedWhenSkipped(
    "Skipped, {whenSkipped}",
    greek: "Παραλείφθηκε· {whenSkipped}",
  ),
  starting("Starting…", greek: "Εκκίνηση…"),
  unpackingName("Unpacking {name}…", greek: "Αποσυμπίεση: {name}…"),
  downloadingNameReceivedOfTotal(
    "Downloading {name} · {received} of {total}",
    greek: "Λήψη: {name} · {received} από {total}",
  ),
  downloadingName("Downloading {name}…", greek: "Λήψη: {name}…"),
  theModelCatalog("the model catalog", greek: "κατάλογος μοντέλων"),
  thePickersCanSayWhat(
    "the pickers can say what each model costs and does.",
    greek: "οι επιλογείς να δείχνουν τι κοστίζει και τι κάνει κάθε μοντέλο.",
  ),
  itIsFetchedAgainOn(
    "it is fetched again on the next launch.",
    greek: "θα ληφθεί ξανά στην επόμενη εκκίνηση.",
  ),
  modelsDevDidNotSend(
    "models.dev did not send it.",
    greek: "Το models.dev δεν τον έστειλε.",
  ),
  theAgentHasATerminal(
    "the agent has a terminal to work in.",
    greek: "ο πράκτορας να έχει τερματικό για να εργάζεται.",
  ),
  installLaterInTerminal(
    "it can be installed later under Settings > Terminal.",
    greek: "μπορεί να εγκατασταθεί αργότερα στις Ρυθμίσεις > Τερματικό.",
  ),
  theAgentHasABrowser(
    "the agent has a browser to open pages in.",
    greek: "ο πράκτορας να έχει πρόγραμμα περιήγησης για να ανοίγει σελίδες.",
  ),
  installLaterInAgentBrowser(
    "it can be installed later under Settings > Agent Browser.",
    greek:
        "μπορεί να εγκατασταθεί αργότερα στις Ρυθμίσεις > Πρόγραμμα "
        "περιήγησης πράκτορα.",
  ),
  skip("Skip", greek: "Παράλειψη"),
  welcomeToEntoli("Welcome to Entoli", greek: "Καλώς ήρθατε στο Entoli"),
  helloWelcomeToEntoliIm(
    "Hello! Welcome to Entoli. I'm here to welcome you and help you "
    "customize the experience.\n\nBy the way, if you ever want to "
    "talk to me again, just type /entoli-welcome-party and I'll "
    "respond.\n\nI have a few brief questions for you. What's your "
    "name?",
    greek:
        "Γεια σας! Καλώς ήρθατε στο Entoli. Είμαι εδώ για να σας "
        "καλωσορίσω και να σας βοηθήσω να προσαρμόσετε την εμπειρία "
        "σας.\n\nΒέβαια, αν θελήσετε ποτέ να μιλήσετε ξανά μαζί μου, "
        "πληκτρολογήστε /entoli-welcome-party και θα απαντήσω.\n\nΈχω "
        "μερικές σύντομες ερωτήσεις για εσάς. Πώς σας λένε;",
  ),
  anAssistantThatRunsOn(
    "An assistant that runs on your machine and answers to you.",
    greek:
        "Ένας βοηθός που τρέχει στον υπολογιστή σας και λογοδοτεί σε "
        "εσάς.",
  ),
  connectAndUseAllYour(
    "Connect and use all your providers",
    greek: "Συνδέστε και χρησιμοποιήστε όλους τους παρόχους σας",
  ),
  ollamaCloudMistralOpenAIAnthropic(
    "Ollama Cloud, Mistral, OpenAI, Anthropic, Google, Microsoft, and "
    "more...",
    greek:
        "Ollama Cloud, Mistral, OpenAI, Anthropic, Google, Microsoft και "
        "άλλοι...",
  ),
  dataAndProcessingOnYour(
    "Data and processing on your device",
    greek: "Δεδομένα και επεξεργασία στη συσκευή σας",
  ),
  automateTheBoringPartsOf(
    "Automate the boring parts of life",
    greek: "Αυτοματοποιήστε τα βαρετά μέρη της ζωής",
  ),
  automateTasksAcrossYourDevice(
    "Automate tasks across your device, including the web",
    greek:
        "Αυτοματοποιήστε εργασίες σε όλη τη συσκευή σας, ακόμη και στον "
        "ιστό",
  ),
  syncAcrossDevices(
    "Sync across devices",
    greek: "Συγχρονισμός μεταξύ συσκευών",
  ),
  entoliCanSyncYourChats(
    "Entoli can sync your chats and data privately across devices",
    greek:
        "Το Entoli μπορεί να συγχρονίζει ιδιωτικά τις συνομιλίες και τα "
        "δεδομένα σας μεταξύ συσκευών",
  ),
  trulyPrivate("Truly private", greek: "Πραγματικά ιδιωτικό"),
  youControlWhoSeesYour(
    "You control who sees your data with a powerful but simple "
    "provider dashboard",
    greek:
        "Εσείς ελέγχετε ποιος βλέπει τα δεδομένα σας, με έναν ισχυρό αλλά "
        "απλό πίνακα παρόχων",
  ),
  connectAModel("Connect a Model", greek: "Σύνδεση μοντέλου"),
  setOneUpToContinue(
    "Set one up to continue.",
    greek: "Ρυθμίστε ένα για να συνεχίσετε.",
  ),
  nModelReady("{n} model ready", greek: "{n} μοντέλο έτοιμο"),
  nModelsReady("{n} models ready", greek: "{n} μοντέλα έτοιμα"),
  useYourCopilotPlanThrough(
    "Use your Copilot plan, through Copilot CLI.",
    greek: "Χρησιμοποιήστε το πλάνο Copilot σας, μέσω του Copilot CLI.",
  ),
  useYourChatGPTPlanThrough(
    "Use your ChatGPT plan, through Codex CLI.",
    greek: "Χρησιμοποιήστε το πλάνο ChatGPT σας, μέσω του Codex CLI.",
  ),
  useYourGoogleAiPlan(
    "Use your Google AI plan, through Antigravity CLI.",
    greek: "Χρησιμοποιήστε το πλάνο Google AI σας, μέσω του Antigravity CLI.",
  ),
  useYourClaudePlanThrough(
    "Use your Claude plan, through Claude CLI.",
    greek: "Χρησιμοποιήστε το πλάνο Claude σας, μέσω του Claude CLI.",
  ),
  localModel("Local Model", greek: "Τοπικό μοντέλο"),
  downloadAModelNoKey(
    "Download a model. No key, no network.",
    greek: "Κατεβάστε ένα μοντέλο. Χωρίς κλειδί, χωρίς δίκτυο.",
  ),
  otherProvidersAndEndpointsBy(
    "Other providers, and endpoints by URL.",
    greek: "Άλλοι πάροχοι και endpoints μέσω URL.",
  ),
  untickTheLicence("Untick the licence?", greek: "Αποεπιλογή της άδειας;"),
  byUntickingTheAppWill(
    "By unticking, the app will restart.",
    greek: "Με την αποεπιλογή, η εφαρμογή θα επανεκκινήσει.",
  ),
  restart("Restart", greek: "Επανεκκίνηση"),
  iHaveReadTheLicence(
    "I have read the licence, and I take full responsibility for how "
    "I use Entoli and what I let it do.",
    greek:
        "Έχω διαβάσει την άδεια χρήσης και αναλαμβάνω την πλήρη ευθύνη "
        "για το πώς χρησιμοποιώ το Entoli και για ό,τι του επιτρέπω να "
        "κάνει.",
  ),
  checkItsWork("Check Its Work", greek: "Ελέγχετε τη δουλειά του"),
  scrollToTheBottomTo(
    "Scroll to the bottom to agree and continue",
    greek: "Κάντε κύλιση μέχρι το τέλος για να συμφωνήσετε και να συνεχίσετε",
  ),
  aiCanMakeMistakesReview(
    "AI can make mistakes. Review what it does, and the commands you "
    "approve, before you rely on them. Entoli comes under the licence "
    "below, with no warranty.",
    greek:
        "Η τεχνητή νοημοσύνη μπορεί να κάνει λάθη. Ελέγχετε όσα κάνει και "
        "τις εντολές που εγκρίνετε προτού βασιστείτε σε αυτά. Το Entoli "
        "διέπεται από την παρακάτω άδεια χρήσης, χωρίς εγγύηση.",
  ),
  scrollToTheEndTo("Scroll to the end to agree"),
  copyPairingCode("Copy pairing code", greek: "Αντιγραφή κωδικού σύζευξης"),
  disconnected("Disconnected", greek: "Αποσυνδεδεμένη"),
  pairedByIcloudSync(
    "Paired by iCloud Sync, which keeps it paired while it is on.",
    greek:
        "Σε σύζευξη μέσω του συγχρονισμού iCloud, που τη διατηρεί όσο είναι ενεργός.",
  ),
  connectAutomatically("Connect automatically", greek: "Αυτόματη σύνδεση"),
  connectPairedDevicesWhen(
    "Connect paired devices when Entoli opens, and again when one drops. One you disconnect stays so until you connect it, or either device restarts Entoli.",
    greek:
        "Σύνδεση με τις συζευγμένες συσκευές όταν ανοίγει το Entoli, και ξανά όταν διακοπεί κάποια. Όποια αποσυνδέσετε μένει έτσι μέχρι να τη συνδέσετε ή να επανεκκινήσει το Entoli σε μία από τις δύο συσκευές.",
  ),
  enableIcloudSync("Enable iCloud Sync", greek: "Συγχρονισμός iCloud"),
  pairYourAppleDevices(
    "Pair your Apple devices by themselves, and reach them away from home. Any device signed in to your Apple Account with Entoli on it can then use this one's chats, and stays paired while this is on.",
    greek:
        "Αυτόματη σύζευξη των συσκευών Apple σας και πρόσβαση σε αυτές εκτός σπιτιού. Κάθε συσκευή με το Entoli που είναι συνδεδεμένη στον Λογαριασμό Apple σας μπορεί τότε να χρησιμοποιεί τις συνομιλίες αυτής εδώ, και μένει σε σύζευξη όσο αυτό είναι ενεργό.",
  );

  const DevicesPhrase(this.english, {this.greek});

  @override
  final String english;
  @override
  final String? greek;
}
