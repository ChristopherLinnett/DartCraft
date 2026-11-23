// Where the plugin registers an engine natively, and the refusal of a start anywhere else. It lives
// in a library the package does not export: an app meets it as the typed failure of a start.

import 'package:dart_craft/dart_craft.dart';
import 'package:flutter/foundation.dart';

/// The noun EffectCraft's engine is registered under natively, which a start names to the core.
const String effectsNoun = 'effects';

/// The platforms the plugin registers EffectCraft's engine on: the ones `pubspec.yaml` declares
/// under `flutter: plugin: platforms`, which a test holds this set to.
const Set<TargetPlatform> enginePlatforms = <TargetPlatform>{
  TargetPlatform.android,
  TargetPlatform.iOS,
};

/// Fails with an [UnsupportedException] that names the platform the app runs on, when the plugin
/// registers no engine there.
///
/// Without it such a start would cross to a native side that has no engine of this noun, or to no
/// native side at all, and fail in words that name a noun or a channel and never the platform.
void requireEnginePlatform() {
  final String? refusal = enginePlatformRefusal(
    web: kIsWeb,
    platform: defaultTargetPlatform,
  );
  if (refusal != null) {
    throw UnsupportedException(refusal, message: refusal);
  }
}

/// Why no engine starts on [platform], or in a browser when [web] is set, in a sentence that names
/// it and the platforms an engine does start on; `null` where one does.
///
/// A browser is asked about first: there [platform] is the system the browser runs on, which may
/// well be one of [enginePlatforms], and the plugin has no native side in a browser on any of them.
String? enginePlatformRefusal({
  required bool web,
  required TargetPlatform platform,
}) {
  if (!web && enginePlatforms.contains(platform)) {
    return null;
  }
  final String here = web ? 'the web' : _nameOf(platform);
  final String registered = enginePlatforms.map(_nameOf).join(' and ');
  return 'effects_dart registers no engine on $here: it starts one on '
      '$registered';
}

/// [platform] as its maker writes its name. The switch names every platform, so one Flutter adds
/// later does not compile here until it has a name.
String _nameOf(TargetPlatform platform) => switch (platform) {
  TargetPlatform.android => 'Android',
  TargetPlatform.fuchsia => 'Fuchsia',
  TargetPlatform.iOS => 'iOS',
  TargetPlatform.linux => 'Linux',
  TargetPlatform.macOS => 'macOS',
  TargetPlatform.windows => 'Windows',
};
