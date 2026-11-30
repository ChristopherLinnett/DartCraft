// A frame and an export send the keys the parent's SDKs send: read from the parent at the pinned
// commit, so a key the parent renames fails here by name, and not on a device. The Swift is read as
// the built parent's Swift package holds it; the Kotlin is compiled in the built parent, so its
// effects library's classes are read with the JDK's own `javap`.

import 'dart:convert';
import 'dart:io';

import 'package:craft_gate/craft_gate.dart';
import 'package:effects_dart/effects_dart.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/built_parent.dart';
import 'support/recording_transport.dart';
import 'support/workbench.dart';

/// The keys the parent's Swift call [function] writes into the request it makes: the quoted names
/// before the colons of the dictionary its `given(` is handed.
Set<String> keysOfSwift(String source, String function) {
  final RegExpMatch? call = RegExp(
    '$function.*?given\\(\\s*\\[(.*?)\\]\\s*[,)]',
    dotAll: true,
  ).firstMatch(source);
  if (call == null) {
    fail('the parent\'s Swift holds no `$function` that builds its request');
  }
  return <String>{
    for (final RegExpMatch key in RegExp(
      r'"(\w+)"\s*:',
    ).allMatches(call.group(1)!))
      key.group(1)!,
  };
}

/// The texts the method [method] loads, in what `javap -c -p` prints of its class: the keys a
/// Kotlin function that pairs each key with its value writes, since it loads no other text.
Set<String> keysOfKotlin(String disassembly, String method) {
  final RegExpMatch? body = RegExp(
    '^  [^\\n]* $method\\([^\\n]*\\n(.*?)\\n\\n',
    multiLine: true,
    dotAll: true,
  ).firstMatch(disassembly);
  if (body == null) {
    fail('the parent\'s Kotlin holds no `$method` that builds its request');
  }
  return <String>{
    for (final RegExpMatch key in RegExp(
      r'\bldc(?:_w)?\s+#\d+\s+// String (\w+)$',
      multiLine: true,
    ).allMatches(body.group(1)!))
      key.group(1)!,
  };
}

/// What `javap -c -p` prints of the class [className] of the parent's effects library, as the
/// built parent's Maven repository holds it at the pinned version, run on the JDK the machine's
/// Flutter builds with, which the gate's `android` stage needs as well.
Future<String> parentKotlinClass(String className) async {
  final Parent pin = Parent.read(workspaceRoot);
  final String library = 'effects-${pin.libraryVersion}.aar';
  final List<File> found = <File>[
    for (final FileSystemEntity entity in Directory(
      p.join(builtParent().path, builtParentMaven),
    ).listSync(recursive: true))
      if (entity is File && p.basename(entity.path) == library) entity,
  ];
  expect(found, hasLength(1), reason: 'the built parent holds no $library');
  final (FoundJdk? jdk, String? noJdk) = await findParentJdk(
    SystemShell(),
    directory: workspaceRoot,
  );
  if (jdk == null) {
    fail(noJdk!);
  }
  final Directory scratch = Directory.systemTemp.createTempSync('aar-');
  addTearDown(() => scratch.deleteSync(recursive: true));
  // An Android library holds its classes in a jar of their own inside it.
  final ProcessResult unpacked = await Process.run(
    p.join(jdk.path, 'bin', 'jar'),
    <String>['xf', found.single.path, 'classes.jar'],
    workingDirectory: scratch.path,
  );
  expect(unpacked.exitCode, 0, reason: '${unpacked.stderr}');
  final ProcessResult printed = await Process.run(
    p.join(jdk.path, 'bin', 'javap'),
    <String>[
      '-classpath',
      p.join(scratch.path, 'classes.jar'),
      '-c',
      '-p',
      className,
    ],
  );
  expect(printed.exitCode, 0, reason: '${printed.stderr}');
  return printed.stdout as String;
}

