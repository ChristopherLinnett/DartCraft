// What the README tells an app developer to write is what the example app holds: each code block of the
// README is lines of one of the example's own files, in their order, so a line that is not there, or
// that the example has since changed, fails here by name. The example is built and run on devices,
// which is what shows the lines work.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:path/path.dart' as p;

import 'support/doc_checks.dart';
import 'support/workbench.dart';

/// The code blocks of the README, as the Markdown package reads them: each with the heading it stands
/// under, the language it names, and its lines without their indentation, blank ones left out.
List<({String heading, String language, List<String> lines})> readmeBlocks() {
  final List<md.Node> nodes = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
  ).parse(File(p.join(repositoryRoot.path, 'README.md')).readAsStringSync());
  final List<({String heading, String language, List<String> lines})> blocks =
      <({String heading, String language, List<String> lines})>[];
  String heading = '';
  for (final md.Node node in nodes) {
    if (node is! md.Element) continue;
    if (node.tag == 'h1' || node.tag == 'h2') {
      heading = node.textContent;
    }
    if (node.tag != 'pre') continue;
    final md.Element code = node.children!.single as md.Element;
    blocks.add((
      heading: heading,
      language: (code.attributes['class'] ?? '').replaceFirst('language-', ''),
      lines: _linesOf(code.textContent),
    ));
  }
  return blocks;
}

/// The lines of the file [path], from the repository's root, as [readmeBlocks] gives a block's: the
/// Markdown package gives the text of a block as HTML writes it, so a file's is written the same.
List<String> linesOfFile(String path) => _linesOf(
  asMarkdownGives(File(p.join(repositoryRoot.path, path)).readAsStringSync()),
);

List<String> _linesOf(String text) => <String>[
  for (final String line in text.split('\n'))
    if (line.trim().isNotEmpty) line.trim(),
];

/// The first line of [block] that [file] does not hold after the lines before it, or `null` when the
/// block is lines of the file in their order.
String? firstLineNotIn(List<String> block, List<String> file) {
  int from = 0;
  for (final String line in block) {
    final int found = file.indexOf(line, from);
    if (found < 0) return line;
    from = found + 1;
  }
  return null;
}

/// Fails, naming the line, unless the one block of the README that [isIt] picks is lines of the
/// example's [file], in their order.
void expectBlockIn(
  String file,
  bool Function(({String heading, String language, List<String> lines})) isIt,
) {
  final ({String heading, String language, List<String> lines}) block =
      readmeBlocks().where(isIt).single;
  expect(block.lines, isNotEmpty);
  expect(
    firstLineNotIn(block.lines, linesOfFile(file)),
    isNull,
    reason: 'the README tells an app to write a line that $file does not hold',
  );
}

