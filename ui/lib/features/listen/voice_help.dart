import '../../theme/faq.dart';

// Help for the Voice page and each online voice service. Prices and free amounts were checked in December 2026;
// services change them, so answers point to the service's own page for the current figures.

/// A chapter of a web novel is roughly 15,000–20,000 characters; the free amounts below are worked out from that.
const voiceFaq = <Faq>[
  (
    q: 'What are the kinds of voices?',
    a:
        'Device voices are built into your device: free, offline, private. Device Online voices are Google’s clearer '
        'versions of them: free, but they need internet. Supertonic and Kokoro are natural voices you download once and '
        'then use offline. Gemini and ElevenLabs are online services with the most natural voices; they need a key of '
        'your own.',
    link: null,
    url: null,
  ),
  (
    q: 'Which voice should I pick?',
    a:
        'Free and private: Supertonic, which sounds natural and keeps up on most devices, or Device voices on the slowest ones. Clearer at no cost: '
        'Device Online voices. Natural narration, paid: Gemini (cheaper) or ElevenLabs (the best). You can switch any time; your place stays the same.',
    link: null,
    url: null,
  ),
  (
    q: 'How much can I listen to for free?',
    a:
        'Device voices, Device Online voices, Supertonic and Kokoro: as much as you like. Gemini’s free tier allows about 10 sentences a '
        'day. ElevenLabs’ free plan (10,000 credits) covers about half a chapter a month. Chapters '
        'you play again cost nothing.',
    link: null,
    url: null,
  ),
  (
    q: 'Can I be charged money?',
    a:
        'Booktale never charges you. Gemini’s free key and ElevenLabs’ free plan just stop at their limit. You only pay '
        'if you turn on billing with Google or upgrade ElevenLabs yourself.',
    link: null,
    url: null,
  ),
  (
    q: 'What happens offline, or when the free characters run out?',
    a:
        'Listening carries on. Any sentence an online voice can’t deliver is read by your device’s own voice, and '
        'Booktale tries the online voice again a minute later. Nothing stops mid-chapter.',
    link: null,
    url: null,
  ),
  (
    q: 'What is sent, and is my key safe?',
    a:
        'Device voices, Supertonic and Kokoro send nothing. Online voices get only the sentences being read aloud. Your key is '
        'locked by your device’s secure storage and is only ever sent to its service. Backups don’t carry it: on a '
        'new device, enter it again.',
    link: null,
    url: null,
  ),
  (
    q: 'Does listening again or changing speed cost more?',
    a:
        'No. Online audio is kept on your device (up to about 300 MB, oldest first out), so a chapter you play again '
        'doesn’t use characters. Speed is changed on the device, so any speed costs the same.',
    link: null,
    url: null,
  ),
  (
    q: 'Why aren’t Microsoft Edge’s free voices here?',
    a:
        'Edge’s read-aloud voices were never meant for other apps, and in October 2026 Microsoft locked them to the '
        'Edge browser. Supertonic, Kokoro and Gemini give natural voices instead.',
    link: null,
    url: null,
  ),
  (
    q: 'My language isn’t in the list.',
    a:
        'Under Device, pick it with Language at the top. If your device has no voice for it, add one in your '
        'device’s Settings › Text-to-speech. Supertonic speaks 31 languages; Kokoro speaks English only. Gemini and ElevenLabs voices speak many languages.',
    link: null,
    url: null,
  ),
];

const supertonicFaq = <Faq>[
  (
    q: 'What is Supertonic?',
    a:
        'A voice model by Supertone, made to run on phones. After one download it’s free, works offline and nothing '
        'you read leaves the device. The speech is AI-generated.',
    link: 'Supertonic on Hugging Face',
    url: 'https://huggingface.co/Supertone/supertonic-3',
  ),
  (
    q: 'What does Quality change?',
    a:
        'Best sounds the most natural but takes the longest to make. Fast keeps slower devices from pausing between '
        'sentences, and can slur a short word now and then. Automatic uses the best quality your device can keep up '
        'with at your reading speed.',
    link: null,
    url: null,
  ),
  (
    q: 'Which languages does it speak?',
    a:
        'English, Spanish, Portuguese, French, German, Italian, Dutch, Russian, Ukrainian, Polish, Turkish, Arabic, '
        'Hindi, Indonesian, Vietnamese, Japanese, Korean and 14 more European languages. Books in other languages, '
        'such as Chinese, are read by your device’s own voice.',
    link: null,
    url: null,
  ),
  (
    q: 'Are there rules for using it?',
    a:
        'Yes. Its licence, OpenRAIL-M, forbids harmful uses: deceiving or harassing people, for example, or passing the '
        'speech off as a real recording. The full text is in More › About › Licenses.',
    link: 'Read the licence',
    url: 'https://huggingface.co/Supertone/supertonic-3/blob/main/LICENSE',
  ),
];

