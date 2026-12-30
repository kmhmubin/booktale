import '../../theme/faq.dart';

// Help for setup-heavy settings screens, opened from each screen's ? (one place per screen, never repeated on the page).

// ── AI providers ──────────────────────────────────────────────────────

const aiFaq = [
  (
    q: 'What does an AI provider do in Booktale?',
    a: 'It powers Recap (the story so far, without spoilers), Characters (who you’ve met) and AI Picks (what to read next). Some also offer voices. You can read without one.',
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
    a: 'Recap and Characters send chapters you’ve already read. AI Picks sends what’s in your library, how far you’ve read and Your Taste. It goes straight from this device to the provider you chose, never to a Booktale server.',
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
    step('Enter both here', 'The address goes in Address, the key in API Key. The key is only ever sent to that address.'),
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
    a: 'Tap Back Up Now, then copy the newest .booktale file from the Backups folder to the new device. There, tap Booktale under Import and choose that file. It replaces the library on that device.',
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
    a: 'Yes: Kothagolp, Novery, LNReader and QuickNovel. Make a backup in that app first; Booktale shows you where. Then tap that app under Import here and choose the file.',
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
    a: 'The one you already have a list on. NovelUpdates suits web novels; AniList, MyAnimeList and MangaBaka light novels; Hardcover books. You can connect more than one.',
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
    q: 'What does “Get Progress from Your Lists” do?',
    a: 'If you also read somewhere else, Booktale catches up to your list there. It never moves your progress backwards.',
    link: null,
    url: null,
  ),
];

// ── For You ────────────────────────────────────────────────────────

const picksFaq = [
  (
    q: 'How does Booktale pick novels?',
    a: 'It looks at what you read and finds more like it. The more you read, the better it gets.',
    link: null,
    url: null,
  ),
  (
    q: 'How do I get better picks?',
    a: 'Choose the genres you like in Your Taste. See a novel you don’t want? Touch and hold it, then tap Not for Me.',
    link: null,
    url: null,
  ),
  (
    q: 'What is AI Picks?',
    a: 'An AI that also picks novels for you. It’s off until you turn it on.',
    link: null,
    url: null,
  ),
  (
    q: 'What does the AI see?',
    a: 'The novels in your library, the ones you’ve opened, how far you read, and Your Taste. It never sees your Hidden Shelf.',
    link: null,
    url: null,
  ),
];

const tasteFaq = [
  (
    q: 'How do I choose genres?',
    a: 'Tap a genre once to like it. Tap it again to avoid it. Tap once more to clear it.',
    link: null,
    url: null,
  ),
  (
    q: 'What does this change?',
    a: 'For You shows more of what you like and leaves out what you avoid. Your library stays the same.',
    link: null,
    url: null,
  ),
  (
    q: 'Why are some kinds of novels off?',
    a: 'Not everyone wants to see them. Turn one on to see it in For You.',
    link: null,
    url: null,
  ),
];

const searchFaq = [
  (
    q: 'Where does Search look?',
    a: 'In your library and on your online sources. To see only your own books, tap All in the search box and pick My Library.',
    link: null,
    url: null,
  ),
  (
    q: 'Does it use the internet?',
    a: 'Online sources need it. My Library doesn’t.',
    link: null,
    url: null,
  ),
  (
    q: 'Why can’t I find my book?',
    a: 'Check the spelling first. Calibre, Kavita and other catalogues have their own search, inside each catalogue. Hidden books don’t show here.',
    link: null,
    url: null,
  ),
];

const downloadsFaq = [
  (
    q: 'How do I download chapters?',
    a: 'Open a novel, tap ⋯, then Download, and pick how many. You can read them later without internet.',
    link: null,
    url: null,
  ),
  (
    q: 'Why is a novel here that I didn’t download?',
    a: 'Chapters you read online are kept too, so you can open them again without internet.',
    link: null,
    url: null,
  ),
  (
    q: 'Where are my own books?',
    a: 'In your Library. This page lists only chapters from novel websites. Books you add yourself are already on this device.',
    link: null,
    url: null,
  ),
  (
    q: 'Why is a download waiting?',
    a: 'It may be waiting for Wi‑Fi. You can change that in Settings › Downloads. If a chapter failed, tap Retry.',
    link: null,
    url: null,
  ),
  (
    q: 'How do I free up space?',
    a: 'Swipe a novel left to delete its downloads. For more than one, tap ⋯, then Select. Your place and notes stay, and you can download the chapters again.',
    link: null,
    url: null,
  ),
];