void main() {
  const String androidSetup = 'What an Android app must set';
  const String appBuildFile = 'example/android/app/build.gradle.kts';
  const String iosSetup = 'What an iOS app must set';
  const String outliving = 'An export that outlives the foreground';
  const String iosProject = 'example/ios/Runner.xcodeproj/project.pbxproj';
  const List<String> iosConfigs = <String>[
    'example/ios/Flutter/Debug.xcconfig',
    'example/ios/Flutter/Release.xcconfig',
  ];

  test('what the README tells an Android app to set is what the example\'s '
      'build file sets, line for line', () {
    expectBlockIn(
      appBuildFile,
      (block) => block.heading == androidSetup && block.language == 'kotlin',
    );
  });

  test('the README tells an Android app to set the levels the plugin is built '
      'for, and the ABIs', () {
    final List<String> told = readmeBlocks()
        .singleWhere((block) => block.heading == androidSetup)
        .lines;
    final List<String> plugin = linesOfFile('android/build.gradle.kts');
    // The levels are the plugin's own, which an app's build must not fall below.
    final List<String> levels = <String>[
      for (final String line in told)
        if (line.startsWith('compileSdk = ') || line.startsWith('minSdk = '))
          line,
    ];
    expect(levels, hasLength(2));
    for (final String level in levels) {
      expect(plugin, contains(level));
    }
    expect(told.where((String line) => line.contains('abiFilters')), <String>[
      'abiFilters.clear()',
      asMarkdownGives('abiFilters += listOf("arm64-v8a", "x86_64")'),
    ]);
  });

  test('what the README tells an iOS app to set is what the example\'s '
      'project and build configurations set, line for line', () {
    // The deployment target is the project's, and the excluded architecture
    // is each configuration's.
    expectBlockIn(
      iosProject,
      (block) =>
          block.heading == iosSetup &&
          block.lines.first.startsWith('IPHONEOS_DEPLOYMENT_TARGET'),
    );
    for (final String config in iosConfigs) {
      expectBlockIn(
        config,
        (block) =>
            block.heading == iosSetup &&
            block.lines.first.startsWith('EXCLUDED_ARCHS'),
      );
    }
  });

  test('the README tells an iOS app to set the level the plugin is built '
      'for, and to use the Swift Package Manager alone', () {
    final List<String> level = readmeBlocks()
        .firstWhere((block) => block.heading == iosSetup)
        .lines;
    expect(level, hasLength(1));
    final String target = level.single.split(' = ').last.replaceAll(';', '');
    expect(
      linesOfFile('ios/effects_dart/Package.swift'),
      contains(asMarkdownGives('platforms: [.iOS("$target")],')),
    );
    // The Swift Package Manager is the plugin's only way in: it has no
    // podspec, and the example holds no Podfile.
    for (final String absent in <String>[
      'ios/effects_dart/effects_dart.podspec',
      'example/ios/Podfile',
    ]) {
      expect(File(p.join(repositoryRoot.path, absent)).existsSync(), isFalse);
    }
  });

  test('the calls the README shows are the example\'s own lines', () {
    final List<({String heading, String language, List<String> lines})> shown =
        <({String heading, String language, List<String> lines})>[
          for (final block in readmeBlocks())
            if (block.heading == 'Using it') block,
        ];
    expect(shown.map((block) => block.language), everyElement('dart'));
    // The first movie is a file of its own; the start of a document and a slice an app listens to
    // are the app's own; the commands are the tour's, and the template calls are the card's.
    const List<String> held = <String>[
      'example/lib/first_film.dart',
      'example/lib/main.dart',
      'example/lib/main.dart',
      'example/lib/tour.dart',
      'example/lib/tour.dart',
      'example/integration_test/card.dart',
      'example/integration_test/card.dart',
    ];
    expect(shown, hasLength(held.length));
    for (int index = 0; index < held.length; index++) {
      expect(shown[index].lines, isNotEmpty);
      expect(
        firstLineNotIn(shown[index].lines, linesOfFile(held[index])),
        isNull,
        reason: 'block ${index + 1} is not lines of ${held[index]}',
      );
    }
  });

  test('the README\'s first movie is a whole file an app can paste: every line '
      'of the example\'s, its imports first', () {
    final List<String> film = linesOfFile('example/lib/first_film.dart');
    expect(
      readmeBlocks().firstWhere((block) => block.heading == 'Using it').lines,
      film.sublist(film.indexWhere((String line) => line.startsWith('import'))),
    );
  });

  test('the calls the README shows of an export a task of the system holds are '
      'the example\'s own lines', () {
    expectBlockIn(
      'example/integration_test/background_export_test.dart',
      (block) =>
          block.heading == outliving && block.lines.first.contains('export('),
    );
    expectBlockIn(
      'example/lib/editor/export/background_export.dart',
      (block) => block.heading == outliving && block.lines.first == 'try {',
    );
  });

  test('the comparison tells a block that is the file\'s lines from one with '
      'a line the file lacks, or out of its order', () {
    const List<String> file = <String>[
      'a {',
      'b = 1',
      'c {',
      'd = 2',
      '}',
      '}',
    ];
    expect(firstLineNotIn(<String>['a {', 'd = 2', '}'], file), isNull);
    expect(firstLineNotIn(<String>['a {', 'd = 3', '}'], file), 'd = 3');
    expect(firstLineNotIn(<String>['d = 2', 'b = 1'], file), 'b = 1');
    expect(firstLineNotIn(<String>['}', '}', '}'], file), '}');
  });

  test('every code block of the README is held by a test of this file, or '
      'is a command line', () {
    expect(
      <(String, String)>[
        for (final block in readmeBlocks()) (block.heading, block.language),
      ],
      <(String, String)>[
        (androidSetup, 'kotlin'),
        (iosSetup, 'text'),
        (iosSetup, 'text'),
        ('Using it', 'dart'),
        ('Using it', 'dart'),
        ('Using it', 'dart'),
        ('Using it', 'dart'),
        ('Using it', 'dart'),
        ('Using it', 'dart'),
        ('Using it', 'dart'),
        (outliving, 'dart'),
        (outliving, 'dart'),
      ],
    );
  });
}
