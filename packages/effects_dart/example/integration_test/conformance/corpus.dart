// The conformance corpus as Dart reads it: `conformance/effects/corpus.toml` of the parent at the
// pin, parsed by the `toml` package and never copied into this repository. The model refuses what the
// parent's three runners refuse (`corpus.rs`, `Corpus.swift`, `Corpus.kt`): a key or a kind it does
// not read is refused, never ignored, so a check the corpus gains cannot go unrun here, and so is a
// corpus whose scenarios could not be named, run or checked, which would pass having held nothing. It
// imports no Flutter library, so the host's tests and the integration tests on a device read the
// corpus with one reader.

import 'dart:convert';

import 'package:toml/toml.dart';

import 'corpus_files.dart';

/// The corpus is not one this runner can read, or holds what it would otherwise ignore.
final class CorpusRefusal implements Exception {
  /// A refusal that says [message].
  const CorpusRefusal(this.message);

  /// What is wrong, naming its place in the corpus.
  final String message;

  @override
  String toString() => message;
}

/// A table of the corpus whose every key must be read: [done] refuses the table when one was not.
final class _Table {
  _Table(Object? value, this.where) : _fields = _fieldsOf(value, where);

  static Map<String, Object?> _fieldsOf(Object? value, String where) {
    if (value is! Map<String, Object?>) {
      throw CorpusRefusal('$where is no table');
    }
    return Map<String, Object?>.of(value);
  }

  _Table._(this._fields, this.where);

  /// The table, its place said with [name] too: a place in a list tells nobody which of a corpus's
  /// scenarios a refusal is about.
  _Table named(String name) => _Table._(_fields, '$where ($name)');

  /// Where the table is in the corpus, which every refusal names.
  final String where;
  final Map<String, Object?> _fields;

  /// The key as a [T], or null when the table has none.
  T? maybe<T>(String key) {
    if (!_fields.containsKey(key)) return null;
    final Object? value = _fields.remove(key);
    if (value is T) return value;
    throw CorpusRefusal('$where: `$key` is not a ${_wordsFor<T>()}');
  }

  /// The key as a [T], refused when the table has none.
  T take<T>(String key) =>
      maybe<T>(key) ?? (throw CorpusRefusal('$where: `$key` is missing'));

  /// The key as a JSON value, or null when the table has none.
  Object? json(String key) => _fields.containsKey(key)
      ? _jsonOf(_fields.remove(key), '$where/$key')
      : null;

  /// The key as a whole number of at least 0, or null when the table has none.
  int? count(String key) {
    final int? value = maybe<int>(key);
    if (value != null && value < 0) {
      throw CorpusRefusal('$where: `$key` is $value, and counts from 0');
    }
    return value;
  }

  /// The key as a whole number of at least 0, refused when the table has none.
  int takeCount(String key) =>
      count(key) ?? (throw CorpusRefusal('$where: `$key` is missing'));

  /// The key as a level of an 8-bit channel, or null when the table has none.
  int? level(String key) {
    final int? value = count(key);
    if (value != null && value > 255) {
      throw CorpusRefusal(
        '$where: `$key` is $value, and a level is 255 at most',
      );
    }
    return value;
  }

  /// The key as a list of text, or none when the table has none.
  List<String> texts(String key) => <String>[
    for (final (int index, Object? item)
        in (maybe<List<Object?>>(key) ?? const <Object?>[]).indexed)
      item is String
          ? item
          : throw CorpusRefusal('$where/$key[$index] is not text'),
  ];

  /// The key as a list of text, refused when the table has none.
  List<String> takeTexts(String key) => _fields.containsKey(key)
      ? texts(key)
      : throw CorpusRefusal('$where: `$key` is missing');

  /// The key as a table of text by name, or none when the table has none.
  Map<String, String> textsByName(String key) {
    final _Table? named = table(key);
    return <String, String>{
      if (named != null)
        for (final MapEntry<String, Object?> entry in named._fields.entries)
          entry.key: entry.value is String
              ? entry.value! as String
              : throw CorpusRefusal('${named.where}/${entry.key} is not text'),
    };
  }

  /// The tables an array of tables holds under [key], each named by its place.
  List<_Table> tables(String key) => <_Table>[
    for (final (int index, Object? item)
        in (maybe<List<Object?>>(key) ?? const <Object?>[]).indexed)
      _Table(item, '$where/$key[$index]'),
  ];

  /// The key as one table, or null when the table has none.
  _Table? table(String key) => _fields.containsKey(key)
      ? _Table(_fields.remove(key), '$where/$key')
      : null;

