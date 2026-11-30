// The templates this part can name without being told a path, and how one of them gets to a place
// the engine reads. The engine reads a template from a folder of its own, and a project lies inside
// those folders, so a template the app carries is copied into the project that is open. A path a
// person writes is handed to the engine as it stands, and where it lies outside the engine's
// folders the engine says so itself.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

import '../common/last_name.dart';
import '../common/project_store.dart';

/// Where the app carries the birthday card the parent's own tools make, among the example's assets.
const String cardAsset = 'assets/templates/Birthday Card.ectemplate';

/// The name the card is offered by, which is what the template calls itself.
const String cardName = 'Birthday Card';

/// One template this part can open: what it is called, and how it gets to a path the engine reads.
final class TemplateOffer {
  /// An offer called [name], whose file [putIn] puts where the engine can read it. [putIn] is given
  /// the folder of the project that is open and answers the path of the file it made there.
  const TemplateOffer({required this.name, required this.putIn});

  /// What the template is called, which is what the pane shows and what the engine is not asked.
  final String name;

  /// Puts the template in [folder] and answers the path the engine is given.
  ///
  /// Throws what the file or the folder refuses it with, as a [FileSystemException].
  final Future<String> Function(ProjectFolder folder) putIn;
}

/// The templates the app carries, which are all the ones it can name by itself.
List<TemplateOffer> carriedTemplates() => const <TemplateOffer>[
  TemplateOffer(name: cardName, putIn: putCarriedCardIn),
];

/// Copies the card the app carries into [folder]'s own templates, and answers its path.
///
/// The app's own copy is written again each time, so the card a project is given is the one this app
/// carries and not whatever was there before.
Future<String> putCarriedCardIn(ProjectFolder folder) async {
  final Directory into = Directory('${folder.directory.path}/templates');
  await into.create(recursive: true);
  final File file = File('${into.path}/${lastNameOf(cardAsset)}');
  final ByteData bytes = await rootBundle.load(cardAsset);
  await file.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
  return file.path;
}
