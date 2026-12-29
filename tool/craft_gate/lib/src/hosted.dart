import 'host.dart';

/// The setting that names a stand-in of pub.dev for the gate's questions to
/// it, and for pana. It is the gate's own and never pub's `PUB_HOSTED_URL`,
/// which moves every `pub get` of a run, and so fails the lock file's
/// resolution, whose packages the lock records as pub.dev's.
const hostedUrlSetting = 'CRAFT_GATE_PUB_HOSTED_URL';

/// The address of pub.dev, the hosted repository a run asks when it names no
/// stand-in.
const _pubDev = 'https://pub.dev';

/// The stand-in of pub.dev that [environment] names in [hostedUrlSetting], or
/// null when it names none: the setting absent, or set to nothing.
String? hostedStandIn(Map<String, String> environment) {
  final named = environment[hostedUrlSetting]?.trim();
  return named == null || named.isEmpty ? null : named;
}

/// Whether the hosted repository of a run in [environment], pub.dev or the
/// stand-in [hostedStandIn] names, holds [version] of [package] for pub to
/// take.
///
/// The question is the one pub asks of any hosted repository, its listing of
/// a package's versions (the hosted repository specification's
/// `/api/packages/<package>`), so a stand-in only has to speak what pub
/// speaks. A package the repository does not know is a 404 and not held, and
/// so is a version it lists as retracted, which pub takes in no new
/// resolution; any other answer than a listing is [HostUnanswered], never a
/// guess either way.
Future<bool> hostedHolds(
  String package,
  String version, {
  required Map<String, String> environment,
}) async {
  final standIn = hostedStandIn(environment);
  final base = standIn ?? _pubDev;
  final url = askableAddress(
    '${base.replaceFirst(RegExp(r'/+$'), '')}/api/packages/$package',
  );
  if (url == null) {
    throw HostUnanswered(
      base,
      'is no http or https address to ask, and $hostedUrlSetting names it',
    );
  }
  final answer = await askJson(
    url,
    what: 'listing of versions',
    accept: 'application/vnd.pub.v2+json',
  );
  if (answer == null) return false;
  final listing = answer.json;
  final Object? versions = listing is Map ? listing['versions'] : null;
  if (versions is! List) {
    throw HostUnanswered('$url', 'answered no listing of versions');
  }
  return versions.any(
    (each) =>
        each is Map && each['version'] == version && each['retracted'] != true,
  );
}