  /// What the table's `kind` names among [kinds], refused when it names none of them.
  K kind<K extends Enum>(List<K> kinds) {
    final String name = take<String>('kind');
    for (final K kind in kinds) {
      if (kind.name == name) return kind;
    }
    throw CorpusRefusal('$where: the runner does not read the kind `$name`');
  }

  /// Refuses the table when a key of it was never read.
  void done() {
    if (_fields.isEmpty) return;
    final String key = (_fields.keys.toList()..sort()).first;
    throw CorpusRefusal('$where: the runner does not read the key `$key`');
  }
}

String _wordsFor<T>() => switch (T) {
  const (String) => 'text',
  const (int) => 'whole number',
  const (bool) => 'bool',
  const (num) => 'number',
  const (List<Object?>) => 'list',
  _ => '$T',
};

/// [path] as a refusal quotes it, when it is not a path below the folder it is relative to.
String? _outside(String path) =>
    path
        .split('/')
        .any((String part) => part.isEmpty || part == '.' || part == '..')
    ? '"$path"'
    : null;

/// Whether [path], one a step names, says [containerMarker] elsewhere than as its whole first part. Only
/// there do the parent's runners take it to one place: its desktop's writes the folder's path in place
/// of the marker and its phones' write `.`, so any other is a file the one does not find and the others
/// may find beside the folder.
bool _marksElsewhere(String path) {
  final List<String> parts = path.split('/');
  return parts
      .skip(parts.first == containerMarker ? 1 : 0)
      .any((String part) => part.contains(containerMarker));
}

/// [text] as a JSON string literal: the one way a pointer or a name is written in a refusal or a
/// failure, as the parent's runners write it, which is as its desktop runner's `serde_json` writes one
/// and `jsonEncode` writes too, a slash and every scalar past ASCII left as they are.
String literal(String text) => jsonEncode(text);

/// The order of [one] and [other] by their Unicode scalars, the order the parent's runners take names
/// in. Dart's own order of text is that of UTF-16 code units, which puts a scalar past U+FFFF before
/// U+E000.
int compareScalars(String one, String other) {
  final List<int> these = one.runes.toList();
  final List<int> those = other.runes.toList();
  for (int place = 0; place < these.length && place < those.length; place++) {
    if (these[place] != those[place]) return these[place] - those[place];
  }
  return these.length - those.length;
}

/// A `~` in a token that neither `0` nor `1` follows, which RFC 6901 allows nowhere.
final RegExp _strayTilde = RegExp('~(?![01])');

/// The reference tokens [pointer] names (RFC 6901), in order, each with its escapes read: the one
/// parser of a pointer here, which the corpus is refused by and the runner reads an answer with. The
/// empty pointer names the whole document and has none; any other starts with a slash, and each
/// slash begins a token. In a token a `~` stands only in `~0`, a tilde, and `~1`, a slash, and `~1` is
/// read first, as RFC 6901 §4 orders it, so `~01` is `~1`. A slash and a tilde are ASCII, never half
/// of a UTF-16 pair, so the text parts at them where its scalars do: a slash a combining mark follows
/// still begins a token.
///
/// Throws a [CorpusRefusal] naming the pointer and why RFC 6901 refuses it, in the parent's runners'
/// words.
List<String> pointerTokens(String pointer) {
  if (pointer.isEmpty) return const <String>[];
  CorpusRefusal refused(String why) =>
      CorpusRefusal('${literal(pointer)} is no RFC 6901 pointer: $why');
  if (!pointer.startsWith('/')) {
    throw refused('it neither is empty nor starts with a slash');
  }
  final List<String> tokens = <String>[];
  for (final String token in pointer.substring(1).split('/')) {
    if (_strayTilde.hasMatch(token)) {
      throw refused('a ~ in it is followed by neither 0 nor 1');
    }
    tokens.add(token.replaceAll('~1', '/').replaceAll('~0', '~'));
  }
  return tokens;
}

/// Why RFC 6901 refuses [pointer], in [pointerTokens]' words, or null when it allows it.
String? pointerRefusal(String pointer) {
  try {
    pointerTokens(pointer);
    return null;
  } on CorpusRefusal catch (refusal) {
    return refusal.message;
  }
}

/// The table the TOML [text] holds, which a refusal calls [what].
Map<String, Object?> _tomlOf(String text, String what) {
  try {
    return TomlDocument.parse(text).toMap();
  } on Exception catch (error) {
    throw CorpusRefusal('$what is no TOML: $error');
  }
}

