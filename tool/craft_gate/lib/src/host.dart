import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// How long a host may take over each part of its answer to one question.
const _hostDeadline = Duration(seconds: 30);

/// How many redirects one question follows before it is taken for one that
/// never ends.
const _redirectLimit = 5;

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
/// with a host and a port there is, or null. A text that is no whole address,
/// as a redirect may give, is read from [from], the address that gave it.
///
/// It is the one judge of every address that is asked, a redirect's too, so an
/// address is refused for what it is and never by an error of the client's.
Uri? askableAddress(String text, {Uri? from}) {
  try {
    final url = from == null ? Uri.parse(text) : from.resolve(text);
    return (url.isScheme('http') || url.isScheme('https')) &&
            _isHost(url.host) &&
            url.port > 0 &&
            url.port <= 65535
        ? url
        : null;
  } on FormatException {
    // The text is no address, or its port is too long for a number, which the
    // parser takes and only the reading of the port finds.
    return null;
  }
}

/// Whether [host], as [Uri.host] gives it, is one a connection can be asked of.
/// A character no host's name holds stands in it as an escape, a `%` first. The
/// one host with a `%` of its own is a link-local address that names its
/// interface, after a `%25`.
///
/// It is judged by its text alone. Read whole, such an address is looked for
/// among the interfaces of the machine, so one machine would take what another
/// refuses.
bool _isHost(String host) {
  if (!host.contains('%')) return host.isNotEmpty;
  final address = InternetAddress.tryParse(
    _beforeAnInterface.stringMatch(host) ?? '',
  );
  return address != null &&
      address.type == InternetAddressType.IPv6 &&
      _takesAnInterface(address);
}

/// Whether [address] is one that can name an interface: one of `fe80::/10`.
/// The client refuses an interface on any other as an address it cannot read,
/// before it asks anything, which would be told as an answer that is no JSON.
///
/// It is read from the bytes, since [InternetAddress.isLinkLocal] is not that
/// range: it leaves `fe90::` to `febf::` out and takes `fec0::` to `fecf::`.
bool _takesAnInterface(InternetAddress address) {
  final bytes = address.rawAddress;
  return bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80;
}

/// The address before the one interface a host names, in a host with no other
/// escape.
final _beforeAnInterface = RegExp(r'^[^%]+(?=%25[^%]+$)');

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
    final response = await _answerOf(client, url, accept: accept);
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

/// What a host answers [client] for [url] that is no redirect: each one is
/// followed here and not by the client, which would ask an address
/// [askableAddress] has not judged.
Future<HttpClientResponse> _answerOf(
  HttpClient client,
  Uri url, {
  required String accept,
}) async {
  var address = url;
  for (var followed = 0; followed <= _redirectLimit; followed++) {
    final request = await client.getUrl(address).timeout(_hostDeadline);
    request
      ..followRedirects = false
      ..headers.set(HttpHeaders.acceptHeader, accept);
    final response = await request.close().timeout(_hostDeadline);
    if (!response.isRedirect) return response;
    final to = response.headers.value(HttpHeaders.locationHeader);
    final next = to == null ? null : askableAddress(to, from: address);
    if (next == null) {
      throw HostUnanswered(
        '$url',
        'sends whoever asks to no address that can be asked: '
            '${to ?? 'it names none'}',
      );
    }
    address = next;
  }
  throw HostUnanswered(
    '$url',
    'sends whoever asks on more than $_redirectLimit times',
  );
}