const statsFaq = [
  (
    q: 'What counts as reading?',
    a: 'Reading and listening both count, for your own books and online novels. Nothing is counted while Incognito is on.',
    link: null,
    url: null,
  ),
  (
    q: 'How does my streak grow?',
    a: 'Reach your daily goal and the day is added to your streak. You can miss 2 days a month and keep it.',
    link: null,
    url: null,
  ),
  (
    q: 'What is Reading Rhythm?',
    a: 'Each square is one day. A stronger color means you read more that day.',
    link: null,
    url: null,
  ),
  (
    q: 'What is Genre Strength?',
    a: 'It shows which genres you stick with. A bigger number means you read past chapter 25 in more of those novels.',
    link: null,
    url: null,
  ),
];

const badgesFaq = [
  (
    q: 'How do I earn a badge?',
    a: 'Just read. Tap a badge to see what it needs.',
    link: null,
    url: null,
  ),
  (
    q: 'Why are some badges gray?',
    a: 'You haven’t earned them yet. They turn to color when you do.',
    link: null,
    url: null,
  ),
  (
    q: 'What are the badges with a question mark?',
    a: 'Secrets. You find out what they are when you earn them.',
    link: null,
    url: null,
  ),
  (
    q: 'Can I lose a badge?',
    a: 'No. Once you earn a badge, you keep it.',
    link: null,
    url: null,
  ),
  (
    q: 'What are Records?',
    a: 'Your best so far, like your biggest reading day and your longest streak. They are at the bottom of the page.',
    link: null,
    url: null,
  ),
];

const notesFaq = [
  (
    q: 'How do I highlight something?',
    a: 'While reading, touch and hold a word, then drag over the rest. Tap Highlight to colour it, or Note to write about it.',
    link: null,
    url: null,
  ),
  (
    q: 'How do I change or delete a note?',
    a: 'Touch and hold it here, then choose Edit Note or Delete. Tap a note to open its chapter.',
    link: null,
    url: null,
  ),
  (
    q: 'Can I save my notes somewhere else?',
    a: 'Yes. Once you have a note, tap ⋯, then Export Notes. It makes a file for apps like Obsidian or Notion.',
    link: null,
    url: null,
  ),
  (
    q: 'Will my notes move to a new device?',
    a: 'Yes, with a backup or Sync. Voice recordings stay on this device.',
    link: null,
    url: null,
  ),
];

const setupFaq = [
  (
    q: 'What is this page for?',
    a: 'It’s where you set up the places your books come from. To read from them, open Browse.',
    link: null,
    url: null,
  ),
  (
    q: 'What is Import Books?',
    a: 'It adds book files already on your device: EPUB, PDF, MOBI, AZW3, FB2 and DjVu. Booktale makes its own copy, so your original file stays where it is.',
    link: null,
    url: null,
  ),
  (
    q: 'What is Cloud Storage?',
    a: 'It adds books you keep in Google Drive, OneDrive or Dropbox. The drive opens and you choose the books. Booktale gets only those, and never changes or deletes your files.',
    link: null,
    url: null,
  ),
  (
    q: 'What is a catalogue?',
    a: 'A server that holds a book collection, often your own. Booktale works with Calibre, Kavita, Komga, BookOrbit and any OPDS address. A server at home may only answer on your home Wi‑Fi.',
    link: null,
    url: null,
  ),
  (
    q: 'What is a novel source?',
    a: 'It lets Booktale read one website, so each website needs its own. Sources come from repositories: lists shared by other people. Booktale doesn’t make, check or host them, so add only lists you trust.',
    link: null,
    url: null,
  ),
  (
    q: 'Does Booktale come with books?',
    a: 'No. You add your own books, or novel sources made by other people.',
    link: null,
    url: null,
  ),
];

const hiddenFaq = [
  (
    q: 'Why is a novel here?',
    a: 'You tapped Not for Me, or hid its author. For You won’t show it any more.',
    link: null,
    url: null,
  ),
  (
    q: 'How do I bring it back?',
    a: 'Tap Show Again next to it.',
    link: null,
    url: null,
  ),
  (
    q: 'Is this my Hidden Shelf?',
    a: 'No. This is only for novels you don’t want in For You. Your Hidden Shelf keeps books from your library private.',
    link: null,
    url: null,
  ),
];

// ── Sources ────────────────────────────────────────────────────────

const addSourceFaq = (
  q: 'Which one do I pick?',
  a: 'To read novels online, pick Novel Websites. To add books you keep online, pick your drive. If you run a book server, like Calibre or Kavita, pick its name.',
  link: null,
  url: null,
);