/// The rows of the table [name] of [rules], the text of [rulesFile].
///
/// Throws a [CorpusRefusal] for a table that holds no row, and for a row that lacks a key of [keys] or
/// holds one of neither them nor [optional].
List<Map<String, Object?>> ruleRows(
  String rules,
  String name, {
  required Set<String> keys,
  Set<String> optional = const <String>{},
}) {
  final Object? rows = _tomlOf(rules, rulesFile)[name];
  if (rows is! List<Object?> || rows.isEmpty) {
    throw CorpusRefusal('$rulesFile: the table `$name` holds nothing');
  }
  return <Map<String, Object?>>[
    for (final (int index, Object? row) in rows.indexed)
      if (row is Map<String, Object?> &&
          keys.every(row.containsKey) &&
          row.keys.every(
            (String key) => keys.contains(key) || optional.contains(key),
          ))
        row
      else
        throw CorpusRefusal(
          '$rulesFile/$name[$index] is no row this runner reads: $row',
        ),
  ];
}

/// A failure a step can answer inside its output: a row of the table `failure` of [rulesFile], which
/// every runner reads as it runs.
final class ReportedFailure {
  const ReportedFailure._({required this.reports, required this.fields});

  /// The failures [rules], the text of [rulesFile], names, in its order.
  static List<ReportedFailure> listIn(String rules) => <ReportedFailure>[
    for (final (int index, Map<String, Object?> row) in ruleRows(
      rules,
      'failure',
      keys: const <String>{'reports', 'fields'},
    ).indexed)
      ReportedFailure._read(_Table(row, '$rulesFile/failure[$index]')),
  ];

  factory ReportedFailure._read(_Table table) {
    final ReportedFailure failure = ReportedFailure._(
      reports: table.textsByName('reports'),
      fields: table.takeTexts('fields'),
    );
    for (final String pointer in <String>[
      ...failure.reports.keys,
      ...failure.fields,
    ]) {
      if (pointerRefusal(pointer) case final String why) {
        throw CorpusRefusal('${table.where}: $why');
      }
    }
    return failure;
  }

  /// What an answer that reports the failure holds, by pointer: `string`, any text; `any`, any value
  /// at all; and anything else, the value of that canonical text.
  final Map<String, String> reports;

  /// The failure's own fields, by pointer, a `*` standing for any index of a list.
  final List<String> fields;
}

/// The ids of the scenarios the plug-in runs, in the order the corpus's [text] has them, counted from
/// the TOML document itself: not through the model or its filter, so a scenario either of them loses
/// is told by the difference.
List<String> pluginScenarioIds(String text) => <String>[
  if (TomlDocument.parse(text).toMap()['scenario']
      case final List<Object?> tables)
    for (final Object? table in tables)
      if (table case {'id': final String id} && final Map<Object?, Object?> held
          when held['sides'] != 'oracle')
        id,
];

/// The JSON value a TOML value is. A date or a time, which JSON has no value for, is refused: the
/// corpus holds none.
Object? _jsonOf(Object? value, String where) => switch (value) {
  String() || bool() || int() => value,
  double() when value.isFinite => value,
  final Map<Object?, Object?> table => <String, Object?>{
    for (final MapEntry<Object?, Object?> entry in table.entries)
      '${entry.key}': _jsonOf(entry.value, '$where/${entry.key}'),
  },
  final List<Object?> items => <Object?>[
    for (final (int index, Object? item) in items.indexed)
      _jsonOf(item, '$where[$index]'),
  ],
  _ => throw CorpusRefusal(
    '$where holds a TOML value JSON has none for: $value',
  ),
};

/// Which sides run a scenario.
enum Sides {
  /// The oracle and the plug-in both run it.
  both,

  /// The oracle alone runs it.
  oracle,

  /// The plug-in alone runs it.
  plugin;

  /// Whether the plug-in side, the one a phone runs, takes part.
  bool get runsPlugin => this != oracle;

  /// Whether the oracle, the desktop's side, takes part.
  bool get runsOracle => this != plugin;
}

/// The corpus: its scenarios, in the order the file has them.
final class Corpus {
  const Corpus._(this.scenarios);

  /// The corpus the TOML [text] holds, as [Corpus.read] reads it with [figures].
  ///
  /// Throws a [CorpusRefusal] for text that is no TOML, and where [Corpus.read] does.
  factory Corpus.parse(
    String text, {
    Map<String, Object?> figures = const <String, Object?>{},
  }) => Corpus.read(_tomlOf(text, 'the corpus'), figures: figures);

