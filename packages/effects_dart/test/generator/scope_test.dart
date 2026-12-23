import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../tool/generator/plan.dart';
import '../../tool/generator/refusal.dart';
import '../../tool/generator/scope.dart';
import '../support/workbench.dart';

void main() {
  group('the scope the generator reads from the package\'s own source', () {
    test('holds the public instance members of the engine, those of Object '
        'among them, and those a view of a reply has of its own, and no '
        'private one', () async {
      final GenerationScope scope = await readRepositoryScope();
      expect(
        scope.engineMembers,
        containsAll(<String>[
          'exec',
          'run',
          'props',
          'get',
          'set',
          'timings',
          'replay',
          'mcp',
          'hashCode',
          'toString',
          'runtimeType',
          'noSuchMethod',
        ]),
      );
      expect(
        scope.engineMembers.where((String n) => n.startsWith('_')),
        isEmpty,
      );
      expect(scope.objectMembers, <String>{
        '==',
        'hashCode',
        'runtimeType',
        'toString',
        'noSuchMethod',
      });
      expect(scope.viewMembers, <String>{'undescribed', 'json'});
    });

    test('holds the names the generated files import, and none a generated '
        'file declares, which the run writes itself', () async {
      final GenerationScope scope = await readRepositoryScope();
      expect(
        scope.importedNames,
        containsAll(<String>[
          'EffectsEngine',
          'GeneratedCommandEntry',
          'RunStep',
          'Vec2',
          'Vec3',
          'CraftColor',
          'JsonRepresentable',
          'String',
          'Object',
        ]),
      );
      // The sources import the generated item reference, as they do the method table.
      expect(scope.importedNames, isNot(contains('ItemReference')));
    });

    test('follows the source: a member added to the engine is in it', () async {
      final Directory root = Directory.systemTemp.createTempSync('scope-');
      addTearDown(() => root.deleteSync(recursive: true));
      void write(String name, String text) =>
          File(p.join(root.path, 'lib', 'src', name))
            ..parent.createSync(recursive: true)
            ..writeAsStringSync(text);
      write(
        'effects_engine.dart',
        'class EffectsEngine { void zap() {} int get glow => 1; static void shared() {} }',
      );
      write('command_entry.dart', 'class GeneratedCommandEntry {}');
      File(p.join(root.path, 'pubspec.yaml'))
          .writeAsStringSync('name: probe\n');
      File(p.join(root.path, '.dart_tool', 'package_config.json'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          '{"configVersion":2,"packages":[{"name":"probe","rootUri":"../","packageUri":"lib/","languageVersion":"3.14"}]}',
        );
      final GenerationScope scope = await readScope(root, sdkPath: dartSdkPath);
      expect(
        scope.engineMembers,
        containsAll(<String>['zap', 'glow', 'hashCode']),
      );
      expect(scope.engineMembers, isNot(contains('shared')));
      expect(scope.engineMembers, isNot(contains('exec')));
    });

    test('holds the calls written as extensions of the engine among its '
        'members, since an app calls them on it as any other', () async {
      final Directory root = Directory.systemTemp.createTempSync('scope-');
      addTearDown(() => root.deleteSync(recursive: true));
      void write(String name, String text) =>
          File(p.join(root.path, 'lib', 'src', name))
            ..parent.createSync(recursive: true)
            ..writeAsStringSync(text);
      write('effects_engine.dart', 'class EffectsEngine { void zap() {} }');
      write('command_entry.dart', 'class GeneratedCommandEntry {}');
      write(
        'beside.dart',
        'extension A on EffectsEngine { void export() {} void _hidden() {} }',
      );
      File(p.join(root.path, 'pubspec.yaml'))
          .writeAsStringSync('name: probe\n');
      File(p.join(root.path, '.dart_tool', 'package_config.json'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          '{"configVersion":2,"packages":[{"name":"probe","rootUri":"../","packageUri":"lib/","languageVersion":"3.14"}]}',
        );
      final GenerationScope scope = await readScope(root, sdkPath: dartSdkPath);
      expect(scope.engineMembers, containsAll(<String>['zap', 'export']));
      expect(scope.engineMembers, isNot(contains('_hidden')));
    });

    test('finds the public calls written as extensions of a class, in any '
        'folder of the sources, and none in the generated one', () async {
      final Directory root = Directory.systemTemp.createTempSync('scope-');
      addTearDown(() => root.deleteSync(recursive: true));
      void write(String name, String text) =>
          File(p.join(root.path, 'lib', 'src', name))
            ..parent.createSync(recursive: true)
            ..writeAsStringSync(text);
      write('effects_engine.dart', 'class EffectsEngine {}');
      write('command_entry.dart', 'class GeneratedCommandEntry {}');
      write(
        'beside.dart',
        'extension A on FooCommands { void open() {} int get size => 1; '
            'void _hidden() {} }',
      );
      write(
        'deep/more.dart',
        'extension B on FooCommands { void render() {} }',
      );
      write(
        'generated/foo_commands.dart',
        'extension C on FooCommands { void made() {} }',
      );
      File(p.join(root.path, 'pubspec.yaml'))
          .writeAsStringSync('name: probe\n');
      File(p.join(root.path, '.dart_tool', 'package_config.json'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          '{"configVersion":2,"packages":[{"name":"probe","rootUri":"../","packageUri":"lib/","languageVersion":"3.14"}]}',
        );
      final GenerationScope scope = await readScope(root, sdkPath: dartSdkPath);
      expect(scope.writtenCalls['FooCommands'], <String>{
        'open',
        'size',
        'render',
      });
    });

    test('is refused by name when the sources hold no engine', () async {
      final Directory root = Directory.systemTemp.createTempSync('scope-');
      addTearDown(() => root.deleteSync(recursive: true));
      for (final String name in <String>[
        'effects_engine.dart',
        'command_entry.dart',
      ]) {
        File(p.join(root.path, 'lib', 'src', name))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync('class Other {}');
      }
      File(p.join(root.path, 'pubspec.yaml'))
          .writeAsStringSync('name: probe\n');
      File(p.join(root.path, '.dart_tool', 'package_config.json'))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          '{"configVersion":2,"packages":[{"name":"probe","rootUri":"../","packageUri":"lib/","languageVersion":"3.14"}]}',
        );
      await expectLater(
        readScope(root, sdkPath: dartSdkPath),
        throwsA(
          isA<Refusal>().having(
            (Refusal r) => r.message,
            'message',
            "the analyzer finds no class $engineClass in the package's sources",
          ),
        ),
      );
    });
  });
}
