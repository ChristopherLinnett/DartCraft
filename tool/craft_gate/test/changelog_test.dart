import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'recording_shell.dart';
import 'test_tree.dart';

/// The two published packages of the tree, by their folders.
const _core = 'packages/core';
const _plugin = 'packages/plugin';

/// A changelog of [sections], each the lines of one version, the newest first.
String _changelog(Map<String, List<String>> sections) =>
    '# Changelog\n'
    '${[for (final MapEntry(:key, :value) in sections.entries) '\n${sectionHeading(key)}\n\n${value.map((line) => '$line\n').join()}'].join()}';

void main() {
  group('changelogWith', () {
    test('puts the entry before the newest release', () {
      expect(
        changelogWith('# Changelog\n\n## 0.1.0\n\n- a\n', '## 0.2.0\n\n- b\n'),
        '# Changelog\n\n## 0.2.0\n\n- b\n\n## 0.1.0\n\n- a\n',
      );
    });

    test('appends to a changelog with no release yet', () {
      expect(
        changelogWith('# Changelog\n', '## 0.2.0\n\n- b\n'),
        '# Changelog\n\n## 0.2.0\n\n- b\n',
      );
    });
  });

  group('the publish stage holds what a change adds to a changelog', () {
    late TestTree tree;
    late List<String> said;
    late RecordingShell shell;

    /// What the changelog of either package holds on `main` as a test begins.
    const held = {
      '0.3.0': ['- c'],
      '0.2.0': ['- b'],
      '0.1.0': ['- a', '- an'],
    };

    void write(
      Map<String, List<String>> sections, {
      String package = _plugin,
      String version = '0.3.0',
    }) {
      tree
        ..write(
          '$package/pubspec.yaml',
          'name: ${p.basename(package)}\nversion: $version\n',
        )
        ..write('$package/$changelogFile', _changelog(sections));
    }

    /// The first twelve characters of the commit HEAD is.
    String commit() => tree.idOf('HEAD').substring(0, 12);

    /// Has `main`, as this clone last fetched it, stand at [name].
    void mainStandsAt(String name) =>
        tree.git(['update-ref', 'refs/remotes/origin/main', name]);

    /// The exit code of the stage over [root], the tree when none is given,
    /// every dry run being clean.
    Future<int> run({Directory? root}) {
      said = [];
      shell = RecordingShell(
        captureOf: (_, _, _) =>
            const RunResult(0, 'Package has 0 warnings.\n', ''),
      );
      return runGate(
        ['publish'],
        root: root ?? tree.root,
        shell: shell,
        say: said.add,
      );
    }

    /// The lines said of a changelog, without what they all begin with.
    List<String> ofChangelogs() => [
      for (final line in said)
        if (line.contains(changelogFile)) line.split('gate: publish: ').last,
    ];

    const place = '$_plugin/$changelogFile';

    setUp(() {
      tree = TestTree.bare();
      write(held, package: _core);
      write(held);
      tree
        ..commit()
        ..git(['branch', '-M', 'work']);
      mainStandsAt('HEAD');
    });
    tearDown(() => tree.root.deleteSync(recursive: true));

    test('a line added under an older version fails, naming the file, the '
        'line and the section it belongs in, in each package, and pub is '
        'asked all the same', () async {
      final slipped = {
        ...held,
        '0.2.0': ['- b', '- new'],
      };
      write(slipped, package: _core);
      write(slipped);
      expect(await run(), 1);
      expect(ofChangelogs(), [
        '$_core/$changelogFile:10: added under "## 0.2.0", and belongs under '
            '"## 0.3.0", the version core declares',
        '$place:10: added under "## 0.2.0", and belongs under "## 0.3.0", the '
            'version plugin declares',
      ]);
      expect(
        shell.captured.map((each) => each.command),
        everyElement('dart pub publish --dry-run'),
      );
      expect(shell.captured, hasLength(2));
    });

    test('the same line fails once it is committed, however far main has '
        'gone on', () async {
      final start = commit();
      write({
        ...held,
        '0.2.0': ['- b', '- new'],
      });
      tree
        ..commit()
        ..git(['checkout', '--quiet', '-b', 'later', start]);
      write({
        '0.4.0': ['- d'],
        ...held,
        '0.1.0': ['- a', '- an', '- strayed on main'],
      }, version: '0.4.0');
      tree.commit();
      mainStandsAt('later');
      tree.git(['checkout', '--quiet', 'work']);
      expect(await run(), 1);
      expect(
        said,
        contains(
          'gate: publish: the changelogs are read for the lines added since '
          '$start, where this change left origin/main',
        ),
      );
      expect(ofChangelogs(), [
        '$place:10: added under "## 0.2.0", and belongs under "## 0.3.0", the '
            'version plugin declares',
      ]);
    });

    test('a line added under the version the package declares passes, and '
        'nothing is said of it', () async {
      write({
        ...held,
        '0.3.0': ['- c', '- new'],
      });
      expect(await run(), 0);
      expect(ofChangelogs(), isEmpty);
    });

    test('a line above every section, which is under no version, '
        'fails', () async {
      tree.write(place, _changelog(held).replaceFirst('\n\n', '\n\n- new\n\n'));
      expect(await run(), 1);
      expect(ofChangelogs(), [
        '$place:3: added above every section, and belongs under "## 0.3.0", '
            'the version plugin declares',
      ]);
    });

    test('a line moved word for word to an older section passes, and is '
        'said', () async {
      write({
        ...held,
        '0.2.0': ['- b', '- an'],
        '0.1.0': ['- a'],
      });
      expect(await run(), 0);
      expect(ofChangelogs(), [
        '$place:10: moved word for word from under "## 0.1.0" to under '
            '"## 0.2.0"',
      ]);
    });

    test('a line copied to an older section, and one moved there with other '
        'words, are new ones and fail', () async {
      write({
        ...held,
        '0.2.0': ['- b', '- an'],
      });
      expect(await run(), 1);
      expect(ofChangelogs(), [startsWith('$place:10: added under "## 0.2.0"')]);
      write({
        ...held,
        '0.2.0': ['- b', '- another'],
        '0.1.0': ['- a'],
      });
      expect(await run(), 1);
      expect(ofChangelogs(), [startsWith('$place:10: added under "## 0.2.0"')]);
    });

    test('a line main holds under the version it declares fails when it is '
        'moved to an older one, though it stands in the place of a line '
        'there', () async {
      final moved = [
        '$place:9: moved from under "## 0.3.0" to under "## 0.2.0", and '
            'belongs where it was: that is the version it was added in',
      ];
      write({
        '0.3.0': ['- new'],
        '0.2.0': ['- c'],
        '0.1.0': ['- a', '- an'],
      });
      expect(await run(), 1);
      expect(ofChangelogs(), moved);
    });

    test('a line is moved as much when git tells it by the heading that went '
        'past it: back out of the version main declares it fails, and between '
        'two older sections it is said', () async {
      // Four lines go past a heading and the blank lines about it, which are
      // three, so the shorter way to tell it is the heading's.
      const many = ['- 1', '- 2', '- 3', '- 4'];
      Future<int> moved(
        Map<String, List<String>> from,
        Map<String, List<String>> to,
      ) async {
        write(from);
        tree.commit();
        mainStandsAt('HEAD');
        write(to);
        final told = Process.runSync('git', [
          'diff',
          '--unified=0',
        ], workingDirectory: tree.root.path);
        expect('${told.stdout}', isNot(contains('- 1')));
        return run();
      }

      expect(
        await moved(
          {
            ...held,
            '0.3.0': ['- c', ...many],
          },
          {
            ...held,
            '0.2.0': [...many, '- b'],
          },
        ),
        1,
      );
      expect(ofChangelogs(), [
        for (final line in [9, 10, 11, 12])
          '$place:$line: moved from under "## 0.3.0" to under "## 0.2.0", and '
              'belongs where it was: that is the version it was added in',
      ]);
      expect(
        await moved(
          {
            ...held,
            '0.1.0': [...many, '- a', '- an'],
          },
          {
            ...held,
            '0.2.0': ['- b', ...many],
          },
        ),
        0,
      );
      expect(ofChangelogs(), [
        for (final line in [10, 11, 12, 13])
          '$place:$line: moved word for word from under "## 0.1.0" to under '
              '"## 0.2.0"',
      ]);
    });

    test('an older section whose heading names another version is no mended '
        'one', () async {
      write({
        '0.3.0': ['- c'],
        '0.2.0': ['- b'],
        '0.1.1': ['- a', '- an'],
      });
      expect(await run(), 1);
      expect(ofChangelogs(), [
        startsWith('$place:11: added under "## 0.1.1"'),
        for (final line in [13, 14])
          '$place:$line: moved word for word from under "## 0.1.0" to under '
              '"## 0.1.1"',
      ]);
    });

    test('a line written in the place of one of the same older section '
        'passes, and is said', () async {
      write({
        ...held,
        '0.1.0': ['- a, as it was', '- an'],
      });
      expect(await run(), 0);
      expect(ofChangelogs(), [
        '$place:13: written in the place of a line under "## 0.1.0"',
      ]);
    });

    test('a new line beside a mended one of an older section fails: the '
        'section gave up one line and holds two', () async {
      write({
        ...held,
        '0.1.0': ['- a, as it was', '- new', '- an'],
      });
      expect(await run(), 1);
      expect(ofChangelogs(), [
        startsWith('$place:13: added under "## 0.1.0"'),
        startsWith('$place:14: added under "## 0.1.0"'),
      ]);
    });

    test('a line taken out elsewhere in an older section leaves no room for a '
        'new one, whatever context git is configured to give', () async {
      const lines = ['- 1', '- 2', '- 3', '- 4'];
      write({...held, '0.1.0': lines});
      tree.commit();
      mainStandsAt('HEAD');
      write({
        ...held,
        '0.1.0': [...lines.skip(1), '- new'],
      });
      for (final setting in ['diff.context', 'diff.interHunkContext']) {
        expect(await run(), 1, reason: 'before $setting');
        expect(ofChangelogs(), [
          startsWith('$place:16: added under "## 0.1.0"'),
        ]);
        tree.git(['config', setting, '9']);
      }
      expect(await run(), 1);
    });

    test('a new line where one was that moved to its right section '
        'fails: the one that went leaves no room for it', () async {
      // Back to the version declared, from an older section.
      write({
        '0.3.0': ['- c', '- an'],
        '0.2.0': ['- b'],
        '0.1.0': ['- a', '- new'],
      });
      expect(await run(), 1);
      expect(ofChangelogs(), [startsWith('$place:15: added under "## 0.1.0"')]);
      // On to the version a move raised the package to, from the one before.
      write({
        ...held,
        '0.3.0': ['- c', '- moves', '- cc', '- ccc'],
      });
      tree.commit();
      mainStandsAt('HEAD');
      write({
        '0.4.0': ['- d', '- moves'],
        ...held,
        '0.3.0': ['- c', '- new', '- cc', '- ccc'],
      }, version: '0.4.0');
      expect(await run(), 1);
      expect(ofChangelogs(), [
        '$place:11: added under "## 0.3.0", and belongs under "## 0.4.0", the '
            'version plugin declares',
      ]);
    });

    test('a move of the pin passes with the section it adds, and a line the '
        'same change added under the version before fails', () async {
      write({
        '0.4.0': ['- d'],
        ...held,
      }, version: '0.4.0');
      expect(await run(), 0);
      expect(ofChangelogs(), isEmpty);
      write({
        '0.4.0': ['- d'],
        ...held,
        '0.3.0': ['- c', '- new'],
      }, version: '0.4.0');
      expect(await run(), 1);
      expect(ofChangelogs(), [
        '$place:10: added under "## 0.3.0", and belongs under "## 0.4.0", the '
            'version plugin declares',
      ]);
    });

    test('a change that raises the version twice adds a section of each, and '
        'no section of a version before or after them', () async {
      write({
        '0.10.0': ['- e'],
        '0.9.0': ['- d'],
        ...held,
      }, version: '0.10.0');
      expect(await run(), 0);
      expect(ofChangelogs(), isEmpty);
      write({
        '0.11.0': ['- f'],
        '0.10.0': ['- e'],
        ...held,
        '0.2.5': ['- d'],
        'Unreleased': ['- g'],
      }, version: '0.10.0');
      expect(await run(), 1);
      expect(ofChangelogs(), [
        for (final (line, section) in [
          (3, '0.11.0'),
          (5, '0.11.0'),
          (24, '0.2.5'),
          (26, '0.2.5'),
          (28, 'Unreleased'),
          (30, 'Unreleased'),
        ])
          '$place:$line: added under "## $section", and belongs under '
              '"## 0.10.0", the version plugin declares',
      ]);
    });

    test('a line is found moved in a changelog checked out with the line '
        'ends of Windows', () async {
      tree
        ..git(['config', 'core.autocrlf', 'true'])
        ..write(
          place,
          _changelog({
            ...held,
            '0.2.0': ['- b', '- an'],
            '0.1.0': ['- a'],
          }).replaceAll('\n', '\r\n'),
        );
      expect(await run(), 0);
      expect(ofChangelogs(), [startsWith('$place:10: moved word for word')]);
    });

    test('a line is the one it was whatever its end, where a change writes the '
        'whole changelog with others', () async {
      tree
        ..write(place, _changelog(held).replaceAll('\n', '\r\n'))
        ..commit();
      mainStandsAt('HEAD');
      write({
        ...held,
        '0.2.0': ['- b', '- an'],
        '0.1.0': ['- a'],
      });
      expect(await run(), 0);
      expect(ofChangelogs(), [startsWith('$place:10: moved word for word')]);
    });

    test('a byte that is no text leaves every line as it was', () async {
      // One that no letter is written with, and a NUL, for which alone git
      // takes a file for a binary one, of which its diff tells no line.
      tree
        ..writeBytes(place, [
          ...utf8.encode(_changelog(held)),
          0xff,
          0x00,
          0x0a,
        ])
        ..commit();
      mainStandsAt('HEAD');
      tree.writeBytes(place, [
        ...utf8.encode(
          _changelog({
            ...held,
            '0.2.0': ['- b', '- new'],
          }),
        ),
        0xff,
        0x00,
        0x0a,
      ]);
      expect(await run(), 1);
      expect(ofChangelogs(), [startsWith('$place:10: added under "## 0.2.0"')]);
    });

    test('a changelog the change brings passes whole, and is said', () async {
      write(held, package: 'packages/other', version: '0.2.0');
      expect(await run(), 0);
      expect(ofChangelogs(), [
        'packages/other/$changelogFile: the change brings this changelog, so '
            'there is none to read its lines against: they are for the review '
            'to read',
      ]);
    });

    test('a changelog that was empty is read as any other', () async {
      tree.write(place, '');
      tree.commit();
      mainStandsAt('HEAD');
      write({
        '0.2.0': ['- new'],
      });
      expect(await run(), 1);
      expect(ofChangelogs(), hasLength(3));
      expect(ofChangelogs().last, startsWith('$place:5: added under "## 0.2'));
    });

    test('a line moved between older sections is found moved though a line at '
        'home above it has the same words', () async {
      write({
        '0.8.0': ['- e'],
        '0.7.0': ['- d'],
        '0.6.0': ['- twice', '- c'],
      }, version: '0.8.0');
      tree.commit();
      mainStandsAt('HEAD');
      write({
        '0.9.0': ['- twice'],
        '0.8.0': ['- e'],
        '0.7.0': ['- d', '- twice'],
        '0.6.0': ['- c'],
      }, version: '0.9.0');
      expect(await run(), 0);
      expect(ofChangelogs(), [
        '$place:14: moved word for word from under "## 0.6.0" to under '
            '"## 0.7.0"',
      ]);
    });

    test('what is said of a changelog stands in the order of its '
        'lines', () async {
      write({
        ...held,
        '0.2.0': ['- new', '- b', '- an'],
        '0.1.0': ['- mended'],
      });
      expect(await run(), 1);
      expect(ofChangelogs(), [
        startsWith('$place:9: added under "## 0.2.0"'),
        startsWith('$place:11: moved word for word'),
        startsWith('$place:15: written in the place of a line'),
      ]);
    });

    group('a link', () {
      test('that leads out of the repository is refused with nothing of what '
          'lies there said', () async {
        final outside = Directory.systemTemp.createTempSync('craft-gate-out-');
        addTearDown(() => outside.deleteSync(recursive: true));
        final secret = File(p.join(outside.path, 'secret.md'))
          ..writeAsStringSync('## secret\n\n- secret too\n');
        tree
          ..remove(place)
          ..link(place, secret.path);
        expect(await run(), 1);
        expect(ofChangelogs(), [
          startsWith('$place: a symbolic link to ${secret.path}, which leads '),
        ]);
        expect(said, everyElement(isNot(contains('## secret'))));
      });

      test('to a file of the repository is refused: git tells no line a change '
          'adds beyond it', () async {
        tree
          ..write('$_plugin/notes.md', _changelog(held))
          ..remove(place)
          ..link(place, 'notes.md')
          ..commit();
        mainStandsAt('HEAD');
        tree.write(
          '$_plugin/notes.md',
          _changelog({
            ...held,
            '0.2.0': ['- b', '- new'],
          }),
        );
        expect(await run(), 1);
        expect(ofChangelogs(), [startsWith('$place: `$place` is a symbolic')]);
      });

      test('is refused in the first commit of all, which is read against '
          'none', () async {
        tree
          ..write('$_plugin/notes.md', _changelog(held))
          ..remove(place)
          ..link(place, 'notes.md')
          ..git(['add', '--all'])
          ..gitAsGate(['commit', '--quiet', '--amend', '--message', 'tree']);
        mainStandsAt('HEAD');
        expect(await run(), 1);
        expect(ofChangelogs(), [startsWith('$place: `$place` is a symbolic')]);
      });

      test('to nothing is refused as much, where no other package has a '
          'changelog', () async {
        tree
          ..remove('$_core/$changelogFile')
          ..remove(place)
          ..link(place, 'nothing.md');
        expect(await run(), 1);
        expect(ofChangelogs(), [startsWith('$place: `$place` is a symbolic')]);
      });

      test('on the way to a changelog is refused as much', () async {
        Directory(p.join(tree.root.path, _plugin))
            .renameSync(p.join(tree.root.path, 'elsewhere'));
        tree
          ..link(_plugin, '../elsewhere')
          ..write(
            'elsewhere/$changelogFile',
            _changelog({
              ...held,
              '0.2.0': ['- b', '- new'],
            }),
          );
        expect(await run(), 1);
        expect(
          ofChangelogs(),
          contains(startsWith('$place: `$_plugin` is a symbolic')),
        );
      });
    });

    test('a filter of the machine\'s git shifts no line out of its '
        'section', () async {
      tree
        ..git(['config', 'filter.short.clean', 'sed 1,5d'])
        ..write('.git/info/attributes', '$place filter=short\n');
      write({
        ...held,
        '0.3.0': ['- c', '- c2', '- c3', '- c4', '- c5'],
        '0.2.0': ['- b', '- new'],
      });
      expect(await run(), 1);
      expect(
        ofChangelogs(),
        contains(contains('added under "## 0.2.0", and belongs under')),
      );
    });

    test('a package that declares no version fails with a line added, which '
        'can stand under none', () async {
      write({
        ...held,
        '0.3.0': ['- c', '- new'],
      });
      tree.write('$_plugin/pubspec.yaml', 'name: plugin\nversion: 1.0\n');
      expect(await run(), 1);
      expect(ofChangelogs(), [
        '$place: plugin declares no version for a line of it to stand under',
      ]);
    });

    test('nothing the machine\'s git, or the file\'s attributes, make of a '
        'diff hides a line', () async {
      for (final [name, value] in [
        ['color.ui', 'always'],
        ['diff.suppressBlankEmpty', 'true'],
        ['diff.external', 'true'],
        ['diff.words.textconv', 'true'],
        ['diff.words.binary', 'true'],
      ]) {
        tree.git(['config', name, value]);
      }
      tree.write('.gitattributes', '*.md diff=words\n');
      write({
        ...held,
        '0.2.0': ['- b', '- an', '- new'],
        '0.1.0': ['- a'],
      });
      expect(await run(), 1);
      expect(ofChangelogs(), [
        startsWith('$place:10: moved word for word'),
        startsWith('$place:11: added under "## 0.2.0"'),
      ]);
    });

    group('of main itself, where nothing is changed,', () {
      test('its last commit is read against the one before it: an entry that '
          'was right on its branch fails once a move of the pin was merged '
          'before it', () async {
        // The branch adds its entry while main declares what it does.
        write({
          ...held,
          '0.3.0': ['- c', '- new'],
        });
        expect(await run(), 0);
        // Main has moved on when the branch is merged into it.
        write({
          '0.4.0': ['- d'],
          ...held,
        }, version: '0.4.0');
        tree.commit();
        final before = commit();
        write({
          '0.4.0': ['- d'],
          ...held,
          '0.3.0': ['- c', '- new'],
        }, version: '0.4.0');
        tree.commit();
        mainStandsAt('HEAD');
        expect(await run(), 1);
        expect(
          said,
          contains(
            'gate: publish: HEAD is a commit of origin/main with no change '
            'made since, so the changelogs are read for the lines it added to '
            '$before, the commit before it',
          ),
        );
        expect(ofChangelogs(), [
          startsWith('$place:10: added under "## 0.3.0"'),
        ]);
        // A branch cut from it answers for its own lines alone.
        tree.write('code.dart', '');
        expect(await run(), 0);
        expect(ofChangelogs(), isEmpty);
      });

      test('a merge of a branch is read as all that it brings', () async {
        tree.git(['checkout', '--quiet', '-b', 'side']);
        write({
          ...held,
          '0.2.0': ['- b', '- new'],
        });
        tree
          ..commit()
          ..write('more.txt', '')
          ..commit()
          ..git(['checkout', '--quiet', 'work'])
          ..write('main.txt', '')
          ..commit();
        tree.gitAsGate([
          'merge',
          '--quiet',
          '--no-ff',
          '--message',
          'merge',
          'side',
        ]);
        mainStandsAt('HEAD');
        expect(await run(), 1);
        expect(ofChangelogs(), [
          startsWith('$place:10: added under "## 0.2.0"'),
        ]);
      });

      test('its first commit has none before it, which is said, whatever its '
          'message names', () async {
        tree.gitAsGate([
          'commit',
          '--quiet',
          '--amend',
          '--message',
          'tree\n\nparent ${'a' * 40}',
        ]);
        mainStandsAt('HEAD');
        expect(await run(), 0);
        expect(
          said,
          contains(
            'gate: publish: HEAD is the first commit of origin/main, so it '
            'added no line to a changelog that stood before it',
          ),
        );
      });
    });

    group('and fails where git cannot say what that is:', () {
      const untold =
          'gate: publish: what this change adds to a changelog cannot be '
          'told: ';

      /// A clone of the tree that holds the newest commit of [branch] alone,
      /// as a hosted run's checkout makes one unless it is asked for more.
      Directory shallowClone(String branch) {
        final clone = Directory.systemTemp.createTempSync('craft-gate-clone-');
        addTearDown(() => clone.deleteSync(recursive: true));
        tree.git([
          'clone',
          '--quiet',
          '--depth',
          '1',
          '--branch',
          branch,
          '${tree.root.uri}',
          clone.path,
        ]);
        return clone;
      }

      test('a commit before the last that is lost, where a first commit '
          'would pass', () async {
        tree
          ..write('more.txt', '')
          ..commit();
        mainStandsAt('HEAD');
        final before = tree.lose('HEAD^1');
        for (final what in ['gone', 'damaged']) {
          if (what == 'damaged') {
            tree.write(
              '.git/objects/${before.substring(0, 2)}/${before.substring(2)}',
              'no commit',
            );
          }
          expect(await run(), 1, reason: what);
          expect(
            said,
            contains(
              '${untold}HEAD is a commit of origin/main, and the commit before '
              'it, ${before.substring(0, 12)}, cannot be read here',
            ),
            reason: what,
          );
        }
      });

      test('a main that git holds and cannot read, which is not said to be no '
          'main', () async {
        for (final damaged in ['', 'no commit']) {
          tree.write('.git/refs/remotes/origin/main', damaged);
          expect(await run(), 1);
          expect(
            said,
            contains(
              '${untold}git cannot read refs/remotes/origin/main, and does not '
              'say that there is none',
            ),
          );
        }
      });

      test('a branch that git holds and cannot read, and one with no commit '
          'yet, each by its own name', () async {
        tree.write(tree.branchFile, '');
        expect(await run(), 1);
        expect(said, contains('${untold}git symbolic-ref HEAD did not answer'));
        tree.git(['symbolic-ref', 'HEAD', 'refs/heads/new']);
        expect(await run(), 1);
        expect(
          said,
          contains(
            '${untold}the branch HEAD is on has no commit yet to read against '
            'origin/main',
          ),
        );
      });

      test('a manifest of the commit read against that is lost, where one '
          'with no version would let an entry move back', () async {
        final base = '${commit()}[0-9a-f]+';
        write({
          '0.4.0': ['- d'],
          ...held,
          '0.3.0': [],
          '0.2.0': ['- c', '- b'],
        }, version: '0.4.0');
        tree.lose('HEAD:$_plugin/pubspec.yaml');
        expect(await run(), 1);
        expect(
          said,
          contains(
            matches(
              '^${untold}git show $base:$_plugin/pubspec.yaml did not '
              r'answer$',
            ),
          ),
        );
      });

      test('a folder of the commit read against that is lost, where one that '
          'holds no changelog would pass it as new', () async {
        final base = '${commit()}[0-9a-f]+';
        write({
          ...held,
          '0.2.0': ['- b', '- new'],
        });
        tree.lose('HEAD:$_plugin');
        expect(await run(), 1);
        expect(
          said,
          contains(
            matches('^${untold}git ls-tree $base -- $place did not answer\$'),
          ),
        );
      });

      test('a commit on the way to main that is lost, which is not said to be '
          'no commit in common', () async {
        for (final file in ['one.txt', 'two.txt']) {
          tree
            ..write(file, '')
            ..commit();
        }
        tree.lose('HEAD^1');
        expect(await run(), 1);
        expect(
          said,
          contains(
            '${untold}git rev-list --count HEAD refs/remotes/origin/main did '
            'not answer',
          ),
        );
      });

      test('a main whose commit is lost, which is not said to be no '
          'main', () async {
        tree
          ..write('more.txt', '')
          ..commit();
        mainStandsAt('HEAD');
        tree.git(['checkout', '--quiet', '--detach', 'HEAD^1']);
        tree.lose('refs/remotes/origin/main');
        expect(await run(), 1);
        expect(
          said,
          contains(
            '${untold}git rev-list --count HEAD refs/remotes/origin/main did '
            'not answer',
          ),
        );
      });

      test('a manifest that was a link, which declares no version of its '
          'own', () async {
        tree
          ..write('$_plugin/other.yaml', tree.textOf('$_plugin/pubspec.yaml'))
          ..remove('$_plugin/pubspec.yaml')
          ..link('$_plugin/pubspec.yaml', 'other.yaml')
          ..commit();
        mainStandsAt('HEAD');
        final base = commit();
        tree.remove('$_plugin/pubspec.yaml');
        write({
          '0.4.0': ['- d'],
          ...held,
        }, version: '0.4.0');
        expect(await run(), 1);
        expect(
          said,
          contains(
            '$untold$base holds something else than a file at '
            '$_plugin/pubspec.yaml',
          ),
        );
      });

      test('a changelog the index does not hold, of which git\'s diff tells '
          'nothing', () async {
        tree.git(['rm', '--quiet', '--cached', place]);
        write({
          ...held,
          '0.2.0': ['- b', '- new'],
        });
        expect(await run(), 1);
        expect(
          said,
          contains(
            '${untold}git\'s index does not hold $place, which the tree does: '
            'git add $place',
          ),
        );
      });

      test('a clone that holds no main', () async {
        tree.git(['update-ref', '-d', 'refs/remotes/origin/main']);
        expect(await run(), 1);
        expect(
          said,
          contains(
            '${untold}this clone holds no origin/main to read it against: '
            'git fetch origin main:refs/remotes/origin/main',
          ),
        );
      });

      test('a branch that shares no commit with main', () async {
        tree
          ..git(['checkout', '--quiet', '--orphan', 'alone'])
          ..write('more.txt', '')
          ..commit();
        expect(await run(), 1);
        expect(
          said,
          contains(
            '${untold}HEAD and origin/main have no commit in common here',
          ),
        );
      });

      test('a clone of main that holds its newest commit alone', () async {
        tree
          ..git(['branch', '-M', 'main'])
          ..write('more.txt', '');
        final before = commit();
        tree.commit();
        expect(await run(root: shallowClone('main')), 1);
        expect(
          said,
          contains(
            '${untold}HEAD is a commit of origin/main, and the commit before '
            'it, $before, cannot be read here: this clone holds only the newest '
            'commits: git fetch --unshallow',
          ),
        );
      });

      test('a clone of a branch that holds its newest commit and main\'s '
          'alone', () async {
        tree
          ..git(['branch', 'main'])
          ..write('more.txt', '')
          ..commit();
        final clone = shallowClone('work');
        final fetched = Process.runSync('git', [
          'fetch',
          '--quiet',
          '--depth',
          '1',
          'origin',
          'main:refs/remotes/origin/main',
        ], workingDirectory: clone.path);
        expect(fetched.exitCode, 0, reason: '${fetched.stderr}');
        expect(await run(root: clone), 1);
        expect(
          said,
          contains(
            '${untold}HEAD and origin/main have no commit in common here: this '
            'clone holds only the newest commits: git fetch --unshallow',
          ),
        );
      });
    });
  });
}