  /// The corpus the TOML [document] holds, each figure of the pinned engine it names given its value
  /// in [figures].
  ///
  /// Throws a [CorpusRefusal] for a key or a kind the runner does not read, and, naming every one, for
  /// what makes the corpus unusable: no scenario, one no failure could name, a step a side cannot run,
  /// an expectation that does not state exactly one thing, a check of a step that is not there, or a
  /// path that leaves the folder or says where it is elsewhere than at its start.
  factory Corpus.read(
    Map<String, Object?> document, {
    Map<String, Object?> figures = const <String, Object?>{},
  }) {
    final _Table table = _Table(document, 'the corpus');
    final List<Scenario> scenarios = <Scenario>[
      for (final _Table scenario in table.tables('scenario'))
        Scenario._read(scenario, figures),
    ];
    table.done();
    final Set<String> ids = <String>{};
    final List<String> problems = <String>[
      if (scenarios.isEmpty) 'the corpus holds no scenario',
      for (final Scenario scenario in scenarios) ...<String>[
        if (scenario.id.trim().isEmpty || !ids.add(scenario.id))
          'scenario id "${scenario.id}" is empty or repeated: every failure names its scenario by id',
        ...scenario._problems(),
      ],
    ];
    if (problems.isNotEmpty) throw CorpusRefusal(problems.join('\n'));
    return Corpus._(scenarios);
  }

  /// The scenarios, in the order the file has them.
  final List<Scenario> scenarios;
}

/// One scenario: its steps, and what to check after them.
final class Scenario {
  const Scenario._({
    required this.id,
    required this.title,
    required this.sides,
    required this.fixtures,
    required this.steps,
    required this.expects,
    required this.sames,
    required this.compares,
    required this.folders,
  });

  factory Scenario._read(_Table listed, Map<String, Object?> figures) {
    final String id = listed.take<String>('id');
    final _Table table = listed.named(id);
    final Scenario scenario = Scenario._(
      id: id,
      title: table.take<String>('title'),
      sides: switch (table.maybe<String>('sides')) {
        null => Sides.both,
        final String name => Sides.values.firstWhere(
          (Sides sides) => sides.name == name,
          orElse: () => throw CorpusRefusal(
            '${table.where}: the runner does not read the sides `$name`',
          ),
        ),
      },
      fixtures: <Fixture>[
        for (final _Table fixture in table.tables('fixture'))
          Fixture._read(fixture),
      ],
      steps: <Step>[
        for (final _Table step in table.tables('step')) Step._read(step),
      ],
      expects: <Expect>[
        for (final _Table expect in table.tables('expect'))
          Expect._read(expect, figures),
      ],
      sames: <Same>[
        for (final _Table same in table.tables('same')) Same._read(same),
      ],
      compares: <Compare>[
        for (final _Table compare in table.tables('compare'))
          Compare._read(compare),
      ],
      folders: <Folder>[
        for (final _Table folder in table.tables('folder'))
          Folder._read(folder),
      ],
    );
    table.done();
    return scenario;
  }

  /// The plan's identifier (`T5`), which every failure names.
  final String id;

  /// What the scenario shows, in a line.
  final String title;

  /// Which sides run it.
  final Sides sides;

  /// Files put in the folder before the first step.
  final List<Fixture> fixtures;

  /// The steps, in the order they run.
  final List<Step> steps;

  /// Values the step outputs must hold.
  final List<Expect> expects;

  /// Outputs the two sides must print alike: the oracle's, so held on the desktop.
  final List<Same> sames;

  /// Files the sides must hold alike, the oracle's against the plug-in's: a phone holds only that
  /// each is there and holds something.
  final List<Compare> compares;

  /// The names the folders must hold.
  final List<Folder> folders;

  /// What makes the scenario one that could not be run or checked as it reads, each as the desktop
  /// runner says it, the first being the one every runner refuses the scenario for.
  Iterable<String> _problems() sync* {
    for (final Expect expect in expects) {
      if (expect.refusal case final String why) {
        yield '$id: the expectation of step ${expect.step}: $why';
      }
    }
    if (steps.isEmpty) yield '$id: no step';
    for (final (int index, Step step) in steps.indexed) {
      for (final String problem in step._problems(sides)) {
        yield '$id: step $index $problem';
      }
      for (final (int place, Call call) in step.calls.indexed) {
        final bool afterRequest =
            place > 0 && step.calls[place - 1] is RequestCall;
        if (_refusalOf(call, afterRequest: afterRequest)
            case final String why) {
          yield '$id: step $index, call $place: $why';
        }
      }
    }
    for (final Expect expect in expects) {
      final String place = 'the expectation of step ${expect.step}';
      if (pointerRefusal(expect.pointer) case final String why) {
        yield '$id: $place: $why';
      }
      if (expect.contains?.isEmpty ?? false) {
        yield '$id: $place: `contains` is empty, which every string holds';
      }
    }
    for (final Same same in sames) {
      for (final String pointer in same.pointers) {
        if (pointerRefusal(pointer) case final String why) {
          yield '$id: the comparison of step ${same.step}: $why';
        }
      }
    }
    for (final Expect expect in expects) {
      if (expect.step >= steps.length) {
        yield '$id: an expectation reads step ${expect.step}, but the scenario has ${steps.length} '
            'steps';
      }
    }
    for (final Same same in sames) {
      if (same.step >= steps.length) {
        yield '$id: a comparison reads step ${same.step}, but the scenario has ${steps.length} steps';
      }
    }
    if (sames.isNotEmpty && sides != Sides.both) {
      yield "$id: a comparison of the two sides' output needs a scenario that runs on both";
    }
    for (final String path in <String>[
      for (final Fixture fixture in fixtures) ...<String>[
        fixture.from,
        fixture.to,
      ],
      for (final Step step in steps) ...step._paths,
      for (final Compare compare in compares) ...<String>[
        compare.actual,
        compare.reference,
      ],
    ]) {
      if (_outside(path) case final String quoted) {
        yield "$id: $quoted must be a relative path that stays in the scenario's folder";
      }
    }
    for (final Step step in steps) {
      for (final String path in step._paths.where(_marksElsewhere)) {
        yield '$id: "$path" may say `$containerMarker` only as its whole first part';
      }
    }
    for (final Folder folder in folders) {
      if (folder.path == '.') continue;
      if (_outside(folder.path) case final String quoted) {
        yield "$id: $quoted must be `.` or a relative path that stays in the scenario's folder";
      }
    }
  }

