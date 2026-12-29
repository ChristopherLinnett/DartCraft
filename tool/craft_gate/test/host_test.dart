import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:test/test.dart';

void main() {
  test('an address with a host and a port there is can be asked', () {
    for (final address in [
      'http://example.com/a',
      'https://example.com',
      'http://example.com:1/a',
      'http://example.com:65535/a',
      'http://name:word@example.com/a',
      'http://127.0.0.1:8080/a%20b',
      'http://[::1]:8080/a',
      // An interface no machine has: an address is judged by its text, never
      // by what the machine that reads it has.
      'http://[fe80::1%25no-such0]/a',
      // An interface can be named as far up as febf::, though Dart's own
      // isLinkLocal leaves the upper half of the range out.
      'http://[fe90::1%25no-such0]/a',
      'http://[febf::1%25no-such0]/a',
    ]) {
      expect('${askableAddress(address)}', address);
    }
  });

  final unaskable = {
    'a port past the last there is': 'http://example.com:65536/a',
    'a port too long for a number':
        'http://example.com:99999999999999999999/owner/craftbridge',
    'a port of zero': 'http://example.com:0/a',
    'a port below zero': 'http://example.com:-1/a',
    'a port that is no number': 'http://example.com:8o/a',
    'no host': 'http:///a',
    'a port alone': 'http://:80/a',
    'an IPv6 host that does not end': 'http://[::1/a',
    'an IPv6 host of nothing': 'http://[]/a',
    'an interface no such address has': 'http://[::1%25lo0]/a',
    'an interface of no name': 'http://[fe80::1%25]/a',
    'two interfaces': 'http://[fe80::1%25a%25b]/a',
    'an interface beside an address that takes none':
        'http://169.254.0.1%25en0/a',
    // Site-local, not link-local. Dart's own isLinkLocal calls it link-local,
    // and a connection then refuses the interface for the address itself.
    'an interface beside a site-local address': 'http://[fec0::1%25no-such0]/a',
    // 254.128 is fe80 in hex: only the kind of the address says that this is
    // no address an interface can be named on.
    'an interface beside an IPv4 address that begins like a link-local one':
        'http://254.128.0.1%25x/a',
    'a space in its host': 'http://a b/a',
    'an escape in its host': 'http://a%zz/a',
    'another scheme': 'ftp://example.com:21/a',
  };
  unaskable.forEach((what, address) {
    test('an address with $what cannot, wherever it is given', () {
      expect(askableAddress(address), isNull);
      expect(
        askableAddress(address, from: Uri.parse('http://example.com/a b')),
        isNull,
      );
    });
  });

  test('an address at an interface the machine lacks is a host that cannot be '
      'reached', () async {
    final url = askableAddress('http://[fe80::1%25no-such0]/a')!;
    await expectLater(
      // Asked of the address itself: a proxy the environment names would be
      // asked in its place, and would answer.
      HttpOverrides.runZoned(
        () => askJson(url, what: 'list', accept: 'application/json'),
        findProxyFromEnvironment: (_, _) => 'DIRECT',
      ),
      throwsA(
        isA<HostUnanswered>().having(
          (error) => '$error',
          'its words',
          startsWith('$url could not be reached: '),
        ),
      ),
    );
  });

  test('a text that is no whole address is read from the address it came '
      'with, and can be asked from no other', () {
    final from = Uri.parse('https://example.com:8080/a/b?c');
    const said = {
      '/d': 'https://example.com:8080/d',
      'd': 'https://example.com:8080/a/d',
      '//example.org/d': 'https://example.org/d',
      '': 'https://example.com:8080/a/b?c',
    };
    said.forEach((text, address) {
      expect(askableAddress(text), isNull);
      expect('${askableAddress(text, from: from)}', address);
    });
    expect(
      askableAddress('//example.org:99999999999999999999/', from: from),
      isNull,
    );
  });
}
