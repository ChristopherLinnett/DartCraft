// The folders an engine starts in: what it writes inside, what it only reads, and the working
// folders it keeps inside the first.

import 'craft_engine.dart';
import 'craft_exception.dart';

/// The folders an engine names when it starts: the one folder it writes inside, the folder it
/// only reads, and the working folders it keeps inside the first.
///
/// Every working folder lies inside [container], which is where everything an engine writes ends
/// up, an export's output included. The engine refuses a start whose working folders it has to
/// create lie outside the container, and checks that each one can be written before it answers,
/// so a folder on a volume that will not take the write is refused at the start and not halfway
/// through an export.
///
/// The default of each platform — the folders the system keeps each kind of file in — is computed
/// natively where the app runs and resolved there, never guessed in Dart; an app that wants its
/// exports somewhere else names its own paths here. What that native answer is, [appDefault]
/// asks and answers.
final class Folders {
  /// The folders an engine starts in. The working folders ([config], [cache], [models] and
  /// [staged]) must lie inside [container]; [bundle] and [plugins] are named only where they
  /// exist.
  const Folders({
    required this.container,
    this.bundle,
    required this.config,
    required this.cache,
    required this.models,
    required this.staged,
    this.plugins,
    required this.fonts,
  });

  /// The folders the platform answers for itself that an engine starts in when a start names
  /// none: what the host resolves where the app runs, answered whole in the shape a start takes.
  /// A start may name none and take these, or name these back with one folder changed — [fonts]
  /// or [plugins], say.
  ///
  /// The call starts nothing and creates nothing: the host reads the folders the system gives it
  /// and answers them, making no folder of its own, and no engine runs because it is asked.
  ///
  /// None of the working folders is an app's own to keep files in beside the engine's, and on an
  /// iOS device nothing can be put beside them at the container's top anyway: what an app keeps of
  /// its own belongs to a folder of the app's own, which this answer does not name.
  ///
  /// Throws a [CraftException] as every other call of the bridge does; where the platform answers
  /// nothing, as where no host is registered, the failure is an [InternalErrorException] whose
  /// message begins `channel-error`.
  static Future<Folders> appDefault() => sharedDefaultFolders();

  /// The app's own folder: the engine's one read and write root, which the engine creates when it
  /// is missing, and which holds every working folder.
  final String container;

  /// The app's read-only folder — its bundle or its unpacked assets — and `null` while it has
  /// none to read.
  final String? bundle;

  /// Where the engine keeps its settings, inside the container.
  final String config;

  /// Where the engine keeps what it can throw away, inside the container; the system may empty
  /// this folder.
  final String cache;

  /// Where the engine keeps the models it has installed, inside the container.
  final String models;

  /// Where the engine keeps the copies it makes of sources it imports from folders it may not
  /// write, inside the container. A saved project names what was copied here, so this is a folder
  /// the system keeps and never one under [cache], which the system may empty.
  final String staged;

  /// Where the app keeps its plug-ins, and `null` while they are switched off; whether to load
  /// them is the app's choice.
  final String? plugins;

  /// Extra font folders, after the system's own, and empty when there are none.
  final List<String> fonts;

  @override
  bool operator ==(Object other) =>
      other is Folders &&
      other.container == container &&
      other.bundle == bundle &&
      other.config == config &&
      other.cache == cache &&
      other.models == models &&
      other.staged == staged &&
      other.plugins == plugins &&
      _sameStrings(other.fonts, fonts);

  @override
  int get hashCode => Object.hash(
    container,
    bundle,
    config,
    cache,
    models,
    staged,
    plugins,
    Object.hashAll(fonts),
  );

  @override
  String toString() =>
      'Folders(container: $container, bundle: $bundle, config: $config, '
      'cache: $cache, models: $models, staged: $staged, plugins: $plugins, '
      'fonts: $fonts)';
}

/// Whether the two lists of folder names hold the same names in the same order: a Dart list is
/// equal only to itself, so two equal `Folders` would be unequal lists apart.
bool _sameStrings(List<String> left, List<String> right) {
  if (left.length != right.length) {
    return false;
  }
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) {
      return false;
    }
  }
  return true;
}