  @override
  String toString() => '$id: $title';
}

/// A file a scenario starts with.
final class Fixture {
  const Fixture._({
    required this.from,
    required this.to,
    required this.namesContainer,
  });

  factory Fixture._read(_Table table) {
    final Fixture fixture = Fixture._(
      from: table.take<String>('from'),
      to: table.take<String>('to'),
      namesContainer: table.maybe<bool>('names_container') ?? false,
    );
    table.done();
    return fixture;
  }

  /// Relative to the corpus file's folder.
  final String from;

  /// Relative to the scenario's folder.
  final String to;

  /// The file's text says `<container>` where the scenario's folder goes.
  final bool namesContainer;
}

/// How the plug-in's app is built for one step.
final class Host {
  const Host._({required this.plugins, required this.gpu});

  factory Host._read(_Table table) {
    final Host host = Host._(
      plugins: table.maybe<String>('plugins'),
      gpu: table.maybe<bool>('gpu') ?? false,
    );
    table.done();
    return host;
  }

  /// The plug-in folder the app names, relative to the scenario's folder, which `<container>` at its
  /// start is too; plug-ins are off without one.
  final String? plugins;

  /// The app is handed the GPU.
  final bool gpu;

  /// Whether it asks for anything of the plug-in's app.
  bool get builds => gpu || plugins != null;
}

/// One step: the calls the plug-in makes to do what the oracle's invocation does.
final class Step {
  const Step._({
    required this.args,
    required this.fails,
    required this.underWay,
    required this.stdin,
    required this.host,
    required this.calls,
  });

  factory Step._read(_Table table) {
    final _Table? host = table.table('host');
    final Step step = Step._(
      args: table.texts('args'),
      fails: table.maybe<bool>('fails') ?? false,
      underWay: table.count('under_way') ?? 0,
      stdin: table.texts('stdin'),
      host: host == null ? null : Host._read(host),
      calls: <Call>[
        for (final _Table call in table.tables('call')) Call._read(call),
      ],
    );
    table.done();
    return step;
  }

  /// What the oracle is started with, which a phone does not run.
  final List<String> args;

  /// The oracle ends the step with a failure status, which a phone has none of.
  final bool fails;

  /// How many background tasks the plug-in's calls leave under way, each of which the desktop's
  /// runner holds until it has recorded what an app reads meanwhile. A phone records nothing and lets
  /// them run on.
  final int underWay;

  /// Lines `mcp` answers.
  final List<String> stdin;

  /// How the plug-in's app is built for the step, when the step says.
  final Host? host;

  /// The calls the plug-in makes, in order.
  final List<Call> calls;

  /// The paths the step names inside the scenario's folder.
  List<String> get _paths => <String>[
    ?host?.plugins,
    for (final Call call in calls)
      ...switch (call) {
        RequestCall(:final Map<String, String> files) => files.values,
        FrameCall(:final String out) => <String>[out],
        McpCall() => const <String>[],
      },
  ];