const kokoroFaq = <Faq>[
  (
    q: 'What is Kokoro?',
    a:
        'An open-source voice model (Apache 2.0) that sounds close to a human narrator. Booktale runs it on your device '
        'with sherpa-onnx, so after the download it’s free, works offline and nothing you read leaves the device.',
    link: 'Kokoro on Hugging Face',
    url: 'https://huggingface.co/hexgrad/Kokoro-82M',
  ),
  (
    q: 'Why does it pause between sentences?',
    a:
        'Kokoro makes speech with your device’s processor, and on many devices that takes longer than reading it '
        'aloud. Booktale times it after the download and tells you. Supertonic is several times faster.',
    link: null,
    url: null,
  ),
  (
    q: 'How big is it?',
    a:
        'The download is about 350 MB and takes about 375 MB on the device. You can remove it from this page at any '
        'time.',
    link: null,
    url: null,
  ),
  (q: 'Which languages does it speak?', a: 'English, with American and British voices.', link: null, url: null),
];

/// Setup steps and questions for one online voice service.
typedef ServiceHelp = ({List<SetupStep> steps, List<Faq> faq});

final serviceHelp = <String, ServiceHelp>{
  'gemini': (
    steps: [
      step(
        'Open Google AI Studio',
        'Sign in with any Google account. No card and no billing are needed.',
        link: 'Open AI Studio',
        url: 'https://aistudio.google.com/apikey',
      ),
      step('Tap Create API key', 'Pick a project, or let it make one for you.'),
      step('Copy the key', 'It starts with “AIza”.'),
      step(
        'Paste it below',
        'Paste the key and tap Check and Save. The same key also works for Recap, Characters and AI Picks. Keys live in Settings › AI.',
      ),
    ],
    faq: [
      faq(
        'How much is free?',
        'Very little: in December 2026 Google’s free tier allowed 10 requests a day, and Booktale asks for one '
            'sentence at a time, so about 10 sentences. Enough to hear the voices; for listening, turn on billing in AI '
            'Studio (roughly \$1 an hour). See your limits under Rate limits in AI Studio. When the limit is reached, '
            'your device’s voice reads on.',
        link: 'Your rate limits',
        url: 'https://aistudio.google.com/rate-limit',
      ),
      faq(
        'Is what I read private?',
        'On the free tier, Google may use the text and audio to improve its products. If that matters for a book, '
            'use Device voices or Supertonic, or turn on billing in AI Studio: paid use isn’t used that way.',
        link: 'Gemini API terms',
        url: 'https://aistudio.google.com/docs/terms',
      ),
      faq(
        'I’m in the EU, UK or Switzerland.',
        'Google’s terms allow only paid use of the Gemini API in apps there, so turn on billing in AI Studio. Speech '
            'costs roughly \$1 an hour of listening; check Google’s page for current prices.',
        link: 'Gemini pricing',
        url: 'https://aistudio.google.com/docs/pricing',
      ),
      faq(
        'What about languages?',
        'Every Gemini voice speaks over 100 languages and follows the text, so the same voice can read any book.',
      ),
      faq(
        'It says the key was refused.',
        'Check it was copied whole (it starts with “AIza”), or make a new one in AI Studio.',
      ),
    ],
  ),
  'eleven': (
    steps: [
      step(
        'Sign up at ElevenLabs',
        'The free plan needs no card.',
        link: 'elevenlabs.io',
        url: 'https://elevenlabs.io/app/sign-up',
      ),
      step(
        'Open API Keys',
        'Tap your profile at the bottom left, then API Keys.',
        link: 'Open API Keys',
        url: 'https://elevenlabs.io/app/settings/api-keys',
      ),
      step(
        'Create a key',
        'Tap Create Key and name it “Booktale”. Under permissions, allow Text to Speech and Voices (read); leave the '
            'rest off. You can also set a credit limit for the key.',
      ),
      step('Copy it now', 'ElevenLabs shows the key only once. If you lose it, delete it and make another.'),
      step('Paste it below', 'Paste the key and tap Check and Save. Your voices appear when it works.'),
    ],
    faq: [
      faq(
        'How much is free?',
        '10,000 credits a month. Booktale uses the Multilingual v2 voice model, one credit per character, so that is '
            'about 10 minutes, half a chapter. Enough to try it; listening to whole novels needs a paid plan.',
        link: 'ElevenLabs pricing',
        url: 'https://elevenlabs.io/pricing',
      ),
      faq(
        'It says the key was refused.',
        'The key needs both Text to Speech and Voices (read) permissions. Edit it on the API Keys page, or make a new '
            'one.',
      ),
      faq(
        'Which voices show up?',
        'The voices in your ElevenLabs account. Add more from their Voice Library on the website and they appear here.',
      ),
      faq(
        'What about languages?',
        'ElevenLabs voices speak many languages and follow the text, so the same voice can read any book.',
      ),
      faq(
        'It stopped in the middle of a chapter.',
        'Your credits ran out. Your device voice reads on, and ElevenLabs comes back when credits renew or you upgrade.',
      ),
    ],
  ),
};
