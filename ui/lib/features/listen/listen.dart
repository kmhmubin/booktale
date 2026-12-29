import 'dart:async';

import '../../l10n/l10n.dart';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/tts.dart';
import 'cloud_voices.dart' show cloudVoiceName;
import '../../src/rust/api/sources.dart' show sourcesList;
import 'local_voice_page.dart';

/// Read-aloud for the whole app (Phase 3): Rust queues the text, the Android service speaks it. Screens watch
/// [listening]; it polls while a book is being read aloud.
final listening = Listening();

class Listening extends ChangeNotifier {
  static const channel = MethodChannel('booktale/tts');

  BookItem? book;
  ListenState? state;
  bool playing = false;
  double speed = 1;
  String voice = '';

  /// Sleep timer: time left, or at the end of the chapter.
  Duration? sleepLeft;
  bool sleepAtChapterEnd = false;

  /// The next chapter starts in this long (Figma 3.41b).
  Duration? countdown;
  Timer? _poll;

  /// Bumped by every play/pause command: a state poll that was already on its way reports the service from before
  /// it, so its `playing` is dropped (it flipped the button back and made the next tap send the wrong command).
  int _cmd = 0;

  bool get active => book != null;

  /// Read [book] aloud from [chapterId], paragraph [block]. False where there is no read-aloud service.
  Future<bool> start(BookItem book, int chapterId, int block) async {
    final s = await listenSettings();
    await ttsStart(bookId: book.id, chapterId: chapterId, block: block);
    try {
      await channel.invokeMethod<void>('start', {
        'speed': s.speed,
        'pitch': s.pitch,
        'voice': s.voice,
        'book': book.title,
        'id': book.id, // whose Statistics the time counts for
        'cover': ?book.coverPath,
        'lang': await bookLang(book.id, book.sourceId),
      });
    } on Object {
      ttsEnd();
      return false;
    }
    this.book = book;
    speed = s.speed;
    voice = s.voice;
    playing = true;
    sleepLeft = null;
    sleepAtChapterEnd = false;
    _poll ??= Timer.periodic(const Duration(milliseconds: 300), (_) => _refresh());
    notifyListeners();
    return true;
  }

  Future<void> stop() async {
    _poll?.cancel();
    _poll = null;
    await channel.invokeMethod<void>('stop').catchError((_) {});
    ttsEnd();
    book = null;
    state = null;
    playing = false;
    notifyListeners();
  }

  void playPause() {
    _cmd++;
    channel.invokeMethod<void>(playing ? 'pause' : 'play');
    playing = !playing;
    notifyListeners();
  }

  /// Stop Here (3.41b): stay paused at the top of the next chapter.
  void stopHere() {
    _cmd++;
    channel.invokeMethod<void>('pause');
    countdown = null;
    playing = false;
    notifyListeners();
  }

  Future<void> setKeepPlaying(bool on) async {
    final s = await listenSettings();
    await setListenSettings(
      settings: s.copyWith(keepPlaying: on),
    );
    notifyListeners();
  }

  /// ±15 s (Figma 3.38).
  void seek(double seconds) {
    ttsSeek(seconds: seconds * speed);
    channel.invokeMethod<void>('restart');
  }

  Future<void> playChapter(int chapterId) async {
    await ttsPlayChapter(chapterId: chapterId);
    await channel.invokeMethod<void>('restart');
  }

  /// The text changed (Find & Replace): queue it again from the paragraph being read.
  Future<void> reload() async {
    final (b, s) = (book, state);
    if (b == null || s == null) return;
    await ttsStart(bookId: b.id, chapterId: s.chapterId, block: s.block);
    await channel.invokeMethod<void>('restart');
  }

  Future<void> setSpeed(double x) async {
    speed = x;
    notifyListeners();
    await channel.invokeMethod<void>('speed', x);
    final s = await listenSettings();
    await setListenSettings(settings: s.copyWith(speed: x));
  }

  /// Higher or lower than the voice was made; the player changes it, so it works for every voice.
  Future<void> setPitch(double x) async {
    await channel.invokeMethod<void>('pitch', x);
    final s = await listenSettings();
    await setListenSettings(settings: s.copyWith(pitch: x));
  }

  Future<void> setVoice(String name) async {
    voice = name;
    notifyListeners();
    await channel.invokeMethod<void>('voice', name);
    final s = await listenSettings();
    await setListenSettings(settings: s.copyWith(voice: name));
  }

  /// Minutes; -1 = at the end of the chapter; 0 = off.
  void sleep(int minutes) {
    channel.invokeMethod<void>('sleep', minutes);
    sleepLeft = minutes > 0 ? Duration(minutes: minutes) : null;
    sleepAtChapterEnd = minutes == -1;
    notifyListeners();
  }

  /// Installed device voices, by language tag then name. Kept for [voiceName].
  Future<List<Voice>> voices() async {
    final list = await channel.invokeListMethod<Map<Object?, Object?>>('voices').catchError((_) => null) ?? [];
    return known = [
      for (final v in list)
        (
          name: v['name'] as String,
          lang: v['lang'] as String,
          language: '${v['language'] ?? v['lang']}',
          network: v['network'] == true,
        ),
    ];
  }

  /// The voices from the last [voices] call.
  List<Voice> known = const [];

