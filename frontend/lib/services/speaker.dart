import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'profile_store.dart';

/// The interviewer's voice: the free text-to-speech built into the browser (web) or the
/// phone (Android). No internet service, no cost.
///
/// Urdu interviews (Day 27): an Urdu voice reads the Urdu script (Microsoft Edge and Google's
/// Android voice engine have one; on phones whose own engine has none, the app switches to
/// Google's). Chrome on a computer has none, so a Hindi voice reads the same sentence written
/// in Devanagari: spoken Urdu and Hindi sound the same. With neither, nothing is spoken and
/// the subtitles stay on screen long enough to read (and the phone offers to download the
/// Urdu voice: [openVoiceSettings]).
class Speaker {
  Speaker({String? language}) : language = language ?? profileStore.setting('language');

  /// The interview language: 'en' or 'ur'.
  final String language;

  final _tts = FlutterTts();
  Future<void>? _ready;
  String? voiceName;

  /// The voice actually used: 'en', 'ur', 'hi' (Urdu read by a Hindi voice) or 'none'.
  String voiceLanguage = 'en';

  Completer<void>? _done; // completes when the current sentence ends, is stopped or fails

  void _finished() {
    final d = _done;
    _done = null;
    if (d != null && !d.isCompleted) d.complete();
  }

  // Voice names that are clearly female / male (browser and phone voices don't say so directly)
  static const _female = [
    'female', 'zira', 'aria', 'jenny', 'samantha', 'susan', 'hazel', 'karen', 'moira', 'tessa', //
    'fiona', 'victoria', 'libby', 'sonia', 'emma', 'ava', 'michelle', 'heera', 'neerja', 'google us english', //
    'uzma', 'gul', 'swara', 'kalpana', 'google हिन्दी', 'lekha',
  ];
  static const _male = [
    'male', 'david', 'mark', 'guy', 'george', 'ryan', 'daniel', 'alex', 'fred', 'christopher', //
    'eric', 'roger', 'steffan', 'thomas', 'andrew', 'brian', 'ravi', 'prabhat', 'asad', 'salman', 'madhur', //
    'hemant',
  ];

  static bool _isMale(String name) {
    final n = name.toLowerCase();
    if (n.contains('female')) return false;
    return _male.any(n.contains);
  }

  static bool _isFemale(String name) => _female.any(name.toLowerCase().contains) && !_isMale(name);

  /// Speed for the "speech rate" setting ("normal" is 1.0 in browsers but 0.5 on Android).
  static double rateFor(String speed) {
    final base = kIsWeb ? 0.95 : 0.5;
    return switch (speed) {
      'slow' => base * 0.82,
      'fast' => base * 1.18,
      _ => base,
    };
  }

  /// The best voice for [prefix] ('en', 'ur', 'hi'): the chosen voice type (female/male) first,
  /// then clarity (Edge "Natural" voices, then Chrome's "Google" voices).
  static Map? bestVoice(List<Map> voices, String prefix, {required bool wantMale}) {
    final fit = voices.where((v) => '${v['locale']}'.toLowerCase().startsWith(prefix)).toList();
    int rank(Map v) {
      final n = '${v['name']}'.toLowerCase();
      final fits = wantMale ? _isMale(n) : _isFemale(n);
      final quality = n.contains('natural')
          ? 0
          : n.contains('google') && n.contains('us')
          ? 1
          : n.contains('google')
          ? 2
          : '${v['locale']}'.toLowerCase() == 'en-us'
          ? 3
          : 4;
      return (fits ? 0 : 10) + quality;
    }

    fit.sort((a, b) => rank(a).compareTo(rank(b)));
    return fit.isEmpty ? null : fit.first;
  }

  /// Picks the voice once; returns [voiceLanguage].
  Future<String> ready() async {
    await (_ready ??= _init());
    return voiceLanguage;
  }

  Future<void> _init() async {
    final wantMale = profileStore.setting('voice') == 'male';
    // We track the end ourselves: in Chrome a STOPPED sentence never reports "completed",
    // so waiting for speak() alone could hang forever (the End button bug).
    await _tts.awaitSpeakCompletion(false);
    _tts.setCompletionHandler(_finished);
    _tts.setCancelHandler(_finished);
    _tts.setErrorHandler((_) => _finished());
    final order = language == 'ur' ? ['ur', 'hi'] : ['en'];
    var voices = await _loadVoices(order);
    if (!kIsWeb && language == 'ur') voices = await _urduEngine(voices, order);
    // (after a possible engine switch: a new engine starts with its own default speed)
    await _tts.setSpeechRate(rateFor(profileStore.setting('speech_rate')));
    await _tts.setPitch(1.0);
    for (final prefix in order) {
      final v = bestVoice(voices, prefix, wantMale: wantMale);
      if (v == null) continue;
      voiceLanguage = prefix;
      voiceName = '${v['name']}';
      try {
        await _tts.setLanguage('${v['locale']}');
        await _tts.setVoice({'name': '${v['name']}', 'locale': '${v['locale']}'});
      } catch (_) {}
      return;
    }
    if (language == 'ur') {
      voiceLanguage = 'none'; // no Urdu or Hindi voice: subtitles only
    } else {
      await _tts.setLanguage('en-US'); // no voice list (some browsers): the default English voice
    }
  }

