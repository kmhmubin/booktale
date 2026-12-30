import 'dart:convert';

import '../../src/rust/api/library.dart';
import '../../src/rust/api/tts.dart';
import '../more/settings_extras.dart' show aiKey, aiProviders;
import 'listen.dart';

/// Online voices (spec §9.3): official speech services under the reader's own key. Audio is cached on the phone;
/// a sentence the service can't deliver is read by the device voice and the service rests a minute.
/// Gemini shares its key with the AI features (Settings › AI), so readers who set up AI get these voices with no setup.

const cloudServices = [
  ('gemini', 'Gemini', 'Google’s natural voices · paid, with a small free limit'),
  ('eleven', 'ElevenLabs', 'The most natural narration · paid, with a small free limit'),
];

/// Online voice keys live with the AI keys (Settings › AI).
bool hasCloudKey(String service) => aiProviders().containsKey(service);

/// Saved key for [service]; null when none or sealed on another phone.
Future<String?> cloudKey(String service) => aiKey(service);

/// Voice keys used to have their own store (`voice.keys`); move them there once. Values are already sealed.
Future<void> migrateVoiceKeys() async {
  final old = appPref(key: 'voice.keys');
  if (old == null || old.isEmpty) return;
  final voice = (jsonDecode(old) as Map).cast<String, String>()..remove('azure')..remove('google');
  // ponytail: a Gemini key saved in both places keeps the AI one (they were shared before; usually the same key).
  final all = {...voice, ...aiProviders()};
  await setAppPref(key: 'ai.providers', value: jsonEncode(all));
  await setAppPref(key: 'voice.keys', value: '');
}

/// Azure Speech and Google Cloud were removed (Dec 2026): their saved keys go, and a reader who used one of their
/// voices is moved back to the phone voice. Run once at start-up.
Future<void> dropRemovedServices() async {
  await migrateVoiceKeys();
  final s = await listenSettings();
  if (s.voice.startsWith('azure:') || s.voice.startsWith('google:')) {
    await setListenSettings(settings: s.copyWith(voice: ''));
  }
}

/// Display name of a chosen cloud voice (ids like ElevenLabs' are opaque), saved when it is picked.
String? cloudVoiceName(String id) {
  final saved = appPref(key: 'voice.cloud.name') ?? '';
  return saved.startsWith('$id\t') ? saved.substring(id.length + 1) : null;
}
