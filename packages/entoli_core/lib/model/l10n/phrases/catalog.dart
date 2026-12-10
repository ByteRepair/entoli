import "../phrase.dart";

/// What the providers, the models and the integrations say of themselves.
enum CatalogPhrase with Phrase {
  memory("Memory", greek: "Μνήμη"),
  browser("Browser", greek: "Πρόγραμμα περιήγησης"),
  calendar("Calendar", greek: "Ημερολόγιο"),
  letsTheAgentReadTheEvents(
    "Lets the agent read the events in this device's calendars, and "
    "add, change or delete them once you approve.",
    greek:
        "Επιτρέπει στον πράκτορα να διαβάζει τα συμβάντα στα ημερολόγια "
        "αυτής της συσκευής και να τα προσθέτει, να τα αλλάζει ή να τα "
        "διαγράφει μόλις το εγκρίνετε.",
  ),
  tasks("Tasks", greek: "Εργασίες"),
  letsTheAgentReadYour(
    "Lets the agent read your to-do lists, and add, complete, change "
    "or delete tasks once you approve.",
    greek:
        "Επιτρέπει στον πράκτορα να διαβάζει τις λίστες εργασιών σας και "
        "να προσθέτει, να ολοκληρώνει, να αλλάζει ή να διαγράφει εργασίες "
        "μόλις το εγκρίνετε.",
  ),
  clock("Clock", greek: "Ρολόι"),
  letsTheAgentSetAlarms(
    "Lets the agent set alarms and timers on this device once you "
    "approve.",
    greek:
        "Επιτρέπει στον πράκτορα να ορίζει ξυπνητήρια και χρονόμετρα σε "
        "αυτή τη συσκευή μόλις το εγκρίνετε.",
  ),
  email("Email", greek: "Email"),
  letsTheAgentWriteDrafts(
    "Lets the agent write drafts for you to send and, where the mail "
    "app allows it, read your email and send what you approve.",
    greek:
        "Επιτρέπει στον πράκτορα να γράφει πρόχειρα για να τα στείλετε "
        "εσείς και, όπου το επιτρέπει η εφαρμογή αλληλογραφίας, να "
        "διαβάζει το email σας και να στέλνει ό,τι εγκρίνετε.",
  ),
  externalFiles("External Files", greek: "Εξωτερικά αρχεία"),
  letsTheAgentReadTheFolders(
    "Lets the agent read the folders you pick from your files, iCloud "
    "Drive, Google Drive or Dropbox among them, and change them once "
    "you approve.",
    greek:
        "Επιτρέπει στον πράκτορα να διαβάζει τους φακέλους που επιλέγετε "
        "από τα αρχεία σας, μεταξύ άλλων από iCloud Drive, Google Drive ή "
        "Dropbox, και να τους αλλάζει μόλις το εγκρίνετε.",
  ),
  theAgentSeesTheseFolders(
    "The agent sees these folders and what is in them, and nothing "
    "else.",
    greek:
        "Ο πράκτορας βλέπει αυτούς τους φακέλους και το περιεχόμενό τους, "
        "και τίποτε άλλο.",
  ),
  location("Location", greek: "Τοποθεσία"),
  letsTheAgentReadWhere(
    "Lets the agent read where this device is, for questions like the "
    "weather or what is nearby.",
    greek:
        "Επιτρέπει στον πράκτορα να διαβάζει πού βρίσκεται αυτή η "
        "συσκευή, για ερωτήσεις όπως ο καιρός ή τι υπάρχει κοντά.",
  ),
  readMessageHistory(
    "Read Message History",
    greek: "Ανάγνωση ιστορικού μηνυμάτων",
  ),
  letsTheAgentReadWhat(
    "Lets the agent read what was said in your conversations in "
    "Messages.",
    greek:
        "Επιτρέπει στον πράκτορα να διαβάζει τι ειπώθηκε στις συνομιλίες "
        "σας στα Μηνύματα.",
  ),
  messages("Messages", greek: "Μηνύματα"),
  letsTheAgentWriteText(
    "Lets the agent write text messages for you to send and, where "
    "the messages app allows it, list your conversations and send "
    "what you approve.",
    greek:
        "Επιτρέπει στον πράκτορα να γράφει μηνύματα για να τα στείλετε "
        "εσείς και, όπου το επιτρέπει η εφαρμογή μηνυμάτων, να εμφανίζει "
        "τις συνομιλίες σας και να στέλνει ό,τι εγκρίνετε.",
  ),
  music("Music", greek: "Μουσική"),
  letsTheAgentSeeWhat(
    "Lets the agent see what is playing and search your music, and "
    "play, pause or skip once you approve.",
    greek:
        "Επιτρέπει στον πράκτορα να βλέπει τι παίζει και να αναζητά στη "
        "μουσική σας, και να αναπαράγει, να κάνει παύση ή να προσπερνά "
        "μόλις το εγκρίνετε.",
  ),
  server("Server", greek: "Διακομιστής"),
  caldavServerHint(
    "https://caldav.icloud.com, https://caldav.fastmail.com, or your "
    "Nextcloud's https://cloud.example.com/remote.php/dav.",
    greek:
        "https://caldav.icloud.com, https://caldav.fastmail.com ή το "
        "https://cloud.example.com/remote.php/dav του Nextcloud σας.",
  ),
  userName("User name", greek: "Όνομα χρήστη"),
  password("Password", greek: "Κωδικός πρόσβασης"),
  caldavPasswordHint(
    "An app password where your provider asks for one, as iCloud "
    "does.",
    greek: "Κωδικός εφαρμογής όπου τον ζητά ο πάροχός σας, όπως το iCloud.",
  ),
  emailAddress("Email address", greek: "Διεύθυνση email"),
  mailPasswordHint(
    "An app password where your provider asks for one, as iCloud, "
    "Gmail and Outlook do.",
    greek:
        "Κωδικός εφαρμογής όπου τον ζητά ο πάροχός σας, όπως το iCloud, "
        "το Gmail και το Outlook.",
  ),
  imapServer("IMAP server", greek: "Διακομιστής IMAP"),
  imapPort("IMAP port", greek: "Θύρα IMAP"),
  imapPortHint(
    "993 for TLS, 143 for STARTTLS.",
    greek: "993 για TLS, 143 για STARTTLS.",
  ),
  smtpServer("SMTP server", greek: "Διακομιστής SMTP"),
  smtpPort("SMTP port", greek: "Θύρα SMTP"),
  smtpPortHint(
    "465 for TLS, 587 for STARTTLS.",
    greek: "465 για TLS, 587 για STARTTLS.",
  ),
  whereItIsNotThe(
    "Where it is not the email address.",
    greek: "Όταν δεν είναι η διεύθυνση email.",
  ),
  hostedOpenModelsConnectedWith(
    "Hosted open models, connected with an Ollama key.",
    greek: "Φιλοξενούμενα ανοικτά μοντέλα, με σύνδεση μέσω κλειδιού Ollama.",
  ),
  useYourLeChatPlan(
    "Use your Le Chat plan, with a key from Mistral Vibe.",
    greek:
        "Χρησιμοποιήστε το πλάνο Le Chat σας, με κλειδί από το Mistral "
        "Vibe.",
  ),
  images("Images", greek: "Εικόνες"),
  theSmallestAndFastestMultilingual(
    "The smallest and fastest multilingual model.",
    greek: "Το μικρότερο και ταχύτερο πολύγλωσσο μοντέλο.",
  ),
  lowestLatencyTranscribesOnlyThe(
    "Lowest latency. Transcribes only the audio spoken, without Whisper's 30-second padding.",
    greek:
        "Η χαμηλότερη καθυστέρηση. Μεταγράφει μόνο τον ήχο που ειπώθηκε, χωρίς το περιθώριο των 30 δευτερολέπτων του Whisper.",
  ),
  moreAccurateThanWhisperTiny(
    "More accurate than Whisper tiny, and still fast on a phone.",
    greek: "Πιο ακριβές από το Whisper tiny και ακόμη γρήγορο σε κινητό.",
  ),
  severalTimesFasterThanWhisper(
    "Several times faster than Whisper at similar accuracy, in its five languages.",
    greek:
        "Πολλαπλάσια ταχύτερο από το Whisper με παρόμοια ακρίβεια, στις πέντε γλώσσες του.",
  ),
  theMostAccurateBestSuited(
    "The most accurate. Best suited to desktops; slow on a phone.",
    greek: "Το πιο ακριβές. Ταιριάζει καλύτερα σε υπολογιστές· αργό σε κινητό.",
  ),
  aSingleLightweightVoice(
    "A single lightweight voice.",
    greek: "Μία ελαφριά φωνή.",
  ),
  eightVoicesInASmall(
    "Eight voices in a small download.",
    greek: "Οκτώ φωνές σε μικρή λήψη.",
  ),
  theHighestQualityAndThe(
    "The highest quality, and the only multilingual voice. 103 voices, three of them English.",
    greek:
        "Η υψηλότερη ποιότητα και η μόνη πολύγλωσση φωνή. 103 φωνές, τρεις από τις οποίες αγγλικές.",
  ),
  languages99("99 languages", greek: "99 γλώσσες"),
  englishLanguage("English", greek: "Αγγλικά"),
  chineseEnglishJapaneseKoreanCantonese(
    "Chinese, English, Japanese, Korean, Cantonese",
    greek: "Κινεζικά, αγγλικά, ιαπωνικά, κορεατικά, καντονέζικα",
  ),
  englishChinese("English, Chinese", greek: "Αγγλικά, κινεζικά"),
  systemLanguages("System languages", greek: "Γλώσσες συστήματος"),
  onGooglesFreeTierYour(
    "On Google's free tier, your prompts and the replies are used to improve Google's products, and people at Google may read them. Do not send anything private, confidential or personal. A key with billing turned on is not used this way.",
    greek:
        "Στη δωρεάν βαθμίδα της Google, οι προτροπές και οι απαντήσεις σας χρησιμοποιούνται για τη βελτίωση των προϊόντων της Google και άτομα στη Google μπορεί να τις διαβάσουν. Μην στέλνετε τίποτα ιδιωτικό, εμπιστευτικό ή προσωπικό. Ένα κλειδί με ενεργή χρέωση δεν χρησιμοποιείται με αυτόν τον τρόπο.",
  ),
  onMistralsFreeExperimentPlan(
    "On Mistral's free Experiment plan your prompts may be used to train its models. A paid plan, or a Le Chat Pro or Team key, is not used this way.",
    greek:
        "Στο δωρεάν πλάνο Experiment της Mistral, οι προτροπές σας μπορεί να χρησιμοποιηθούν για την εκπαίδευση των μοντέλων της. Ένα πληρωμένο πλάνο ή ένα κλειδί Le Chat Pro ή Team δεν χρησιμοποιείται με αυτόν τον τρόπο.",
  ),
  theGlmFlashModelsAre(
    "The GLM Flash models are free. Z.ai's terms do not say how prompts sent to the free models are handled, so treat them as not private.",
    greek:
        "Τα μοντέλα GLM Flash είναι δωρεάν. Οι όροι του Z.ai δεν αναφέρουν πώς διαχειρίζονται οι προτροπές που στέλνονται στα δωρεάν μοντέλα, γι' αυτό θεωρήστε τις μη ιδιωτικές.",
  ),
  apiBudget("API budget", greek: "Προϋπολογισμός API"),
  vibeBudget("Vibe budget", greek: "Προϋπολογισμός Vibe"),
  monthlyCredits("Monthly credits", greek: "Μηνιαίες μονάδες"),
  purchasedCredits("Purchased credits", greek: "Αγορασμένες μονάδες"),
  session("Session", greek: "Συνεδρία"),
  creditLimit("Credit limit", greek: "Όριο μονάδων"),
  dailyRequests("Daily requests", greek: "Ημερήσια αιτήματα"),
  requestsPerMinute("Requests per minute", greek: "Αιτήματα ανά λεπτό"),
  projectTokensPerMinute(
    "Project tokens per minute",
    greek: "Token έργου ανά λεπτό",
  ),
  tokensPerMinute("Tokens per minute", greek: "Token ανά λεπτό"),
  integrations("Integrations", greek: "Ενσωματώσεις"),
  folders("Folders", greek: "Φάκελοι"),
  onDevice("On-device", greek: "Στη συσκευή"),
  triggers("Triggers", greek: "Εναύσματα"),
  shell("Shell", greek: "Κέλυφος"),
  web("Web", greek: "Ιστός"),
  directories("Directories", greek: "Κατάλογοι"),
  approximateLocation(
    "Lets the agent read roughly where you are, for questions like the weather. This device has no location service, so it is guessed from your IP address by ipinfo.io and is good to a city at best.",
    greek:
        "Επιτρέπει στον πράκτορα να διαβάζει κατά προσέγγιση πού βρίσκεστε, για ερωτήσεις όπως ο καιρός. Αυτή η συσκευή δεν έχει υπηρεσία τοποθεσίας, οπότε η θέση εκτιμάται από τη διεύθυνση IP σας μέσω του ipinfo.io, με ακρίβεια πόλης στην καλύτερη περίπτωση.",
  ),
  calendarAccount(
    "Lets the agent read the events in your calendar account, and add, change or delete them once you approve, signing in over CalDAV.",
    greek:
        "Επιτρέπει στον πράκτορα να διαβάζει τα συμβάντα στον λογαριασμό ημερολογίου σας και να τα προσθέτει, να τα αλλάζει ή να τα διαγράφει μόλις το εγκρίνετε, με σύνδεση μέσω CalDAV.",
  ),
  emailAccount(
    "Lets the agent read your email, put drafts in your Drafts folder, and send what you approve, signing in to your account.",
    greek:
        "Επιτρέπει στον πράκτορα να διαβάζει το email σας, να βάζει πρόχειρα στον φάκελο προχείρων και να στέλνει ό,τι εγκρίνετε, με σύνδεση στον λογαριασμό σας.",
  );

  const CatalogPhrase(this.english, {this.greek});

  @override
  final String english;
  @override
  final String? greek;
}