  /// What makes the step one that [sides] could not run as it reads.
  Iterable<String> _problems(Sides sides) sync* {
    if (sides.runsOracle && args.isEmpty) {
      yield 'has no `args` for the oracle';
    }
    if (sides.runsPlugin && calls.isEmpty) {
      yield 'has no `call` for the plug-in';
    }
    if (!sides.runsPlugin && calls.isNotEmpty) {
      yield 'has a `call`, but the scenario runs on the oracle alone';
    }
    if (!sides.runsPlugin && (host?.builds ?? false)) {
      yield 'has a `host`, but the scenario runs on the oracle alone';
    }
    if (!sides.runsPlugin && underWay > 0) {
      yield 'leaves tasks under way, but the scenario runs on the oracle alone';
    }
    if (!sides.runsOracle && fails) {
      yield 'says the command line fails, but the scenario does not run on it';
    }
    if (!sides.runsOracle && args.isNotEmpty) {
      yield 'has `args`, but the scenario runs on the plug-in alone';
    }
    for (final Call call in calls) {
      if (call case RequestCall(progress: Stop(:final double cancelAt))
          when !(cancelAt > 0 && cancelAt <= 1)) {
        yield 'cancels at $cancelAt, which must be a fraction of the frames above 0 and up to 1';
      }
    }
  }
}

/// How a call that reports progress is stopped: the listener asks to stop once this fraction of the
/// frames is done, and without one the call runs to its end.
final class Stop {
  const Stop._(this.cancelAt);

  factory Stop._read(_Table table) {
    final Stop stop = Stop._(table.maybe<num>('cancel_at')?.toDouble());
    table.done();
    return stop;
  }

  /// The fraction of the frames at which the listener stops the call, if it does.
  final double? cancelAt;

  /// Whether the listener stops the call at [done] of [total] frames. A call that has not said how
  /// many frames it has is not stopped, since half of nothing is no place to stop at.
  bool stops({required int done, required int total}) {
    final double? at = cancelAt;
    return at != null && total > 0 && done >= at * total;
  }
}

/// A frame's format: PNG as the engine encodes it, or straight 8-bit RGBA written out as a PNG.
enum FrameFormat {
  /// PNG, as the engine encodes it.
  png,

  /// Rows of straight 8-bit RGBA.
  rgba8,
}

/// One call on the plug-in's app.
sealed class Call {
  const Call();

  factory Call._read(_Table table) {
    final Call call = switch (table.kind(_CallKind.values)) {
      _CallKind.request => RequestCall._read(table),
      _CallKind.frame => FrameCall._read(table),
      _CallKind.mcp => const McpCall._(),
    };
    table.done();
    return call;
  }
}

enum _CallKind { request, frame, mcp }

/// A request of the engine's method table, with the files whose text it takes as parameters, and the
/// way its progress is heard when it reports any.
final class RequestCall extends Call {
  const RequestCall._({
    required this.method,
    required this.params,
    required this.files,
    required this.progress,
    required this.fromAnswer,
  });

  factory RequestCall._read(_Table table) {
    final _Table? progress = table.table('progress');
    return RequestCall._(
      method: table.take<String>('method'),
      params: table.json('params') ?? const <String, Object?>{},
      files: table.textsByName('files'),
      progress: progress == null ? null : Stop._read(progress),
      fromAnswer: table.textsByName('from_answer'),
    );
  }

  /// The method of the engine's method table.
  final String method;

  /// The parameters, with `<container>` where the scenario's folder goes.
  final Object? params;

  /// The parameter each file's text is written into, and the file it is read from, relative to the
  /// scenario's folder, which `<container>` in its path is too.
  final Map<String, String> files;

  /// How the call's progress is heard, when it reports any.
  final Stop? progress;

  /// The parameter each reference the call takes from the answer of the request just before it in
  /// its step is sent as, and its pointer (RFC 6901) in that answer: the corpus's `from_answer`.
  final Map<String, String> fromAnswer;
}

/// Why the parent's runners refuse [call] when they read the corpus, where [afterRequest] says
/// whether the call just before it in its step is a request, or null when they take it: the first of
/// three, in their words, as the parent's corpus says of `from_answer` (its header, and the file of
/// its cases beside it). A call takes from an answer only straight after a request, so no runner tells
/// while it runs which call answered last. An argument's name is ASCII: a top key of its `params`, its
/// `from_answer` and its `files`, the first outside ASCII in the order of its scalars named, since a
/// platform that compares text by canonical equivalence takes two spellings of an accent for one name;
/// a key inside an argument's value is data. And a pointer it takes from an answer by is one RFC 6901
/// allows, the first that is not in the order of the names, so none is met, or read as a key that holds
/// its text, while a step runs.
String? _refusalOf(Call call, {required bool afterRequest}) {
  final (
    String said,
    Object? params,
    Map<String, String> taking,
    Map<String, String> files,
  ) = switch (call) {
    RequestCall(
      :final String method,
      :final Object? params,
      :final Map<String, String> fromAnswer,
      :final Map<String, String> files,
    ) =>
      (method, params, fromAnswer, files),
    FrameCall(:final Object? params) => (
      'frame',
      params,
      const <String, String>{},
      const <String, String>{},
    ),
    McpCall() => ('', null, const <String, String>{}, const <String, String>{}),
  };
  if (!afterRequest && taking.isNotEmpty) {
    return '`$said`: a call takes from an answer only straight after a request';
  }
  final List<String> outsideASCII =
      <String>[
            if (params case final Map<Object?, Object?> fields)
              for (final Object? name in fields.keys) '$name',
            ...taking.keys,
            ...files.keys,
          ]
          .where((String name) => name.runes.any((int scalar) => scalar > 0x7F))
          .toList()
        ..sort(compareScalars);
  if (outsideASCII.isNotEmpty) {
    return '`$said`: the parameter name ${literal(outsideASCII.first)} is not ASCII';
  }
  for (final MapEntry<String, String> taken
      in taking.entries.toList()
        ..sort((a, b) => compareScalars(a.key, b.key))) {
    if (pointerRefusal(taken.value) case final String why) {
      return '`$said`: the parameter ${literal(taken.key)}: $why';
    }
  }
  return null;
}

