import '../../theme/faq.dart';

// Help for setup-heavy settings screens, opened from each screen's ? (one place per screen, never repeated on the page).

// ── AI providers ──────────────────────────────────────────────────────

const aiFaq = [
  (
    q: 'What does an AI provider do in Booktale?',
    a: 'It powers the reading helpers: Recap (the story so far, without spoilers) and Who’s Who (the characters you’ve met). Reading and listening never need one.',
    link: null,
    url: null,
  ),
  (
    q: 'Which one should I pick?',
    a: 'Gemini or OpenRouter if you want free: both give keys that cost nothing for light use. OpenAI and Claude are paid per use and usually cost cents a month for recaps. Ollama is free and private but needs your own computer to be on.',
    link: null,
    url: null,
  ),
  (
    q: 'What gets sent?',
    a: 'Only the chapters you’ve already read, and only when you ask for a recap or Who’s Who. It goes straight from this device to the provider you chose, never to a Booktale server.',
    link: null,
    url: null,
  ),
  (
    q: 'Is my key safe?',
    a: 'It’s locked with your device’s secure storage and only sent to its own service. Anyone with your key could spend your credit, so don’t share it. You can delete a key on the service’s website at any time.',
    link: null,
    url: null,
  ),
  (
    q: 'It says my key didn’t work',
    a: 'Copy it again; keys are long and easy to cut short. For OpenAI and Claude, the account also needs credit added under Billing. A new key can take a minute to start working.',
    link: null,
    url: null,
  ),
];

final aiSteps = <String, List<SetupStep>>{
  'gemini': [
    step(
      'Open Google AI Studio',
      'Sign in with any Google account.',
      link: 'Open AI Studio',
      url: 'https://aistudio.google.com/apikey',
    ),
    step('Tap Create API key', 'Pick a project, or let it make one. No card is needed.'),
    step('Copy the key', 'It starts with “AIza”. Come back and paste it here.'),
  ],
  'openrouter': [
    step(
      'Open OpenRouter',
      'Sign in with Google, GitHub or email. Your Kothagolp key works too.',
      link: 'Open OpenRouter',
      url: 'https://openrouter.ai/settings/keys',
    ),
    step('Tap Create API Key', 'Name it Booktale. No credit is needed for free models.'),
    step('Copy the key', 'It starts with “sk-or-”. Come back and paste it here.'),
  ],
  'openai': [
    step(
      'Sign in to OpenAI Platform',
      'This is separate from a ChatGPT subscription.',
      link: 'Open OpenAI Platform',
      url: 'https://platform.openai.com/api-keys',
    ),
    step('Add credit', 'Settings › Billing. A few dollars lasts a long time for recaps.'),
    step('Create a secret key', 'API keys › Create new secret key.'),
    step('Copy it now', 'It’s shown only once. Paste it here.'),
  ],
  'claude': [
    step(
      'Sign in to the Claude Console',
      'This is separate from a Claude.ai subscription.',
      link: 'Open Claude Console',
      url: 'https://console.anthropic.com/settings/keys',
    ),
    step('Add credit', 'Settings › Billing.'),
    step('Create a key', 'API Keys › Create Key. Name it Booktale.'),
    step('Copy it now', 'It’s shown only once. Paste it here.'),
  ],
  'ollama': [
    step(
      'Install Ollama on your computer',
      'Mac, Windows or Linux.',
      link: 'Open ollama.com',
      url: 'https://ollama.com',
    ),
    step('Download a model', 'In a terminal: ollama pull llama3.2'),
    step(
      'Let your device reach it',
      'Set OLLAMA_HOST to 0.0.0.0 and restart Ollama. Your device and computer must be on the same Wi-Fi.',
    ),
    step('Enter the address', 'Your computer’s local IP and port 11434, like 192.168.1.20:11434.'),
  ],
  'other': [
    step('Find the API address', 'Any service that speaks the OpenAI API: Groq, Together, Mistral, LM Studio and more. Its docs give a base URL, usually ending in /v1.'),
    step('Make a key', 'In that service’s account settings. Local servers like LM Studio need no key.'),
    step('Enter both here', 'The address goes in Address, the key in API key. The key is only ever sent to that address.'),
  ],
};

// ── Backup & Sync ─────────────────────────────────────────────────────