  static const googleEngine = 'com.google.android.tts';

  /// Android: many phones (e.g. Samsung) use their own voice engine, which has no Urdu voice.
  /// Google's engine ("Speech Services by Google", on almost every Android phone) has Urdu
  /// (Pakistan). If the phone's engine has no Urdu voice, switch this speaker to Google's
  /// engine when it has a better one; otherwise keep the phone's engine.
  Future<List<Map>> _urduEngine(List<Map> voices, List<String> order) async {
    bool has(List<Map> vs, String p) => vs.any((v) => '${v['locale']}'.toLowerCase().startsWith(p));
    if (has(voices, 'ur')) return voices;
    try {
      final engines = ((await _tts.getEngines) as List?)?.map((e) => '$e').toList() ?? [];
      final current = '${await _tts.getDefaultEngine}';
      if (!engines.contains(googleEngine) || current == googleEngine) return voices;
      await _tts.setEngine(googleEngine);
      final google = await _loadVoices(order);
      if (has(google, 'ur') || (has(google, 'hi') && !has(voices, 'hi'))) return google;
      await _tts.setEngine(current); // Google is no better here: back to the phone's engine
    } catch (_) {}
    return voices;
  }

  /// Android: open the screen where the phone downloads voices (Google's "Install voice data",
  /// or the text-to-speech settings). Returns false where that is not possible (web).
  static Future<bool> openVoiceSettings() async {
    if (kIsWeb) return false;
    try {
      return await const MethodChannel('careerpilot/tts').invokeMethod<bool>('openVoiceSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// A phone voice that can speak now: installed on the phone, or an online voice.
  /// (Android lists voices that are not downloaded yet; those stay silent.)
  static bool usable(Map v) {
    final features = '${v['features'] ?? ''}';
    return !features.contains('notInstalled') || '${v['network_required']}' == '1';
  }

  /// The browser's / phone's voice list. Chrome fills it a moment AFTER the page opens, so right
  /// after a fresh page load it is still empty (that was the "this browser has no Urdu voice" note
  /// that went away after a refresh). So ask again every 250 ms for up to 3 s until it arrives,
  /// and once more shortly after if the language we need isn't in it yet (Edge adds its online
  /// "Natural" voices a little later).
  Future<List<Map>> _loadVoices(List<String> prefixes) async {
    Future<List<Map>> fetch() async {
      try {
        final all = ((await _tts.getVoices) as List?)?.cast<Map>() ?? [];
        return all.where(usable).toList();
      } catch (_) {
        return []; // keep the default voice
      }
    }

    bool hasWanted(List<Map> vs) => vs.any((v) => prefixes.any('${v['locale']}'.toLowerCase().startsWith));

    var voices = await fetch();
    for (var i = 0; voices.isEmpty && i < 12; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      voices = await fetch();
    }
    if (!hasWanted(voices)) {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      final again = await fetch();
      if (again.length > voices.length) voices = again;
    }
    return voices;
  }

  /// Say one interviewer line. Urdu lines come as [text] (Urdu script) + [hindi] (the same
  /// sentence in Devanagari, read by a Hindi voice when there is no Urdu one).
  Future<void> sayLine(String text, {String? hindi}) async {
    final mode = await ready();
    return say(mode == 'hi' && hindi != null && hindi.isNotEmpty ? hindi : text);
  }

  /// Say [text]; the Future completes when it has been spoken, stopped or failed, and at
  /// the latest after a safety limit based on its length (so nothing can wait forever).
  Future<void> say(String text) async {
    await ready();
    _finished(); // an earlier sentence still waiting: release it
    await _tts.stop();
    final done = _done = Completer<void>();
    final words = text.split(RegExp(r'\s+')).length;
    if (voiceLanguage == 'none') {
      // nothing can speak it: leave time to read the subtitles (~200 words a minute + 2 s)
      await Future.any([done.future, Future<void>.delayed(Duration(milliseconds: 2000 + words * 300))]);
      if (identical(_done, done)) _done = null;
      return;
    }
    final limit = Duration(milliseconds: 4000 + words * 600); // ~100 words a minute + 4 s
    try {
      await _tts.speak(text);
    } catch (_) {
      _finished();
    }
    await done.future.timeout(limit, onTimeout: () {});
    if (identical(_done, done)) _done = null;
  }

  Future<void> stop() async {
    _finished();
    await _tts.stop();
  }
}