/// A frame, written to [out].
final class FrameCall extends Call {
  const FrameCall._({
    required this.params,
    required this.format,
    required this.out,
  });

  factory FrameCall._read(_Table table) {
    final String format = table.take<String>('format');
    return FrameCall._(
      params: table.json('params') ?? const <String, Object?>{},
      format: FrameFormat.values.firstWhere(
        (FrameFormat known) => known.name == format,
        orElse: () => throw CorpusRefusal(
          '${table.where}: the runner does not read the format `$format`',
        ),
      ),
      out: table.take<String>('out'),
    );
  }

  /// The frame's request.
  final Object? params;

  /// How the frame is written.
  final FrameFormat format;

  /// The file the frame is written to, relative to the scenario's folder, which `<container>` in its
  /// path is too.
  final String out;
}

/// Every line of the step's input, each reply a document of the output.
final class McpCall extends Call {
  const McpCall._();
}

/// The value at a pointer (RFC 6901) in the JSON document a step printed equals [equals], holds [length]
/// items, or is a text that holds [contains]: the corpus states exactly one of the three. A figure of the
/// pinned engine may stand for either of the first two by its name, and its value takes its place as the
/// corpus is read, so no check of a step knows of a figure.
final class Expect {
  const Expect._({
    required this.step,
    required this.output,
    required this.pointer,
    required this.equals,
    required this.length,
    required this.contains,
    required this.refusal,
  });

  factory Expect._read(_Table table, Map<String, Object?> figures) {
    final int step = table.takeCount('step');
    final int output = table.count('output') ?? 0;
    final String pointer = table.take<String>('pointer');
    final Object? equals = table.json('equals');
    final String? equalsFigure = table.maybe<String>('equals_figure');
    final int? length = table.count('length');
    final String? lengthFigure = table.maybe<String>('length_figure');
    final String? contains = table.maybe<String>('contains');
    table.done();
    final String? figure = equalsFigure ?? lengthFigure;
    final Object? value = figures[figure];
    final String? refusal;
    if (<Object?>[
          equals,
          equalsFigure,
          length,
          lengthFigure,
          contains,
        ].nonNulls.length !=
        1) {
      refusal = 'it needs exactly one of `equals`, `equals_figure`, `length`, `length_figure` and `contains`';
    } else if (figure != null && value == null) {
      refusal = 'no figure of the pin is named ${literal(figure)}';
    } else if (lengthFigure != null && !(value is int && value >= 0)) {
      refusal = 'the figure ${literal(lengthFigure)} is no number of items';
    } else {
      refusal = null;
    }
    return Expect._(
      step: step,
      output: output,
      pointer: pointer,
      equals: equalsFigure == null ? equals : value,
      length: value is int && lengthFigure != null ? value : length,
      contains: contains,
      refusal: refusal,
    );
  }

  /// Why the corpus is refused for what the expectation states, or null when it states one thing.
  final String? refusal;

  /// The step whose output is read, from 0.
  final int step;

  /// Which document of the step's output, from 0: `mcp` prints one per reply.
  final int output;

  /// Where in the document the value sits.
  final String pointer;

  /// What the value must equal, when the expectation names a value, which is never JSON's `null`:
  /// TOML has none.
  final Object? equals;

  /// How many items the value must hold, when the expectation names a count.
  final int? length;

  /// The text the value, a text, must hold, when the expectation names one.
  final String? contains;
}

/// What a rule compares of the two sides' output of a step.
enum SameKind {
  /// The documents the step printed, apart from what the rule leaves out.
  output,

  /// Which runs, layers, effects and playback a `timings` timed, and no measurement.
  timings,
}