  /// Seconds of work per second of speech for a downloaded voice (LocalVoice.kt measure); '' if it failed.
  Future<String> localSpeed(String model) async =>
      (await channel.invokeMethod<String>('localSpeed', model).catchError((_) => null)) ?? '';

  /// Say a line in [name]'s voice (Voice page ▷). Doesn't touch what's being read aloud.
  Future<void> preview(String name) => channel.invokeMethod<void>('preview', name).catchError((_) {});

  Future<void> _refresh() async {
    final cmd = _cmd;
    final m = await channel.invokeMapMethod<String, Object?>('state').catchError((_) => null);
    if (!active) return;
    // The service stops itself at the end of the book (or when Keep Playing is off).
    if (m == null || m['finished'] == true) return stop();
    if (cmd == _cmd) playing = m['playing'] == true;
    speed = (m['speed'] as num?)?.toDouble() ?? speed;
    final ms = m['sleep_ms'] as int?;
    sleepLeft = ms == null ? null : Duration(milliseconds: ms);
    sleepAtChapterEnd = m['sleep_chapter'] == true;
    final cd = m['countdown_ms'] as int?;
    countdown = cd == null ? null : Duration(milliseconds: cd);
    state = ttsState() ?? state;
    notifyListeners();
  }
}

extension ListenSettingsCopy on ListenSettings {
  ListenSettings copyWith({double? speed, double? pitch, String? voice, bool? keepPlaying, bool? readTitles}) =>
      ListenSettings(
    speed: speed ?? this.speed,
    pitch: pitch ?? this.pitch,
    voice: voice ?? this.voice,
    keepPlaying: keepPlaying ?? this.keepPlaying,
    readTitles: readTitles ?? this.readTitles,
  );
}

/// "3:40"
String clock(double seconds) {
  final s = seconds.round().clamp(0, 359999);
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// "1.2×"
String speedLabel(double x) => '${x == x.roundToDouble() ? x.toInt() : x}×';

/// A device voice: engine name, language tag ("en-US"), language name from the phone ("English").
typedef Voice = ({String name, String lang, String language, bool network});

/// "English (US) · On device".
String voiceDetail(Voice v) {
  final region = v.lang.contains('-') ? v.lang.split('-').last.toUpperCase() : '';
  final place = region.isEmpty || region.length > 3 ? '' : ' (${region == 'GB' ? 'UK' : region})';
  return '${v.language}$place · ${v.network ? l10n.online : l10n.onDevice}';
}

/// Names for Google's voices, which come only as codes ("en-us-x-tpf-local"). Other engines' voices are numbered
/// within their language and region: "Voice 2". Before the list is known, the code ("Tpf").
// ponytail: Google codes only (the engine on most phones); add other engines' codes when people report them.
const _googleNames = {
  'en-us': {
    'sfg': 'Sofia',
    'iob': 'Iris',
    'iog': 'Grace',
    'iol': 'Leo',
    'iom': 'Miles',
    'tpc': 'Clara',
    'tpd': 'Daniel',
    'tpf': 'Fiona',
  },
  'en-gb': {
    'gba': 'Amelia',
    'gbb': 'Ben',
    'gbc': 'Chloe',
    'gbd': 'David',
    'gbg': 'Georgia',
    'rjs': 'Rupert',
    'fis': 'Fiona',
  },
  'en-au': {'aua': 'Ava', 'aub': 'Bruce', 'auc': 'Charlotte', 'aud': 'Dylan', 'afh': 'Holly'},
  'en-in': {'ena': 'Asha', 'end': 'Dev', 'ene': 'Esha', 'ahp': 'Priya', 'cxx': 'Kavya'},
};

String voiceName(String name, [List<Voice>? all]) {
  if (name.isEmpty) return l10n.systemVoice;
  if (localModelOf(name) case final m?) {
    return ttsLocalVoices(model: m.id).where((v) => v.id == name).firstOrNull?.name ?? m.name;
  }
  if (ttsIsCloud(voice: name)) return cloudVoiceName(name) ?? name.split(':').last;
  final parts = name.split('-');
  final code = parts.length >= 4 && parts[2] == 'x' ? parts[3] : name;
  if (parts.length >= 4) {
    if (_googleNames['${parts[0]}-${parts[1]}']?[code] case final n?) return n;
  }
  final list = all ?? listening.known;
  final me = list.where((v) => v.name == name).firstOrNull;
  if (me != null)
    return 'Voice ${list.where((v) => v.lang == me.lang && v.network == me.network).toList().indexOf(me) + 1}';
  return code.isEmpty ? name : code[0].toUpperCase() + code.substring(1);
}

/// A book's language ("en"): its own (Novel Settings › Language), else its source's; books from files count as English.
Future<String> bookLang(int bookId, String? sourceId) async {
  final own = appPref(key: 'lang.$bookId');
  if (own != null && own.isNotEmpty) return own;
  if (sourceId == null) return 'en';
  final l = (await sourcesList()).where((s) => s.id == sourceId).firstOrNull?.lang.split('-').first;
  return l == null || l.isEmpty ? 'en' : l;
}

/// The voices to offer first for a book in [lang] ("en", "id"): its language's, or English when the phone has none.
List<Voice> voicesFor(String lang, List<Voice> all) {
  final on = [
    for (final v in all)
      if (!v.network) v,
  ];
  final mine = on.where((v) => v.lang.split('-').first == lang).toList();
  return mine.isNotEmpty ? mine : on.where((v) => v.lang.startsWith('en')).toList();
}
