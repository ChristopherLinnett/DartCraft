// The one place that knows each read of a round: the tool it calls, the arguments it calls it
// with, and how its reply is read. It is the state layer's only library that names a tool or a
// command, each by the constant the generator writes for it.
//
// What each read depends on of which composition is active, as the engine's own command line
// answered it (`test/fixtures/st35.time.*`):
//
// - `jobs.list`: nothing. It is the engine's one list of background tasks.
// - `history`: nothing. The list is the document's; opening a composition makes no step.
// - `get_state`: the active composition is what it answers under `active_comp`, and the selection
//   of that composition is what it answers under `selected_layers`, `selected_props`,
//   `selected_keys` and `selected_vertices`: each other composition's is under `comp_selections`.
//   `times` answers every composition's own playhead and `project_selection` is the project's.
// - `get_project`: nothing that is read. Its `activeComp`, `selectedLayers` and `time` are the
//   active composition's, and no slice reads them.
// - `get_comp`: nothing in a round, which asks for a composition by its id: its reply is the same
//   whichever composition is active. Asked for none it answers the active one, and which that is.
// - `get_layer`: the values, and the `time` the reply says they are at, which are those at the
//   playhead of the composition that is active, whichever composition the layer is in, unless the
//   read gives `time`: a round gives it when the layer's composition is not the active one. The
//   layer's groups, ids and paths depend on nothing.
// - `get_property`: nothing: its value is at the playhead of the property's own composition, and
//   its reply says which time under `time`.

import 'dart:convert';

import 'package:dart_craft/dart_craft.dart';

import '../generated/engine_command_ids.dart';
import '../generated/engine_tools.dart';
import '../generated/read_replies.dart';
import 'property_values.dart';
import 'reply_parsers.dart';
import 'reply_value.dart';
import 'round_line.dart';

/// One read a round makes, answering an [R].
///
/// A read holds only what another isolate may be sent, so a round's replies can be read wherever
/// its line is decoded.
sealed class DocumentRead<R extends Object> {
  /// A read of one of the kinds below.
  const DocumentRead();

  /// The tool the read calls, by the name the engine gives it.
  String get tool;

  /// The arguments the tool is called with.
  Map<String, Object?> get arguments;

  /// What [reply], the JSON the tool answered, holds.
  ///
  /// Throws an `InternalErrorException` naming the tool and the field that is not as expected.
  R parse(ReplyValue reply);

  /// Whether [reply] is of another layer than the one the read asked for, which only a read of
  /// one layer can be.
  ///
  /// The engine takes a number that is no layer's id for a layer's place in its composition, from
  /// the top, so the read of a layer that is gone is answered with whatever layer stands at that
  /// place, and nothing but the id in the reply says so.
  ///
  /// Throws an `InternalErrorException` naming the tool and the field when the reply does not say
  /// whose it is.
  bool answersAnotherLayer(ReplyValue reply) => false;

  /// The call the read puts in a round's line.
  ToolCall get call => ToolCall(tool, arguments);
}

/// The read of the background jobs: the engine's tasks that run and the ones that have ended, which
/// the slice of the jobs shows. No round reads it to make a task land: the engine applies a task
/// that has ended by itself, and tells the document that it did.
final class ReadJobs extends DocumentRead<JobsAnswer> {
  /// The read of the jobs.
  const ReadJobs();

  @override
  String get tool => EngineTools.commandRun;

  @override
  Map<String, Object?> get arguments => const <String, Object?>{
    'id': EngineCommandIds.jobsList,
    'params': <String, Object?>{},
  };

  @override
  JobsAnswer parse(ReplyValue reply) => readJobs(JobsListReply(reply));
}

/// The read of the editor's state: the active composition, the selection and the playhead.
final class ReadState extends DocumentRead<StateAnswer> {
  /// The read of the editor's state.
  const ReadState();

  @override
  String get tool => EngineTools.getState;

  @override
  Map<String, Object?> get arguments => const <String, Object?>{};

  @override
  StateAnswer parse(ReplyValue reply) => readState(GetStateReply(reply));
}

/// The read of the undo history.
final class ReadHistory extends DocumentRead<HistoryAnswer> {
  /// The read of the history.
  const ReadHistory();

  @override
  String get tool => EngineTools.history;

  @override
  Map<String, Object?> get arguments => const <String, Object?>{};

  @override
  HistoryAnswer parse(ReplyValue reply) => readHistory(HistoryReply(reply));
}

/// The read of the project and its items, which is also what lists the ids every other slice
/// holds.
final class ReadProject extends DocumentRead<ProjectAnswer> {
  /// The read of the project.
  const ReadProject();

  @override
  String get tool => EngineTools.getProject;

  @override
  Map<String, Object?> get arguments => const <String, Object?>{};

  @override
  ProjectAnswer parse(ReplyValue reply) => readProject(GetProjectReply(reply));
}

/// The read of one composition: its id, its own figures, its layers and its work area.
final class ReadComposition extends DocumentRead<CompositionAnswer> {
  /// The read of the composition [comp], or of the active one.
  const ReadComposition(this.comp);

  /// The composition's id, or `null` for the active composition. A round names each it reads.
  final int? comp;

  @override
  String get tool => EngineTools.getComp;

  @override
  Map<String, Object?> get arguments => <String, Object?>{'comp': ?comp};

