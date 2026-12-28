import 'host.dart';
import 'parent.dart';
import 'pin_files.dart';

/// The file a release of the parent says its places in: an asset of the
/// parent's GitHub release, which the parent's own release script writes from
/// the values it publishes with, so nobody has to know them, or tell them.
const parentReleaseFile = 'craftbridge-release.json';

/// The one form of [parentReleaseFile] this reads, as its `schema` names it.
const _schema = 1;

/// The one layout of the Android files this reads, as the file names it: every
/// file of a release an asset of one GitHub release, side by side.
const _layout = 'github-release';

/// What no place may hold, since a place is written as it stands into YAML,
/// into a `.properties` file and into a Swift string.
final _written = RegExp(r'[\s\\"]');

/// Whether [text] is a URL with a scheme and something after it: what Gradle
/// takes for a repository.
bool isSchemeUrl(String text) =>
    !text.contains(_written) &&
    RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://.+').hasMatch(text);

/// Whether [text] names a Swift package the generated manifests can take: a
/// URL with a scheme, or a git URL in the scp-like form git and the Swift
/// tools take, that ends in a name ([swiftPackageName]).
bool isSwiftPackageUrl(String text) =>
    (isSchemeUrl(text) ||
        !text.contains(_written) && RegExp(r'^git@[^:]+:.+').hasMatch(text)) &&
    swiftPackageName(text) != null;

/// Whether [text] is a pattern Gradle finds each file of a release by: it
/// tells one module, version and kind of file from another. The module is
/// `[artifact]` in it, since Gradle finds no file a module's metadata names by
/// a pattern that says `[module]` for it.
bool _isPattern(String text) =>
    !text.contains(_written) &&
    ['[artifact]', '[revision]', '[ext]'].every(text.contains);

/// Where the release of the parent at the version of [pin] stands, as that
/// release's own [parentReleaseFile] says, read from the GitHub release of the
/// parent's repository.
///
/// The file is held to the pin, since a release is of one commit at one
/// version: one of another commit or version is refused. So is one in a form
/// this does not read, by the field that is wrong, and one that is not there.
/// Each refusal is a [PinRefusal] naming the file's address, or the pin where
/// that gives no address to read.
Future<ParentRelease> readParentRelease(Parent pin) async {
  final repository = pin.repository.replaceFirst(RegExp(r'(\.git)?/*$'), '');
  final url = askableAddress(
    '$repository/releases/download/${pin.version}/$parentReleaseFile',
  );
  if (url == null) {
    throw PinRefusal(
      '${pin.file.path}: craftbridge/repository is ${pin.repository}, no http '
      "or https address to read a release's $parentReleaseFile from",
    );
  }
  final ({Object? json})? answer;
  try {
    answer = await askJson(url, what: 'file of places', accept: '*/*');
  } on HostUnanswered catch (unanswered) {
    throw PinRefusal('$unanswered');
  }
  if (answer == null) {
    throw PinRefusal(
      '$url is not there: the parent has no release ${pin.version}, or one '
      'that does not say where it stands',
    );
  }
  final places = answer.json;
  if (places is! Map || places['schema'] != _schema) {
    throw PinRefusal(
      '$url is no file of places of schema $_schema, the one this command '
      'reads',
    );
  }

  /// The text [path] leads to, which [holds] says is what it must be, or a
  /// refusal saying it is not [what].
  String text(List<String> path, String what, bool Function(String) holds) {
    Object? value = places;
    for (final key in path) {
      value = value is Map ? value[key] : null;
    }
    if (value is String && holds(value)) return value;
    throw PinRefusal(
      '$url: ${path.join('/')} is ${value ?? 'missing'}, and must be $what',
    );
  }

  final named = pin.file.path;
  text(
    ['version'],
    '${pin.version}, the version $named gives',
    (value) => value == pin.version,
  );
  text(
    ['commit'],
    '${pin.commit}, the commit $named pins',
    (value) => value == pin.commit,
  );
  text(
    ['android', 'group'],
    '$craftbridgeGroup, the group the plugins take the libraries by',
    (value) => value == craftbridgeGroup,
  );
  text(
    ['android', 'layout'],
    '$_layout, the layout this command reads',
    (value) => value == _layout,
  );
  return ParentRelease(
    maven: text(['android', 'repository'], 'a URL', isSchemeUrl),
    pattern: text(
      ['android', 'pattern'],
      'a pattern of [artifact], [revision] and [ext]',
      _isPattern,
    ),
    swift: text(
      ['swift', 'package'],
      'a Swift package URL that ends in a name',
      isSwiftPackageUrl,
    ),
  );
}
