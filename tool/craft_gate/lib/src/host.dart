import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// How long a host may take over each part of its answer to one question.
const _hostDeadline = Duration(seconds: 30);

/// A host did not answer what it was asked.
final class HostUnanswered implements Exception {
  /// The question failed for [problem], worded to follow the address.
  HostUnanswered(this.url, this.problem);

  /// The address that was asked.
  final String url;

  /// Why no answer came.
  final String problem;

  @override
  String toString() => '$url $problem';
}

/// The address [text] writes when it is one [askJson] can ask, http or https
/// with a host and a port there is, or null.
Uri? askableAddress(String text) {
  final url = Uri.tryParse(text);
  return url == null ||
          !(url.isScheme('http') || url.isScheme('https')) ||
          url.host.isEmpty ||
          url.port > 65535
      ? null
      : url;
}

/// Asks [url], an address [askableAddress] gives, for [what], a JSON document
/// of the media type [accept], and answers it decoded; or null where the host
/// says it holds none there (404). A redirect is followed, as a host that
/// keeps its files elsewhere answers one.
///
/// Any other answer, a redirect that leads nowhere or never ends, none within
/// the deadline, and a host that cannot be reached are [HostUnanswered], in
/// words that call the document [what]: no caller guesses at what a host did
/// not say.
Future<({Object? json})?> askJson(
  Uri url, {
  required String what,
  required String accept,
}) async {
  final client = HttpClient()..connectionTimeout = _hostDeadline;
  try {
    final request = await client.getUrl(url).timeout(_hostDeadline);
    request.headers.set(HttpHeaders.acceptHeader, accept);
    final response = await request.close().timeout(_hostDeadline);
    // A refusal is told by its status alone: the page beside it may be no text.
    if (response.statusCode == HttpStatus.notFound) return null;
    if (response.statusCode != HttpStatus.ok) {
      throw HostUnanswered(
        '$url',
        'answered ${response.statusCode}, not a $what',
      );
    }
    final body = await utf8.decodeStream(response).timeout(_hostDeadline);
    return (json: jsonDecode(body));
  } on ArgumentError catch (error) {
    // What the client throws for a redirect to an address it cannot ask, of
    // another scheme or with no host: an error, though it is the host's doing.
    throw HostUnanswered(
      '$url',
      'sends whoever asks to no address that can be asked: ${error.message}',
    );
  } on FormatException {
    // Bytes that are no text, or a text that is no JSON.
    throw HostUnanswered('$url', 'answered no JSON $what');
  } on TimeoutException {
    throw HostUnanswered(
      '$url',
      'did not answer within ${_hostDeadline.inSeconds} seconds',
    );
  } on TlsException catch (error) {
    throw HostUnanswered('$url', 'could not be trusted: ${error.message}');
  } on SocketException catch (error) {
    throw HostUnanswered('$url', 'could not be reached: ${error.message}');
  } on HttpException catch (error) {
    throw HostUnanswered('$url', 'could not be read: ${error.message}');
  } finally {
    client.close(force: true);
  }
}