void main() {
  late String swift;

  setUpAll(() {
    if (runWithoutParent() == null) {
      swift = File(
        p.join(
          builtParent().path,
          builtParentSwiftPackage,
          'Sources/CraftBridgeEffects/EngineCalls.swift',
        ),
      ).readAsStringSync();
    }
  });

  /// The forms of the typed frame call, each asked for with every argument: they send one request.
  final Map<String, Future<Object?> Function(EffectsEngine)> frameForms =
      <String, Future<Object?> Function(EffectsEngine)>{
        'frameBytes': (EffectsEngine engine) => engine.frameBytes(
          comp: const ItemReference.id(1),
          time: 1,
          frame: 2,
          maxSide: 3,
          scale: 0.5,
          transparent: true,
        ),
        'frameRgba': (EffectsEngine engine) => engine.frameRgba(
          comp: const ItemReference.id(1),
          time: 1,
          frame: 2,
          maxSide: 3,
          scale: 0.5,
          transparent: true,
        ),
        'framePng': (EffectsEngine engine) => engine.framePng(
          comp: const ItemReference.id(1),
          time: 1,
          frame: 2,
          maxSide: 3,
          scale: 0.5,
          transparent: true,
        ),
        'frameImage': (EffectsEngine engine) async => (await engine.frameImage(
          comp: const ItemReference.id(1),
          time: 1,
          frame: 2,
          maxSide: 3,
          scale: 0.5,
          transparent: true,
        )).dispose(),
      };

  /// The keys each form of a frame of every argument sends, by the form's name.
  Future<Map<String, Set<String>>> frameKeys() async => <String, Set<String>>{
    for (final MapEntry<String, Future<Object?> Function(EffectsEngine)> form
        in frameForms.entries)
      form.key: await () async {
        final RecordingTransport transport = RecordingTransport();
        await form.value(EffectsEngine(transport));
        return transport.life.frames.single.keys.toSet();
      }(),
  };

  /// Holds every form of a frame to the keys [expected] names.
  Future<void> expectEveryFormSends(Set<String> expected) async {
    final Map<String, Set<String>> sent = await frameKeys();
    expect(sent.keys, frameForms.keys);
    sent.forEach((String form, Set<String> keys) {
      expect(keys, expected, reason: form);
    });
  }

  test('a frame in every form names every key the parent\'s Swift `frame` names, and no other', () async {
    await expectEveryFormSends(
      keysOfSwift(swift, r'public func frame\(\s*comp:'),
    );
  }, skip: runWithoutParent());

  test(
    'a frame in every form names every key the parent\'s Kotlin frame request '
    'names, and no '
    'other',
    () async {
      await expectEveryFormSends(
        keysOfKotlin(
          await parentKotlinClass(
            'io.github.christopherlinnett.craftbridge.effects.EffectsEngineKt',
          ),
          'frameRequest',
        ),
      );
    },
    skip: runWithoutParent(),
  );

  /// The keys a preview's `previewRequest` carries to the engine: the source's, and the three the core adds to each
  /// frame (`EnginePreviewRequests` in Kotlin and in Swift write them, and each is pinned there by its own test).
  Set<String> previewRequestKeys() {
    final Object? source = jsonDecode(
      utf8.decode(compositionSource(const ItemReference.id(1)).params),
    );
    return <String>{
      ...(source! as Map<String, Object?>).keys,
      'time',
      'width',
      'height',
    };
  }

  test(
    'a preview names every key the parent\'s Swift `previewRequest` names, and '
    'no other',
    () {
      expect(
        previewRequestKeys(),
        keysOfSwift(swift, r'public func previewRequest\('),
      );
    },
    skip: runWithoutParent(),
  );

  test('a preview names every key the parent\'s Kotlin `previewRequest` names, and '
      'no other', () async {
    // The one other text the method loads is its own name: the method the core's `EnginePreviewRequests` asks.
    expect(
      <String>{...previewRequestKeys(), 'previewRequest'},
      keysOfKotlin(
        await parentKotlinClass(
          'io.github.christopherlinnett.craftbridge.effects.EffectsEngine',
        ),
        r'previewRequest-\w+',
      ),
    );
  }, skip: runWithoutParent());

  test(
    'an export names the keys the parent\'s `export` names, and no other',
    () async {
      final RecordingTransport transport = RecordingTransport();
      await EffectsEngine(transport).export(
        comp: const ItemReference.id(1),
        output: '/c/out.mp4',
        format: RenderQueueAddFormat.h264,
      );
      expect(
        (transport.life.jobs.single).params.keys.toSet(),
        keysOfSwift(swift, r'func exportRequest\('),
      );
    },
    skip: runWithoutParent(),
  );

  test('the reader finds the keys of a Swift call, and fails on a call that '
      'is not there', () {
    const String source = '''
public func frame(comp: ItemReference? = nil, at time: Double? = nil) {
    try await frame(
        params: given([
            "comp": comp?.jsonValue,
            "time": time?.jsonValue,
            "frame": frameNumber.map { .number(Double(\$0)) },
        ]),
        format: format
    )
}
''';
    expect(keysOfSwift(source, r'public func frame\(\s*comp:'), <String>{
      'comp',
      'time',
      'frame',
    });
    expect(
      () => keysOfSwift(source, r'func other\('),
      throwsA(isA<TestFailure>()),
    );
  });

  test('the reader finds the texts a Kotlin method loads, and no other '
      'method\'s, and fails on a method that is not there', () {
    const String disassembly = '''
  private static final java.lang.String frameRequest(java.lang.Double, java.lang.Long);
    Code:
       0: iconst_2
      10: ldc           #23                 // String comp
      13: invokestatic  #29                 // Method kotlin/TuplesKt.to:(Ljava/lang/Object;Ljava/lang/Object;)Lkotlin/Pair;
      20: ldc_w         #310                // String maxSide
      30: invokestatic  #74                 // Method fields:([Lkotlin/Pair;)Lio/github/JSONValue\$Object;

  private static final java.lang.String previewRequest(java.lang.Double);
    Code:
       0: ldc           #31                 // String time
''';
    expect(keysOfKotlin(disassembly, 'frameRequest'), <String>{
      'comp',
      'maxSide',
    });
    expect(
      () => keysOfKotlin(disassembly, 'other'),
      throwsA(isA<TestFailure>()),
    );
  });
}