/// The two sides' output of a step compared, which the desktop runner does: it runs the oracle. A
/// phone reads what the rule leaves out, so a rule it could not read is refused, and keeps only its
/// pointers, which the corpus is refused for when RFC 6901 does not allow one.
final class Same {
  const Same._({required this.step, required this.pointers});

  factory Same._read(_Table table) {
    final SameKind kind = table.kind(SameKind.values);
    final int step = table.takeCount('step');
    final List<String> pointers = <String>[];
    if (kind == SameKind.output) {
      pointers.addAll(table.texts('omit'));
      for (final _Table entries in table.tables('entries')) {
        pointers
          ..add(entries.take<String>('pointer'))
          ..addAll(entries.takeTexts('omit'));
        entries
          ..take<String>('key')
          ..take<String>('prefix')
          ..done();
      }
      for (final _Table within in table.tables('within')) {
        pointers
          ..add(within.take<String>('pointer'))
          ..addAll(within.takeTexts('omit'));
        within.done();
      }
    }
    table.done();
    return Same._(step: step, pointers: pointers);
  }

  /// The step whose output is compared, from 0.
  final int step;

  /// Every pointer (RFC 6901) the rule names, in the order the desktop's runner reads them
  /// (`corpus.rs`, `Same::pointers`): what it leaves out, then where it looks for entries and what it
  /// leaves out of each, then where it finds a document a string holds and what it leaves out of it.
  final List<String> pointers;
}

/// What a comparison of two files compares.
enum CompareKind {
  /// Two files or folders are byte for byte the same.
  identical,

  /// Two decoded images or movies hold the same frames.
  frames,

  /// Two PNGs' pixels, held to a tolerance.
  pixels,

  /// Two files are the same JSON document.
  json,
}

/// How far two PNGs' straight RGBA pixels may be apart: a pixel is over when any channel is more
/// than [levels] from the reference's, no more than [allowedFraction] of the pixels may be over,
/// and no channel may be more than [cap] from it. The defaults are the corpus's, as the desktop
/// runner reads them.
final class Tolerance {
  const Tolerance({
    required this.levels,
    required this.allowedFraction,
    required this.cap,
  });

  /// How far a channel may be from the reference's before its pixel is over.
  final int levels;

  /// The fraction of the pixels that may be over.
  final double allowedFraction;

  /// How far any channel may be from the reference's at all.
  final int cap;

  @override
  bool operator ==(Object other) =>
      other is Tolerance &&
      other.levels == levels &&
      other.allowedFraction == allowedFraction &&
      other.cap == cap;

  @override
  int get hashCode => Object.hash(levels, allowedFraction, cap);
}

/// A comparison of two files the steps wrote: [reference] the oracle's, [actual] the plug-in's.
/// How the two are held to each other is the desktop's, so a phone reads it; only a pixels
/// comparison's tolerance the phone makes of its own, holding a render on the GPU to the CPU's.
final class Compare {
  const Compare._({
    required this.kind,
    required this.actual,
    required this.reference,
    required this.pixels,
  });

  factory Compare._read(_Table table) {
    final CompareKind kind = table.kind(CompareKind.values);
    final String actual = table.take<String>('actual');
    final String reference = table.take<String>('reference');
    Tolerance? pixels;
    switch (kind) {
      case CompareKind.identical || CompareKind.json:
        break;
      case CompareKind.frames:
        table
          ..count('actual_frame')
          ..count('reference_frame')
          ..maybe<bool>('exact');
      case CompareKind.pixels:
        final int levels = table.level('tolerance') ?? 0;
        pixels = Tolerance(
          levels: levels,
          allowedFraction:
              table.maybe<num>('allowed_fraction')?.toDouble() ?? 0.0,
          cap: table.level('cap') ?? levels,
        );
    }
    table.done();
    return Compare._(
      kind: kind,
      actual: actual,
      reference: reference,
      pixels: pixels,
    );
  }

  /// What the comparison compares.
  final CompareKind kind;

  /// The plug-in's file, relative to the scenario's folder.
  final String actual;

  /// The oracle's file, relative to its scenario's folder.
  final String reference;

  /// The two PNGs' pixels held to a tolerance, the compositor's rule for a render on the GPU
  /// against the CPU's, or null for any other kind of comparison.
  final Tolerance? pixels;
}

/// The names a folder holds when the steps are done, and no others.
final class Folder {
  const Folder._({required this.path, required this.holds});

  factory Folder._read(_Table table) {
    final Folder folder = Folder._(
      path: table.take<String>('path'),
      holds: table.takeTexts('holds'),
    );
    table.done();
    return folder;
  }

  /// Relative to the scenario's folder, `.` the folder itself.
  final String path;

  /// The names the folder holds, and no others.
  final List<String> holds;
}