const backupFaq = [
  (
    q: 'What’s in a backup?',
    a: 'Your library, shelves, reading progress, notes and settings. Downloaded chapters, covers and your own book files aren’t included, so a backup stays small: chapters download again, and your books come back when you add their files.',
    link: null,
    url: null,
  ),
  (
    q: 'Where are backups kept?',
    a: 'In the Backups folder inside your Booktale folder on this device. Booktale keeps the last 7, automatic and manual together.',
    link: null,
    url: null,
  ),
  (
    q: 'How do I move to a new device?',
    a: 'Tap Back Up Now, then copy the newest .booktale file from the Backups folder to the new device. There, open Restore from Backup › From a File.',
    link: null,
    url: null,
  ),
  (
    q: 'What’s the difference between Sync and Backup?',
    a: 'Sync keeps two devices the same as you read, through your own Google Drive. A backup is a copy from one moment, to go back to if something goes wrong. You can use both.',
    link: null,
    url: null,
  ),
  (
    q: 'Can I bring my library from another app?',
    a: 'Yes: Kothagolp, Novery, LNReader and QuickNovel. Make a backup in that app first; Booktale shows you where. Then pick that file under Import.',
    link: null,
    url: null,
  ),
];

// ── Tracking ──────────────────────────────────────────────────────────

const trackingFaq = [
  (
    q: 'What does tracking do?',
    a: 'It updates your lists on sites like AniList or NovelUpdates as you read.',
    link: null,
    url: null,
  ),
  (
    q: 'Which service should I use?',
    a: 'The one you already have a list on. NovelUpdates suits web novels; AniList, MyAnimeList, MangaBaka and Hoshika light novels; Hardcover books. You can connect more than one.',
    link: null,
    url: null,
  ),
  (
    q: 'What gets sent?',
    a: 'Only status, chapter, score and dates, and only to services you connect. You sign in on the service’s own website, so Booktale never sees your password.',
    link: null,
    url: null,
  ),
  (
    q: 'What if I’m offline?',
    a: 'Changes wait on this device and are sent the next time you open Booktale online. Booktale never moves a list backwards on its own.',
    link: null,
    url: null,
  ),
  (
    q: 'Does it track while I read in Incognito?',
    a: 'No. Nothing is sent while Incognito is on.',
    link: null,
    url: null,
  ),
  (
    q: 'What does “Get Progress from Trackers” do?',
    a: 'If you read somewhere else, Booktale catches up to the tracker. It never moves progress backwards.',
    link: null,
    url: null,
  ),
];

// ── Sources ────────────────────────────────────────────────────────

const extensionsFaq = [
  (
    q: 'What is a source?',
    a: 'Somewhere Booktale gets books from: a website you read, or a server or drive where you keep your own. Tap + to add one. Touch and hold a source to pin it to the top.',
    link: null,
    url: null,
  ),
  (
    q: 'What can I connect under Cloud & Catalogues?',
    a: 'Places where you already keep books: a Calibre, Kavita, Komga or BookOrbit server, or any service with an OPDS address. Booktale shows what’s there and downloads the books you pick.',
    link: null,
    url: null,
  ),
  (
    q: 'What is a novel source?',
    a: 'A small add-on that lets Booktale read one website: search it, show its novels and load chapters. Each website needs its own source.',
    link: null,
    url: null,
  ),
  (
    q: 'Where do novel sources come from?',
    a: 'From repositories, lists of sources run by the community. Booktale comes with none and doesn’t make, check or host them. Add ones you trust under Repositories.',
    link: null,
    url: null,
  ),
  (
    q: 'Why does a source say “Review”?',
    a: 'It comes from a repository you haven’t trusted yet, so it stays off until you look at it and choose Trust and Turn On.',
    link: null,
    url: null,
  ),
  (
    q: 'How do I update my sources?',
    a: 'A dot beside Sources in Browse means an update is ready. Tap Update All at the top of the list.',
    link: null,
    url: null,
  ),
  (
    q: 'A source stopped working',
    a: 'Update it first. If the site asks for a check or a sign-in, open the website from Source Settings and finish it there. Clearing its cookies fixes most other problems; if the site moved, change its website address.',
    link: null,
    url: null,
  ),
  (
    q: 'Does removing a source delete my novels?',
    a: 'No. Novels you added stay in your library with their progress, and downloaded chapters stay readable. New chapters won’t load until the source is back.',
    link: null,
    url: null,
  ),
];

const reposFaq = [
  (
    q: 'What is a repository?',
    a: 'A list of novel sources someone publishes, with a link. Adding it lets you install any source on that list and get its updates.',
    link: null,
    url: null,
  ),
  (
    q: 'How do I add one?',
    a: 'Copy the repository link from its website or community page, tap Add Repository and paste it. Booktale shows what’s in it before you trust it.',
    link: null,
    url: null,
  ),
  (
    q: 'What does trusting a repository mean?',
    a: 'Its sources can be turned on without a review each time. Sources run code from the internet, so trust only repositories you know.',
    link: null,
    url: null,
  ),
  (
    q: 'What does signed mean?',
    a: 'The owner signs the list with a key only they have. Booktale remembers that key when you add the repository, and stops updates if the list is ever signed by someone else. It shows who the updates come from, not that the sources are safe.',
    link: null,
    url: null,
  ),
  (
    q: 'What happens if I remove one?',
    a: 'Sources you installed from it stay and keep working, but won’t get updates from it.',
    link: null,
    url: null,
  ),
];
