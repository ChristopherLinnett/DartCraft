import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// The setting that names a stand-in of pub.dev for the gate's questions to
/// it, and for pana. It is the gate's own and never pub's `PUB_HOSTED_URL`,
/// which moves every `pub get` of a run, and so fails the lock file's
/// resolution, whose packages the lock records as pub.dev's.
const hostedUrlSetting = 'CRAFT_GATE_PUB_HOSTED_URL';

/// The address of pub.dev, the hosted repository a run asks when it names no
/// stand-in.
const _pubDev = 'https://pub.dev';

/// How long the hosted repository may take to answer one question.
const _hostedDeadline = Duration(seconds: 30);

/// The stand-in of pub.dev that [environment] names in [hostedUrlSetting], or
/// null when it names none: the setting absent, or set to nothing.
String? hostedStandIn(Map<String, String> environment) {
  final named = environment[hostedUrlSetting]?.trim();
  return named == null || named.isEmpty ? null : named;
}

/// The hosted repository could not say whether it holds a version.
final class HostedUnanswered implements Exception {
  /// The question failed for [problem], worded to follow the repository's
  /// address.
  HostedUnanswered(this.url, this.problem);

  /// The address that was asked.
  final String url;

  /// Why no answer came.
  final String problem;

  @override
  String toString() => '$url $problem';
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
/// resolution; any other answer than a listing is [HostedUnanswered], never a
/// guess either way.
Future<bool> hostedHolds(
  String package,
  String version, {
  required Map<String, String> environment,
}) async {
  final standIn = hostedStandIn(environment);
  final base = standIn ?? _pubDev;
  final url = Uri.tryParse(
    '${base.replaceFirst(RegExp(r'/+$'), '')}/api/packages/$package',
  );
  if (url == null ||
      !(url.isScheme('http') || url.isScheme('https')) ||
      url.host.isEmpty ||
      url.port > 65535) {
    throw HostedUnanswered(
      base,
      'is no http or https address to ask, and $hostedUrlSetting names it',
    );
  }
  final client = HttpClient()..connectionTimeout = _hostedDeadline;
  try {
    final request = await client.getUrl(url).timeout(_hostedDeadline);
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/vnd.pub.v2+json',
    );
    final response = await request.close().timeout(_hostedDeadline);
    final body = await utf8.decodeStream(response).timeout(_hostedDeadline);
    if (response.statusCode == HttpStatus.notFound) return false;
    if (response.statusCode != HttpStatus.ok) {
      throw HostedUnanswered(
        '$url',
        'answered ${response.statusCode}, not a listing of versions',
      );
    }
    final Object? listing = jsonDecode(body);
    final Object? versions = listing is Map ? listing['versions'] : null;
    if (versions is! List) {
      throw HostedUnanswered('$url', 'answered no listing of versions');
    }
    return versions.any(
      (each) =>
          each is Map &&
          each['version'] == version &&
          each['retracted'] != true,
    );
  } on FormatException {
    // Bytes that are no text, or a text that is no JSON.
    throw HostedUnanswered('$url', 'answered no JSON listing of versions');
  } on TimeoutException {
    throw HostedUnanswered(
      '$url',
      'did not answer within ${_hostedDeadline.inSeconds} seconds',
    );
  } on TlsException catch (error) {
    throw HostedUnanswered('$url', 'could not be trusted: ${error.message}');
  } on SocketException catch (error) {
    throw HostedUnanswered('$url', 'could not be reached: ${error.message}');
  } on HttpException catch (error) {
    throw HostedUnanswered('$url', 'could not be read: ${error.message}');
  } finally {
    client.close(force: true);
  }
}