const cataloguesFaq = [
  (
    q: 'What is a catalogue?',
    a: 'A place that keeps a collection of books, often your own computer. Connect to it, see its books, and download the ones you want.',
    link: null,
    url: null,
  ),
  (
    q: 'What does Search do?',
    a: 'It looks for a Calibre server on your Wi‑Fi for a few seconds, then stops to save battery. If it finds one, tap Connect. If not, choose Calibre and type its address.',
    link: null,
    url: null,
  ),
  (
    q: 'What is OPDS?',
    a: 'A web address that shares a list of books. If your app isn’t here but gives you an OPDS address, choose Other Catalogue.',
    link: null,
    url: null,
  ),
];

/// The ? on the page that connects to one kind of server ([PlaceKind.id]).
List<Faq> connectFaq(String kind) => [
  for (final (q, a) in [
    switch (kind) {
      'calibre' => ('What is Calibre?', 'A free app that keeps your books on your computer. It can share them with your device.'),
      'kavita' => ('What is Kavita?', 'A server for your own books and comics. You run it on your computer or at home.'),
      'komga' => ('What is Komga?', 'A server for your own comics and books. You run it on your computer or at home.'),
      'bookorbit' => ('What is BookOrbit?', 'A server for your own books. You run it on your computer or at home.'),
      _ => ('What is OPDS?', 'A web address that shares a list of books. Many book servers have one.'),
    },
    switch (kind) {
      'kavita' => ('Do I need a password?', 'No. The link signs you in by itself, so don’t share it with anyone.'),
      'bookorbit' => ('Which password do I use?', 'The one for the OPDS account you added, not your BookOrbit password.'),
      _ => ('Do I need a password?', 'Only if your server has one. Booktale asks for it after you tap Connect.'),
    },
    if (kind != 'other')
      (
        'What do the numbers mean?',
        'In 192.168.1.20:${switch (kind) { 'calibre' => 8080, 'kavita' => 5000, 'komga' => 25600, _ => 3000 }}, the first part is your computer. The part after the : is the app on it. Your numbers will be different.',
      ),
    if (kind != 'other' && kind != 'calibre')
      (
        'My address says “localhost”',
        'That only works on the computer itself. Put your computer’s IP address in its place, like 192.168.1.20. On Windows, look in Settings › Network & internet. On a Mac, look in System Settings › Network.',
      ),
    (
      'Why won’t it connect?',
      'Check that the server is turned on. If it’s on your computer, your device needs to be on the same Wi‑Fi.',
    ),
    ('Can Booktale change my books?', 'No. It only shows them and downloads the ones you pick.'),
  ])
    (q: q, a: a, link: null, url: null),
];

const websitesFaq = [
  (
    q: 'What can I do here?',
    a: 'Choose the websites you want to read from. Tap Install, and the website shows up in Browse › Sources.',
    link: null,
    url: null,
  ),
  (
    q: 'Where does this list come from?',
    a: 'From the repositories you added. A repository is a list that other people make and share. Booktale doesn’t make or check them.',
    link: null,
    url: null,
  ),
  (
    q: 'Why does one say “Review”?',
    a: 'It comes from a repository you haven’t trusted yet. Look at it first, then decide if you want to turn it on.',
    link: null,
    url: null,
  ),
  (
    q: 'Can I remove one later?',
    a: 'Yes. The novels you added stay in your library.',
    link: null,
    url: null,
  ),
];

const extensionsFaq = [
  (
    q: 'What is a source?',
    a: 'Somewhere Booktale gets books from: a website you read, or a server or drive where you keep your own. Tap + to add one. Touch and hold a source to pin it to the top.',
    link: null,
    url: null,
  ),
  (
    q: 'What is a catalogue?',
    a: 'A place where you already keep books: a Calibre, Kavita, Komga or BookOrbit server, or any service with an OPDS address. Booktale shows what’s there and downloads the books you pick.',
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
    a: 'From repositories, lists of sources run by the community. Booktale comes with none and doesn’t make, check or host them, or any novels. Add ones you trust in More › Sources › Repositories.',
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
    a: 'A dot beside Sources in Browse means an update is ready. Tap Update All at the top of the list. To have it done for you, turn on Update Automatically under ⋯ in More › Sources › Installed.',
    link: null,
    url: null,
  ),
  (
    q: 'A source stopped working',
    a: 'Update it first. If the site asks for a check or a sign-in, touch and hold it in Browse, choose Source Details, then Open Website, and finish it there. Clearing its cookies on the same page fixes most other problems; if the site moved, change its address.',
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