  @override
  CompositionAnswer parse(ReplyValue reply) =>
      readComposition(GetCompReply(reply));
}

/// The read of one layer's property tree, [depth] groups deep.
final class ReadLayerProperties extends DocumentRead<LayerPropertiesState> {
  /// The read of the properties of [layer] in [comp], [depth] groups deep, at [time] when one is
  /// given.
  const ReadLayerProperties(this.comp, this.layer, this.depth, {this.time});

  /// The composition's id.
  final int comp;

  /// The layer's id.
  final int layer;

  /// How many groups deep the tree is read.
  final int depth;

  /// The composition time in seconds the values are read at, or `null` for the engine's own
  /// choice, which is the playhead of the composition that is active, whichever composition the
  /// layer is in. A round asks for a time exactly when the layer's composition is not the active
  /// one.
  final double? time;

  @override
  String get tool => EngineTools.getLayer;

  @override
  Map<String, Object?> get arguments => <String, Object?>{
    'comp': comp,
    'layer': layer,
    'depth': depth,
    'time': ?time,
  };

  @override
  LayerPropertiesState parse(ReplyValue reply) =>
      readLayerProperties(GetLayerReply(reply));

  @override
  bool answersAnotherLayer(ReplyValue reply) =>
      GetLayerReply(reply).id.integer != layer;
}

/// The read of one property, with its value at the playhead and its keyframes.
final class ReadProperty extends DocumentRead<PropertyState> {
  /// The read of the property at [path] of [layer] in [comp].
  const ReadProperty(this.comp, this.layer, this.path);

  /// The composition's id.
  final int comp;

  /// The layer's id.
  final int layer;

  /// The property's path from the layer.
  final String path;

  @override
  String get tool => EngineTools.getProperty;

  @override
  Map<String, Object?> get arguments => <String, Object?>{
    'comp': comp,
    'layer': layer,
    'path': path,
  };

  @override
  PropertyState parse(ReplyValue reply) =>
      readProperty(GetPropertyReply(reply));

  @override
  bool answersAnotherLayer(ReplyValue reply) =>
      GetPropertyReply(reply).layer.integer != layer;
}

/// One read as a round makes it: the read, and the text it was last answered with.
final class RoundRead {
  /// The [read], last answered with [lastText].
  const RoundRead(this.read, {this.lastText});

  /// The read.
  final DocumentRead<Object> read;

  /// The text of the read's last good reply, or `null` when it has none.
  final String? lastText;
}

/// What a round's reply holds for one of its reads.
sealed class ReadOutcome {
  /// An outcome of one of the three kinds.
  const ReadOutcome();
}

/// The read was answered with the same text as the last time, so it holds what it held.
final class ReadUnchanged extends ReadOutcome {
  /// The outcome of a reply that changed nothing.
  const ReadUnchanged();
}

/// The read was answered with [text], which holds [value].
final class ReadAnswered extends ReadOutcome {
  /// The outcome of a reply that was read.
  const ReadAnswered(this.text, this.value);

  /// The reply, as the text the engine wrote.
  final String text;

  /// What the reply holds, as its read's `parse` answers it.
  final Object value;
}

/// The read was not answered with anything that can be read.
final class ReadFailed extends ReadOutcome {
  /// The outcome of a read that failed with [failure].
  const ReadFailed(this.failure, {this.gone = false});

  /// Why, as a typed error that names the read.
  final CraftException failure;

  /// Whether the engine answered that what the read asked for is not there: the tool itself
  /// answered that it failed, or it answered for another layer than the one asked for. For a read
  /// of something a layer holds, that is the engine saying that the id names it no more.
  final bool gone;
}

/// What makes the second parse of a round's line for [reads]: a function of the line's decoded
/// tree alone, which holds only [reads] and so may be sent to the isolate that decodes the line.
List<ReadOutcome> Function(Object? tree) roundParser(List<RoundRead> reads) =>
    (Object? tree) => readRound(tree, reads);

/// What [tree], the decoded line a round was answered with, holds for each of [reads], in order.
///
/// A reply whose text is the read's last one is not parsed again: it holds what it held. Throws an
/// `InternalErrorException` when the tree is no batch of replies at all.
List<ReadOutcome> readRound(Object? tree, List<RoundRead> reads) {
  final List<ToolAnswer> answers = readRoundReply(tree, <ToolCall>[
    for (final RoundRead read in reads) read.read.call,
  ]);
  return <ReadOutcome>[
    for (int index = 0; index < reads.length; index++)
      switch (answers[index]) {
        ToolRefusal(:final CraftException failure, :final bool byTool) =>
          ReadFailed(failure, gone: byTool),
        ToolText(:final String text) =>
          text == reads[index].lastText
              ? const ReadUnchanged()
              : _read(reads[index].read, text),
      },
  ];
}

/// What [text], the answer to [read], holds.
ReadOutcome _read(DocumentRead<Object> read, String text) {
  try {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException catch (error) {
      throw notJson(error, read.tool);
    }
    final ReplyValue reply = ReplyValue(read.tool, json);
    if (read.answersAnotherLayer(reply)) {
      final String words =
          '`${read.tool}`: the engine answered for another layer than the one asked for';
      return ReadFailed(
        InternalErrorException(words, message: words),
        gone: true,
      );
    }
    return ReadAnswered(text, read.parse(reply));
  } on CraftException catch (failure) {
    return ReadFailed(failure);
  }
}
